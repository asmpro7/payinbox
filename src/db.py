"""SQLite ledger schema, migrations, reconciliation, and export helpers."""
import csv
import os
import sqlite3

from i18n import money, ms, rail_name
from sms_parser import norm, num

SCHEMA = """
create table if not exists sms_raw(id integer primary key, h text unique, sender text,
  body text, received text, rail text, sent integer default 0, tg_text text, delivered text default '');
create table if not exists events(id integer primary key, raw_id integer unique, rail text,
  direction text, amount real, balance real, party text, ref text, received text,
  status text default 'provisional', fee real, category text default '', note text default '');
create table if not exists state(rail text primary key, baseline real);
create table if not exists meta(k text primary key, v text);
create index if not exists ev_rail on events(rail, status);
create index if not exists ev_ref on events(rail, ref);
"""

MIGRATIONS = [
    ("events", "fee", "alter table events add column fee real"),
    ("events", "category", "alter table events add column category text default ''"),
    ("events", "note", "alter table events add column note text default ''"),
    ("sms_raw", "delivered", "alter table sms_raw add column delivered text default ''"),
]


def conn(db_path):
    db = sqlite3.connect(db_path, timeout=30)
    db.execute("pragma journal_mode=wal")
    return db


def init_db(db):
    db.executescript(SCHEMA)
    cols = {}
    for table, col, sql in MIGRATIONS:
        if table not in cols:
            cols[table] = {r[1] for r in db.execute(f"pragma table_info({table})")}
        if col not in cols[table]:
            db.execute(sql)
    db.commit()


def meta_get(db, k, d=None):
    r = db.execute("select v from meta where k=?", (k,)).fetchone()
    return r[0] if r else d


def meta_set(db, k, v):
    db.execute("insert into meta(k,v) values(?,?) on conflict(k) do update set v=excluded.v",
               (k, str(v)))
    db.commit()


def day_total(db, direction, day, rail=None):
    if rail:
        return db.execute(
            "select coalesce(sum(amount),0), count(*) from events "
            "where direction=? and rail=? and substr(received,1,10)=? and status!='void'",
            (direction, rail, day)).fetchone()
    return db.execute(
        "select coalesce(sum(amount),0), count(*) from events "
        "where direction=? and substr(received,1,10)=? and status!='void'",
        (direction, day)).fetchone()


def gap_check(db, rail, p, lang):
    """If the SMS balance does not follow from the previous SMS balance, a message is missing."""
    if p["balance"] is None:
        return None
    r = db.execute("select balance from events where rail=? and balance is not null and status!='void' "
                   "order by received desc, id desc limit 1", (rail,)).fetchone()
    if not r:
        return None
    if p["direction"] == "in":
        exp = r[0] + p["amount"]
    else:
        exp = r[0] - p["amount"] - (p["fee"] or 0)
    if abs(exp - p["balance"]) > 0.01:
        return ms(lang, "gap", rail=rail_name(lang, rail), bal=money(p["balance"]), exp=money(exp))
    return None


def reconcile(db, args, lang):
    if len(args) != 2 or args[0].lower() not in ("vf", "instapay", "other"):
        return ms(lang, "rec_usage")
    rail = args[0].lower()
    try:
        posted = num(norm(args[1]))
    except ValueError:
        return ms(lang, "rec_nan")
    base = db.execute("select baseline from state where rail=?", (rail,)).fetchone()
    if base is None:
        n = db.execute("update events set status='old' where rail=? and status='provisional'",
                       (rail,)).rowcount
        db.execute("insert into state(rail,baseline) values(?,?)", (rail, posted))
        db.commit()
        return ms(lang, "rec_base", rail=rail, amt=money(posted), n=n)
    net, cnt = db.execute(
        "select coalesce(sum(case direction when 'in' then amount else -(amount+coalesce(fee,0)) end),0), "
        "count(*) from events where rail=? and status='provisional'", (rail,)).fetchone()
    expected = base[0] + net
    if abs(expected - posted) < 0.005:
        db.execute("update events set status='confirmed' where rail=? and status='provisional'", (rail,))
        db.execute("update state set baseline=? where rail=?", (posted, rail))
        db.commit()
        return ms(lang, "rec_ok", amt=money(posted), n=cnt)
    return ms(lang, "rec_drift", diff=money(posted - expected), posted=money(posted), exp=money(expected), n=cnt)


def export_csv(db, out_dir):
    path = os.path.join(out_dir, "export.csv")
    with open(path, "w", newline="", encoding="utf-8-sig") as f:
        w = csv.writer(f)
        w.writerow(["id", "received", "rail", "direction", "amount", "fee", "balance",
                    "party", "ref", "status", "category", "note"])
        w.writerows(db.execute("select id,received,rail,direction,amount,fee,balance,party,ref,status,category,note "
                               "from events order by received, id"))
    return path


def backup_db(db, out_dir):
    path = os.path.join(out_dir, "backup.sqlite3")
    if os.path.exists(path):
        os.remove(path)
    dst = sqlite3.connect(path)
    db.backup(dst)
    dst.close()
    return path
