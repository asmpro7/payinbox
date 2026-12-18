#!/usr/bin/env python3
"""payment-inbox engine for Termux (everything happens in one Telegram group).

Reads Vodafone Cash / InstaPay / bank SMS with termux-sms-list and posts one clean card per
payment to the group. The same group controls the bot with commands and receives alerts,
daily reports and backups. Nothing is private and nothing is masked. Standard library only.
"""
import atexit
try:
    import fcntl
except ImportError:
    fcntl = None
import hashlib
import html
import json
import logging
import os
import re
import subprocess
import sys
import threading
import time
import urllib.request
from datetime import datetime, timedelta
from logging.handlers import RotatingFileHandler

import db as db_mod
import i18n
import sms_parser as parser_mod
from telegram_api import TelegramClient, TgError, record_seen, strip_tags

HERE = os.path.dirname(os.path.abspath(__file__))
VERSION = "1.0.0"

# Re-export parser & db symbols for CLI callers and tests
DIGITS = parser_mod.DIGITS
STRIP = parser_mod.STRIP
AR_MAP = parser_mod.AR_MAP
NUM = parser_mod.NUM
DEFAULT_RULES = parser_mod.DEFAULT_RULES
CORE_OTP = parser_mod.CORE_OTP
BANK_PRESETS = parser_mod.BANK_PRESETS
RULES = parser_mod.RULES
OTP = parser_mod.OTP
SCHEMA = db_mod.SCHEMA
T = i18n.T
M = i18n.M
norm = parser_mod.norm
fold_ar = parser_mod.fold_ar
num = parser_mod.num
parse = parser_mod.parse
detect_rail = parser_mod.detect_rail


def load_env():
    p = os.path.join(HERE, ".env")
    if os.path.exists(p):
        with open(p, encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if line and not line.startswith("#") and "=" in line:
                    k, v = line.split("=", 1)
                    os.environ[k.strip()] = v.strip().strip("'\"")


load_env()


def env_list(name, default=""):
    return [x.strip() for x in os.environ.get(name, default).split(",") if x.strip()]


def env_int(name, default):
    try:
        return int(os.environ.get(name, default))
    except ValueError:
        return default


TOKEN = os.environ.get("BOT_TOKEN", "").strip()
CHATS = env_list("CHAT_ID")
TOPIC = os.environ.get("TOPIC_ID", "").strip()
TOPIC_IN = os.environ.get("TOPIC_IN_ID", "").strip()
TOPIC_OUT = os.environ.get("TOPIC_OUT_ID", "").strip()
TOPIC_ALERT = os.environ.get("TOPIC_ALERT_ID", "").strip()
CONTROL = os.environ.get("CONTROL", "members")
SENDERS = [s.lower() for s in env_list("SENDERS", "VF-Cash,Vodafone,InstaPay")]
KEYWORDS = [s.lower() for s in env_list(
    "KEYWORDS", "instapay,إنستاباي,انستاباي,vodafone cash,فودافون كاش")]
LANG = "ar" if os.environ.get("LANGUAGE", "en").lower().startswith("ar") else "en"
SHOW_RAW = os.environ.get("SHOW_RAW", "0") == "1"
SHOW_BALANCE = os.environ.get("SHOW_BALANCE", "1") == "1"
SHOW_FEE = os.environ.get("SHOW_FEE", "1") == "1"
SHOW_REF = os.environ.get("SHOW_REF", "1") == "1"
TODAY_TOTAL = os.environ.get("TODAY_TOTAL", "1") == "1"
TODAY_SCOPE = "rail" if os.environ.get("TODAY_SCOPE", "all") == "rail" else "all"
DAILY_REPORT = os.environ.get("DAILY_REPORT", "").strip()
AUTO_BACKUP = os.environ.get("AUTO_BACKUP", "off").strip().lower()
NOTIFY_START = os.environ.get("NOTIFY_START", "1") == "1"
POLL = max(5, env_int("POLL_SECONDS", 15))
BACKFILL = os.environ.get("BACKFILL", "0") == "1"
HEALTHCHECK_URL = os.environ.get("HEALTHCHECK_URL", "").strip()
TG_API = os.environ.get("TG_API", "https://api.telegram.org")
DB_PATH = os.environ.get("DB_PATH", os.path.join(HERE, "payment_inbox.sqlite3"))

# ---------------------------------------------------------------- logging
logger = logging.getLogger("pi")
logger.setLevel(logging.INFO)
if not logger.handlers:
    _fh = RotatingFileHandler(os.path.join(HERE, "bot.log"), maxBytes=300_000, backupCount=2,
                              encoding="utf-8", delay=True)
    _fh.setFormatter(logging.Formatter("%(asctime)s %(message)s"))
    logger.addHandler(_fh)
    logger.addHandler(logging.StreamHandler())


def log(*a):
    logger.info(" ".join(str(x) for x in a))


def tr(k):
    return i18n.tr(LANG, k)


def ms(k, **kw):
    return i18n.ms(LANG, k, **kw)


def money(x):
    return i18n.money(x)


def fmt_time(recv):
    return i18n.fmt_time(LANG, recv)


def rail_name(rail, sender=""):
    return i18n.rail_name(LANG, rail, sender)


def conn():
    return db_mod.conn(DB_PATH)


def init_db(db):
    db_mod.init_db(db)
    if "topic_kind" not in {r[1] for r in db.execute("pragma table_info(sms_raw)")}:
        db.execute("alter table sms_raw add column topic_kind text default ''")
        db.commit()


def meta_get(db, k, d=None):
    return db_mod.meta_get(db, k, d)


def meta_set(db, k, v):
    return db_mod.meta_set(db, k, v)


def day_total(db, direction, day, rail=None):
    return db_mod.day_total(db, direction, day, rail)


def gap_check(db, rail, p):
    return db_mod.gap_check(db, rail, p, LANG)


def reconcile(db, args):
    return db_mod.reconcile(db, args, LANG)


def export_csv(db):
    return db_mod.export_csv(db, HERE)


def backup_db(db):
    return db_mod.backup_db(db, HERE)


# --------------------------------------------------------------- telegram
_TG = TelegramClient(TG_API, TOKEN, TOPIC, log_fn=log, db_factory=conn)
MIGRATED = _TG.migrated


def tg(method, params=None, timeout=30):
    _TG.api_base, _TG.token, _TG.default_topic = TG_API, TOKEN, TOPIC
    return _TG.call(method, params, timeout)


def resolve_topic(kind=""):
    if kind == "in" and TOPIC_IN:
        return TOPIC_IN
    if kind == "out" and TOPIC_OUT:
        return TOPIC_OUT
    if kind == "alert" and TOPIC_ALERT:
        return TOPIC_ALERT
    return TOPIC


def send_one(chat, text, thread=None):
    _TG.api_base, _TG.token, _TG.default_topic = TG_API, TOKEN, TOPIC
    return _TG.send_one(chat, text, thread)


def send_all(text, thread=None):
    return [send_one(c, text, thread) for c in CHATS]


def send_file(chat, path, name, thread=None):
    _TG.api_base, _TG.token, _TG.default_topic = TG_API, TOKEN, TOPIC
    return _TG.send_file(chat, path, name, thread)


PROBLEMS = set()


def problem(key, text):
    """Tell the group once about a problem (not again until it is solved)."""
    if key not in PROBLEMS:
        PROBLEMS.add(key)
        log("problem:", key, text)
        send_all("⚠️ " + html.escape(text), resolve_topic("alert"))


def solved(key, text):
    if key in PROBLEMS:
        PROBLEMS.discard(key)
        send_all("✅ " + html.escape(text), resolve_topic("alert"))


LINE = "━━━━━━━━━━━━━━"


def card(rail, sender, recv, p, body, today=None, warn=None):
    """One message per payment. today = (total, count) for the day of this payment."""
    e = html.escape
    name = e(rail_name(rail, sender) or "SMS")
    cur = tr("cur")
    when = fmt_time(recv)
    raw = f"<code>{e(body[:1500])}</code>"
    kind = p["kind"]
    if kind == "ok":
        inc = p["direction"] == "in"
        lines = [f"{'📥' if inc else '📤'} <b>{tr('in' if inc else 'out')}</b> · {name}", LINE,
                 f"💰 <b>{'+' if inc else '−'}{money(p['amount'])} {cur}</b>"]
        if p["party"]:
            lines.append(f"👤 {tr('from' if inc else 'to')}: {e(p['party'])}")
        if SHOW_BALANCE and p["balance"] is not None:
            lines.append(f"🏦 {tr('bal')}: {money(p['balance'])} {cur}")
        if SHOW_FEE and p["fee"]:
            lines.append(f"🧾 {tr('fee')}: {money(p['fee'])} {cur}")
        if SHOW_REF and p["ref"]:
            lines.append(f"🔖 {tr('ref')}: <code>{e(p['ref'])}</code>")
        if today:
            lines.append(f"📊 {tr('recv_today' if inc else 'sent_today')}: {money(today[0])} {cur} ({today[1]})")
        lines.append(f"🕒 {e(when)}")
        if SHOW_RAW:
            lines.append(raw)
    elif kind == "failed":
        lines = [f"⚠️ <b>{tr('failed')}</b> · {name}", LINE]
        if p["amount"] is not None:
            lines.append(f"💰 <b>{money(p['amount'])} {cur}</b>")
        lines.append(f"🕒 {e(when)}")
        lines.append(raw)
    else:
        lines = [f"📩 <b>{tr('unclear')}</b> · {name}", LINE, f"🕒 {e(when)}", raw]
    if warn:
        lines.append(e(warn))
    return "\n".join(lines)


# ------------------------------------------------------------- processing
def process(db, m, silent=False):
    sender = str(m.get("number") or m.get("sender") or "")
    body = (m.get("body") or "").replace("\x00", "")
    recv = str(m.get("received") or "")
    h = hashlib.sha256(f"{m.get('_id')}|{sender}|{recv}|{body}".encode()).hexdigest()
    if db.execute("select 1 from sms_raw where h=?", (h,)).fetchone():
        return

    def store(rail, sent=1, shown=None, topic_kind=""):
        cur = db.execute(
            "insert into sms_raw(h,sender,body,received,rail,sent,topic_kind) values(?,?,?,?,?,?,?)",
            (h, sender, shown if shown is not None else body, recv, rail, sent, topic_kind))
        return cur.lastrowid

    if OTP.search(fold_ar(body).lower()):
        store("skip", shown="[hidden: looks like a security code]")
        db.commit()
        return
    rail = detect_rail(sender, body)
    p = parse(body)
    if p is None:                                   # promo or chatter: keep, never forward
        store("noise")
        db.commit()
        return
    if p["kind"] == "ok" and p["ref"] and db.execute(
            "select 1 from events where rail=? and ref=?", (rail, p["ref"])).fetchone():
        store("dup")                                # same transaction delivered twice
        db.commit()
        return
    warn = gap_check(db, rail, p) if p["kind"] == "ok" and not silent else None
    t_kind = p["direction"] if p["kind"] == "ok" else "alert"
    rid = store(rail, 1 if silent else 0, topic_kind=t_kind)
    today = None
    if p["kind"] == "ok":
        db.execute("insert into events(raw_id,rail,direction,amount,balance,party,ref,received,status,fee) "
                   "values(?,?,?,?,?,?,?,?,?,?)",
                   (rid, rail, p["direction"], p["amount"], p["balance"], p["party"], p["ref"],
                    recv, "old" if silent else "provisional", p["fee"]))
        if TODAY_TOTAL:
            today = day_total(db, p["direction"], recv[:10], rail if TODAY_SCOPE == "rail" else None)
    db.execute("update sms_raw set tg_text=? where id=?",
               (card(rail, sender, recv, p, body, today, warn), rid))
    db.commit()


def flush(db):
    """Deliver everything not yet delivered. Tracks per-chat delivery so partial failures retry only missing chats."""
    if not CHATS:
        return True
    rows = db.execute(
        "select id, tg_text, coalesce(delivered,''), coalesce(topic_kind,'') "
        "from sms_raw where sent=0 order by id").fetchall()
    for rid, text, delivered_raw, t_kind in rows:
        try:
            done = set(json.loads(delivered_raw)) if delivered_raw else set()
        except ValueError:
            done = set()
        thread = resolve_topic(t_kind)
        errs = []
        for c in CHATS:
            cid = str(c)
            target = str(MIGRATED.get(cid, cid))
            if cid in done or target in done:
                continue
            err = send_one(cid, text, thread)
            if err is None:
                done.add(cid)
                done.add(str(MIGRATED.get(cid, cid)))
                db.execute("update sms_raw set delivered=? where id=?",
                           (json.dumps(sorted(done)), rid))
                db.commit()
            else:
                errs.append(err)
        if errs:
            err = errs[0]
            if err.startswith("network"):
                since = STATE.setdefault("net_since", time.time())
                if time.time() - since > 1800:
                    problem("net", ms("p_net"))
            else:
                problem("send", ms("p_send", err=err))
            return False
        STATE.pop("net_since", None)
        solved("net", ms("s_net"))
        solved("send", ms("s_send"))
        db.execute("update sms_raw set sent=1, delivered='' where id=?", (rid,))
        db.commit()
    return True


def relevant(m):
    s = str(m.get("number") or m.get("sender") or "").lower()
    b = (m.get("body") or "").lower()
    return any(x in s for x in SENDERS) or any(k in b for k in KEYWORDS)


def read_sms(limit):
    p = subprocess.run(["termux-sms-list", "-l", str(limit), "-t", "inbox"],
                       capture_output=True, text=True, timeout=45)
    if p.returncode != 0 or not p.stdout.strip():
        raise RuntimeError((p.stderr or "no output from termux-sms-list (SMS permission?)").strip()[:200])
    return json.loads(p.stdout)


# --------------------------------------------------------------- reports
STATE = {"last_ok": None, "errors": 0, "last_error": "", "started": time.time()}
PID_FILE = os.path.join(HERE, "bot.pid")


def heartbeat(db, mode):
    """The dashboard reads this to show whether the bot is alive and healthy."""
    try:
        meta_set(db, "hb", json.dumps({"t": time.time(), "mode": mode, "last_ok": STATE["last_ok"],
                                       "errors": STATE["errors"], "last_error": STATE["last_error"],
                                       "problems": sorted(PROBLEMS), "started": STATE["started"],
                                       "pid": os.getpid()}))
    except Exception as ex:
        log("heartbeat failed:", ex)


def summary_text(db, days):
    since = (datetime.now() - timedelta(days=days - 1)).strftime("%Y-%m-%d")
    agg = {}
    for rail, d, n, s in db.execute(
            "select rail,direction,count(*),sum(amount) from events where substr(received,1,10)>=? and status!='void' "
            "group by rail,direction order by rail", (since,)):
        agg.setdefault(rail, {})[d] = (n, s)
    parts = []
    for rail, v in agg.items():
        i, o = v.get("in", (0, 0)), v.get("out", (0, 0))
        lines = [f"<b>{html.escape(rail_name(rail))}</b>"]
        if i[0]:
            lines.append(f"📥 {tr('in_s')}: +{money(i[1])} ({i[0]})")
        if o[0]:
            lines.append(f"📤 {tr('out_s')}: −{money(o[1])} ({o[0]})")
        parts.append("\n".join(lines))
    return "\n\n".join(parts)


def balances_text(db):
    rows = db.execute("select rail,balance,received from events where id in "
                      "(select max(id) from events where balance is not null and status!='void' group by rail)").fetchall()
    return "\n".join(f"🏦 {html.escape(rail_name(r))}: <b>{money(b)} {tr('cur')}</b> "
                     f"<i>({html.escape(fmt_time(t))})</i>" for r, b, t in rows)


def report_text(db):
    today = datetime.now().strftime("%F")
    body = summary_text(db, 1)
    if not body:
        return ""
    text = ms("report", title=html.escape(tr("today")), day=today) + f"\n{LINE}\n{body}"
    bal = balances_text(db)
    return text + ("\n\n" + bal if bal else "")


def maybe_daily(db):
    now = datetime.now()
    today = now.strftime("%F")
    if re.fullmatch(r"\d\d:\d\d", DAILY_REPORT):
        if now.strftime("%H:%M") >= DAILY_REPORT and meta_get(db, "last_report") != today:
            meta_set(db, "last_report", today)
            text = report_text(db)
            if text:
                send_all(text)
    if AUTO_BACKUP in ("daily", "weekly") and CHATS:
        last_bk = meta_get(db, "last_auto_backup", "")
        due = (last_bk != today) if AUTO_BACKUP == "daily" else (
            not last_bk or (now - datetime.strptime(last_bk, "%Y-%m-%d")).days >= 7)
        if due and (not re.fullmatch(r"\d\d:\d\d", DAILY_REPORT) or now.strftime("%H:%M") >= DAILY_REPORT):
            path = backup_db(db)
            try:
                send_file(CHATS[0], path, f"payment_inbox_{today}.sqlite3", resolve_topic("alert"))
                meta_set(db, "last_auto_backup", today)
            except Exception as ex:
                log("auto backup failed:", ex)
            finally:
                if os.path.exists(path):
                    os.remove(path)


# --------------------------------------------------------------- commands
KNOWN = {"/start", "/help", "/today", "/summary", "/last", "/balance", "/reconcile",
         "/note", "/unparsed", "/status", "/export", "/backup"}
STATUS_ICON = {"confirmed": "✅", "provisional": "⏳", "old": "▫️", "void": "✖️"}


def reply(db, cid, cmd, args, thread=""):
    e = html.escape
    n = int(args[0]) if args and args[0].isdigit() else None
    if cmd in ("/start", "/help"):
        out = ms("help")
    elif cmd == "/today":
        out = ms("report", title=e(tr("today")), day=datetime.now().strftime("%F")) + \
            f"\n{LINE}\n" + (summary_text(db, 1) or ms("no_pay"))
    elif cmd == "/summary":
        d = max(1, min(n or 7, 365))
        out = ms("report", title=e(tr("days").format(n=d)), day="") + f"\n{LINE}\n" + \
            (summary_text(db, d) or ms("no_pay_period"))
    elif cmd == "/last":
        rows = db.execute("select id,received,rail,direction,amount,party,status,category from events "
                          "order by received desc, id desc limit ?", (min(n or 5, 20),)).fetchall()
        out = "\n".join(
            f"{STATUS_ICON.get(r[6], '')} #{r[0]} <code>{e(fmt_time(r[1]))}</code>\n"
            f"   {e(rail_name(r[2]))} <b>{'+' if r[3] == 'in' else '−'}{money(r[4])}</b> {e(r[5] or '')}"
            f"{' [' + e(r[7]) + ']' if r[7] else ''}"
            for r in rows) or ms("no_pay")
    elif cmd == "/balance":
        out = balances_text(db) or ms("no_bal")
        for r, b in db.execute("select rail,baseline from state").fetchall():
            out += "\n" + ms("confirmed_bal", rail=e(r), amt=money(b))
    elif cmd == "/reconcile":
        out = e(reconcile(db, args))
    elif cmd == "/note":
        if len(args) < 2 or not args[0].isdigit():
            out = ms("note_usage")
        else:
            pid = int(args[0])
            note_txt = " ".join(args[1:])[:200]
            cur = db.execute("update events set note=? where id=?", (note_txt, pid))
            db.commit()
            out = ms("note_saved", id=pid) if cur.rowcount else ms("note_missing", id=pid)
    elif cmd == "/unparsed":
        rows = db.execute("select received,sender,rail,body from sms_raw r where rail not in ('skip','dup','noise') and not "
                          "exists (select 1 from events x where x.raw_id=r.id) order by id desc limit 5").fetchall()
        out = "\n\n".join(f"<i>{e(fmt_time(t))} · {e(s)} · {r}</i>\n<code>{e(b[:300])}</code>"
                          for t, s, r, b in rows) or ms("all_parsed")
    elif cmd == "/status":
        def q(s):
            return db.execute(s).fetchone()[0]
        out = ms("status", last_ok=STATE["last_ok"] or ms("never"), errors=STATE["errors"],
                 last_error=e(STATE["last_error"]),
                 waiting=q("select count(*) from sms_raw where sent=0"),
                 stored=q("select count(*) from events"),
                 noise=q("select count(*) from sms_raw where rail='noise'"),
                 dups=q("select count(*) from sms_raw where rail='dup'"),
                 hidden=q("select count(*) from sms_raw where rail='skip'"),
                 problems=e(", ".join(sorted(PROBLEMS)) or ms("none")),
                 up=int((time.time() - STATE["started"]) // 60), ver=VERSION)
    elif cmd in ("/export", "/backup"):
        path = export_csv(db) if cmd == "/export" else backup_db(db)
        try:
            send_file(cid, path, os.path.basename(path), thread)
        finally:
            if os.path.exists(path):
                os.remove(path)
        return
    else:
        out = ms("unknown")
    send_one(cid, out, thread)


def chat_ok(cid):
    return cid in CHATS or cid in MIGRATED.values()


def handle_update(db, u):
    try:
        record_seen(db, u)
    except Exception as ex:
        log("record_seen failed:", ex)
    msg = u.get("message") or {}
    text = (msg.get("text") or "").strip()
    cid = str(msg.get("chat", {}).get("id", ""))
    if not text.startswith("/") or not chat_ok(cid):
        return
    parts = text.split()
    cmd, _, target = parts[0].lower().partition("@")
    if target and _TG.bot_user and target != _TG.bot_user.lower():
        return                                       # meant for another bot
    if cmd not in KNOWN and not target:
        return                                       # other bots' commands: stay quiet
    _TG.api_base, _TG.token = TG_API, TOKEN
    if not _TG.user_ok(cid, msg.get("from"), CONTROL):
        return
    thread = str(msg.get("message_thread_id", "")) if msg.get("is_topic_message") else ""
    try:
        reply(db, cid, cmd, parts[1:], thread)       # answer in the topic the command came from
    except Exception as ex:
        log("command error:", type(ex).__name__, ex)
        send_one(cid, "⚠️ " + html.escape(str(ex)[:200]), thread)


def listen():
    db = conn()
    offset = int(meta_get(db, "offset", 0))
    while True:
        try:
            r = tg("getUpdates", {"offset": offset, "timeout": 25}, timeout=40)
            for u in r.get("result", []):
                offset = u["update_id"] + 1
                meta_set(db, "offset", offset)
                handle_update(db, u)
        except TgError as ex:
            log("listener error:", ex)
            time.sleep(30 if ex.code in (401, 409) else 5)
        except Exception as ex:
            log("listener error:", type(ex).__name__, ex)
            time.sleep(5)


def setup_menu():
    _TG.api_base, _TG.token = TG_API, TOKEN
    _TG.setup_menu(LANG)


# ------------------------------------------------------------------- tools
def find_chats():
    r = tg("getUpdates", {"timeout": 0})
    seen, topics = {}, {}
    for u in r.get("result", []):
        for k in ("message", "edited_message", "channel_post", "my_chat_member", "chat_member"):
            msg = u.get(k) or {}
            c = msg.get("chat")
            if c:
                seen[c["id"]] = (c.get("type"), c.get("title") or c.get("username") or c.get("first_name"))
                if msg.get("is_topic_message") and msg.get("message_thread_id"):
                    topic = ((msg.get("reply_to_message") or {}).get("forum_topic_created") or {}).get("name", "")
                    topics.setdefault(c["id"], {})[msg["message_thread_id"]] = topic
    if not seen:
        print("Nothing yet. In the group, send a command such as /start@YourBotName (inside the topic "
              "you want), then run this again with the bot stopped.")
    for cid, (typ, name) in seen.items():
        print(f"{cid}\t{typ}\t{name}")
        for t, n in topics.get(cid, {}).items():
            print(f"    topic id {t}  {n}")


def check():
    """Explains why posting fails: wrong token, wrong id, bot not in the group, wrong topic."""
    try:
        me = tg("getMe")["result"]
    except Exception as ex:
        return print("Bot token rejected:", ex, "\nCheck BOT_TOKEN in .env.")
    print(f"Bot: @{me.get('username')} (id {me.get('id')})")
    for c in CHATS:
        c = str(MIGRATED.get(c, c))
        try:
            ch = tg("getChat", {"chat_id": c})["result"]
        except TgError as ex:
            print(f"{c}: {ex.desc}\n  -> The bot cannot see this chat. Either the id is wrong "
                  f"(run: python bot.py --find-chats) or @{me.get('username')} is not a member of the group.")
            continue
        print(f"{c}: {ch.get('title')} ({ch.get('type')}, topics {'ON' if ch.get('is_forum') else 'off'})")
        try:
            st = tg("getChatMember", {"chat_id": c, "user_id": me["id"]})["result"]
            print(f"  bot status: {st.get('status')}")
            if st.get("status") in ("left", "kicked"):
                print("  -> Add the bot to the group again.")
            if st.get("status") == "restricted" and not st.get("can_send_messages", True):
                print("  -> The bot is muted. Allow it to send messages.")
        except TgError as ex:
            print("  member check failed:", ex.desc)
        if ch.get("is_forum"):
            if TOPIC:
                print(f"  posting to topic id {TOPIC}")
            else:
                print("  no TOPIC_ID set: cards go to the General topic. To use another topic, "
                      "run --find-chats after sending a command inside that topic.")
        err = send_one(c, "✅ Check OK: the bot can post here.")
        print("  test message:", "sent" if err is None else err)


def demo():
    db = init_and_conn()
    try:
        MIGRATED.update(json.loads(meta_get(db, "chat_map", "{}")))
    finally:
        db.close()
    p = {"kind": "ok", "direction": "in", "amount": 250.0, "balance": 1250.0, "fee": None,
         "party": "01001234567", "ref": "123456789"}
    text = card("vf", "VF-Cash", datetime.now().strftime("%F %T"), p, "", today=(1750.0, 4))
    for c in CHATS:
        print(c, send_one(c, text) or "sent")


def preview(text, sender=""):
    body = text
    out = {"hidden_code": bool(OTP.search(fold_ar(body).lower())), "rail": detect_rail(sender, body)}
    p = parse(body)
    out["parsed"] = p
    out["card"] = card(out["rail"], sender, datetime.now().strftime("%F %T"), p, body) if p else ""
    return out


def reparse(raw_id):
    db = conn()
    try:
        init_db(db)
        r = db.execute("select id,sender,body,received,rail from sms_raw where id=?", (raw_id,)).fetchone()
        if not r:
            return {"ok": False, "msg": "Message not found."}
        rid, sender, body, recv, rail0 = r
        if rail0 == "skip" or OTP.search(fold_ar(body).lower()):
            return {"ok": False, "msg": "Security-code messages are never processed."}
        if db.execute("select 1 from events where raw_id=?", (rid,)).fetchone():
            return {"ok": False, "msg": "This message already has a payment."}
        p = parse(body)
        if p is None:
            return {"ok": False, "msg": "The current rules still see no payment in this message."}
        rail = detect_rail(sender, body)
        today = None
        if p["kind"] == "ok":
            if p["ref"] and db.execute("select 1 from events where rail=? and ref=?", (rail, p["ref"])).fetchone():
                return {"ok": False, "msg": "A payment with the same reference already exists."}
            warn = gap_check(db, rail, p)
            db.execute("insert into events(raw_id,rail,direction,amount,balance,party,ref,received,status,fee) "
                       "values(?,?,?,?,?,?,?,?,?,?)",
                       (rid, rail, p["direction"], p["amount"], p["balance"], p["party"], p["ref"], recv,
                        "provisional", p["fee"]))
            today = day_total(db, p["direction"], recv[:10], rail if TODAY_SCOPE == "rail" else None) if TODAY_TOTAL else None
        else:
            warn = None
        t_kind = p["direction"] if p["kind"] == "ok" else "alert"
        db.execute("update sms_raw set rail=?, tg_text=?, sent=0, delivered='', topic_kind=? where id=?",
                   (rail, card(rail, sender, recv, p, body, today, warn), t_kind, rid))
        db.commit()
        return {"ok": True, "msg": f"Done ({p['kind']}). The card will be posted within {POLL} seconds."}
    finally:
        db.close()


def cli_reconcile(rail, amount):
    db = conn()
    try:
        init_db(db)
        return reconcile(db, [rail, amount])
    finally:
        db.close()


def cli_report():
    db = conn()
    try:
        init_db(db)
        MIGRATED.update(json.loads(meta_get(db, "chat_map", "{}")))
        text = report_text(db)
        if not text:
            return "No payments today."
        errs = send_all(text)
        return f"Failed: {errs[0]}" if errs and all(errs) else "Report sent."
    finally:
        db.close()


def init_and_conn():
    db = conn()
    init_db(db)
    return db


def main():
    a = sys.argv[1:]
    if a[:1] == ["--rules-default"]:
        print(json.dumps(DEFAULT_RULES, ensure_ascii=False, indent=2))
        return
    if a[:1] == ["--rules-presets"]:
        print(json.dumps(BANK_PRESETS, ensure_ascii=False, indent=2))
        return
    if len(a) > 1 and a[0] == "--parse":
        print(json.dumps(parse(a[1]), ensure_ascii=False, indent=2))
        return
    if len(a) > 1 and a[0] == "--preview":
        print(json.dumps(preview(a[1], a[2] if len(a) > 2 else ""), ensure_ascii=False))
        return
    if len(a) > 1 and a[0] == "--reparse":
        print(json.dumps(reparse(int(a[1])), ensure_ascii=False))
        return
    if len(a) > 2 and a[0] == "--reconcile":
        print(cli_reconcile(a[1], a[2]))
        return
    if not TOKEN:
        sys.exit("Fill BOT_TOKEN first (dashboard: Settings)")
    if a[:1] == ["--find-chats"]:
        return find_chats()
    if a[:1] == ["--check"]:
        db = init_and_conn()
        try:
            MIGRATED.update(json.loads(meta_get(db, "chat_map", "{}")))
        finally:
            db.close()
        if not CHATS:
            sys.exit("Fill CHAT_ID first (dashboard: Settings, Chats seen)")
        return check()
    if a[:1] == ["--report"]:
        print(cli_report())
        return
    if a[:1] == ["--demo"]:
        if not CHATS:
            sys.exit("Fill CHAT_ID first")
        return demo()
    if fcntl is not None:
        lock = open(os.path.join(HERE, ".lock"), "w")
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            sys.exit("Already running")
    with open(PID_FILE, "w") as f:
        f.write(str(os.getpid()))
    atexit.register(lambda: os.path.exists(PID_FILE) and os.remove(PID_FILE))
    try:
        subprocess.run(["termux-wake-lock"], check=False)
    except OSError:
        pass
    db = conn()
    init_db(db)
    MIGRATED.update(json.loads(meta_get(db, "chat_map", "{}")))
    first = meta_get(db, "init") is None
    setup_menu()
    threading.Thread(target=listen, daemon=True).start()
    heartbeat(db, "starting")
    if not CHATS:
        log("setup mode: CHAT_ID is empty. Open the dashboard, Settings, Chats seen.")
        while True:
            heartbeat(db, "setup")
            time.sleep(5)
    if NOTIFY_START:
        send_all(ms("started") + (ms("first_note") if first and not BACKFILL else ""))
    limit, last_ping = 200, 0
    while True:
        try:
            for m in sorted(read_sms(limit), key=lambda m: (str(m.get("received", "")), m.get("_id", 0))):
                if relevant(m):
                    process(db, m, silent=first and not BACKFILL)
            limit = 60
            if first:
                meta_set(db, "init", datetime.now().isoformat())
                first = False
            STATE.update(last_ok=datetime.now().strftime("%F %T"), errors=0, last_error="")
            solved("sms", ms("s_sms"))
            flush(db)
            maybe_daily(db)
            heartbeat(db, "running")
            if HEALTHCHECK_URL and time.time() - last_ping > 300:
                try:
                    urllib.request.urlopen(HEALTHCHECK_URL, timeout=10).read()
                    last_ping = time.time()
                except Exception as ex:
                    log("healthcheck ping failed:", ex)
        except Exception as ex:
            STATE["errors"] += 1
            STATE["last_error"] = str(ex)[:100]
            log("poll error:", type(ex).__name__, ex)
            if STATE["errors"] >= 3:
                problem("sms", ms("p_sms", err=STATE["last_error"]))
            heartbeat(db, "running")
        time.sleep(POLL)


if __name__ == "__main__":
    main()
