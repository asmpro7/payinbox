#!/usr/bin/env python3
"""payment-inbox manager (Termux).

Keeps bot.py running (restarts it if it crashes) and serves the web dashboard.
Open http://127.0.0.1:8080 in the phone's browser. Standard library only.
"""
import base64
import csv
try:
    import fcntl
except ImportError:
    fcntl = None
import hashlib
import hmac
import io
import json
import logging
import os
import re
import secrets
import signal
import socket
import sqlite3
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request
from datetime import datetime
from http.cookies import SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from logging.handlers import RotatingFileHandler

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)

import db as pi_db  # noqa: E402
import sms_parser as pi_parser  # noqa: E402


def P(name):
    return os.path.join(HERE, name)


ENV_FILE, RULES_FILE, DASH_FILE, STATE_FILE = P(".env"), P("rules.json"), P("dashboard.json"), P("manager_state.json")
BOT, BOT_PID, BOT_ERR, BOT_LOG, MGR_LOG = P("bot.py"), P("bot.pid"), P("bot.err"), P("bot.log"), P("manager.log")
DB_PATH, UI_FILE = P("payment_inbox.sqlite3"), P("ui.html")

logger = logging.getLogger("mgr")
logger.setLevel(logging.INFO)
_fh = RotatingFileHandler(MGR_LOG, maxBytes=200_000, backupCount=1, encoding="utf-8", delay=True)
_fh.setFormatter(logging.Formatter("%(asctime)s %(message)s"))
logger.addHandler(_fh)
logger.addHandler(logging.StreamHandler())


def log(*a):
    logger.info(" ".join(str(x) for x in a))


# ---------------------------------------------------------------- settings
DEFAULTS = {"BOT_TOKEN": "", "CHAT_ID": "", "TOPIC_ID": "", "TOPIC_IN_ID": "", "TOPIC_OUT_ID": "",
            "TOPIC_ALERT_ID": "", "CONTROL": "members", "LANGUAGE": "en",
            "SENDERS": "VF-Cash,Vodafone,InstaPay", "KEYWORDS": "instapay,إنستاباي,انستاباي,vodafone cash,فودافون كاش",
            "SHOW_RAW": "0", "SHOW_BALANCE": "1", "SHOW_FEE": "1", "SHOW_REF": "1",
            "TODAY_TOTAL": "1", "TODAY_SCOPE": "all", "NOTIFY_START": "1",
            "DAILY_REPORT": "", "AUTO_BACKUP": "off", "POLL_SECONDS": "15",
            "BACKFILL": "0", "HEALTHCHECK_URL": ""}


def read_env():
    d = {}
    if os.path.exists(ENV_FILE):
        for line in open(ENV_FILE, encoding="utf-8"):
            s = line.strip()
            if s and not s.startswith("#") and "=" in s:
                k, v = s.split("=", 1)
                d[k.strip()] = v.strip().strip("'\"")
    return d


def write_env(updates):
    """Change only the given keys. An empty value removes the line (the default applies)."""
    lines = open(ENV_FILE, encoding="utf-8").read().splitlines() if os.path.exists(ENV_FILE) else []
    seen, out = set(), []
    for line in lines:
        s = line.strip()
        if s and not s.startswith("#") and "=" in s:
            k = s.split("=", 1)[0].strip()
            if k in updates:
                seen.add(k)
                if updates[k] != "":
                    out.append(f"{k}={updates[k]}")
                continue
        out.append(line)
    for k, v in updates.items():
        if k not in seen and v != "":
            out.append(f"{k}={v}")
    tmp = ENV_FILE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write("\n".join(out) + "\n")
    os.chmod(tmp, 0o600)
    os.replace(tmp, ENV_FILE)


def validate_settings(v, env):
    """Returns (clean values to write, errors by key)."""
    clean, err = {}, {}
    for k in DEFAULTS:
        if k not in v:
            continue
        x = str(v[k]).strip()
        if "\n" in x or "\r" in x:
            err[k] = "No line breaks."
            continue
        if k == "BOT_TOKEN":
            if x == "":
                continue                                   # keep the saved token
            if not re.fullmatch(r"\d{5,}:[A-Za-z0-9_-]{20,}", x):
                err[k] = "This does not look like a bot token (like 123456:ABC...)."
                continue
        elif k == "CHAT_ID" and x and not re.fullmatch(r"-?\d+(,\s*-?\d+)*", x):
            err[k] = "Numbers only, like -1001234567890."
        elif k in ("TOPIC_ID", "TOPIC_IN_ID", "TOPIC_OUT_ID", "TOPIC_ALERT_ID") and x and not re.fullmatch(r"\d+", x):
            err[k] = "Digits only."
        elif k == "CONTROL" and x not in ("members", "admins"):
            err[k] = "Choose members or admins."
        elif k == "LANGUAGE" and x not in ("en", "ar"):
            err[k] = "Choose en or ar."
        elif k == "SENDERS" and not [s for s in x.split(",") if s.strip()]:
            err[k] = "At least one sender name."
        elif k in ("SHOW_RAW", "SHOW_BALANCE", "SHOW_FEE", "SHOW_REF", "TODAY_TOTAL", "NOTIFY_START", "BACKFILL") and x not in ("0", "1"):
            err[k] = "Invalid."
        elif k == "TODAY_SCOPE" and x not in ("all", "rail"):
            err[k] = "Choose all or rail."
        elif k == "AUTO_BACKUP" and x not in ("off", "daily", "weekly"):
            err[k] = "Choose off, daily, or weekly."
        elif k == "DAILY_REPORT" and x and not re.fullmatch(r"([01]\d|2[0-3]):[0-5]\d", x):
            err[k] = "Use HH:MM, like 22:00."
        elif k == "POLL_SECONDS" and not (x.isdigit() and 5 <= int(x) <= 3600):
            err[k] = "A number from 5 to 3600."
        elif k == "HEALTHCHECK_URL" and x and not x.startswith(("http://", "https://")):
            err[k] = "Must start with https://"
        if k not in err:
            clean[k] = x.replace(" ", "") if k in ("CHAT_ID",) else x
    return clean, err


# ------------------------------------------------------------ dashboard auth
def load_cfg():
    try:
        return json.load(open(DASH_FILE, encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def save_cfg(c):
    tmp = DASH_FILE + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(c, f)
    os.chmod(tmp, 0o600)
    os.replace(tmp, DASH_FILE)


def hash_pw(pw, salt):
    return hashlib.pbkdf2_hmac("sha256", pw.encode(), bytes.fromhex(salt), 150_000).hex()


def set_password(c, pw):
    c["salt"] = secrets.token_hex(16)
    c["hash"] = hash_pw(pw, c["salt"])


def check_pw(pw):
    c = load_cfg()
    return "hash" in c and hmac.compare_digest(hash_pw(pw, c["salt"]), c["hash"])


SESSIONS = {}          # token -> {"csrf":..., "exp":...}
FAILS = {}             # ip -> (count, locked_until)
SESSION_SECONDS = 12 * 3600


def new_session():
    now = time.time()
    for k in [k for k, v in SESSIONS.items() if v["exp"] <= now]:
        SESSIONS.pop(k, None)
    tok = secrets.token_urlsafe(32)
    SESSIONS[tok] = {"csrf": secrets.token_urlsafe(16), "exp": now + SESSION_SECONDS}
    return tok


# -------------------------------------------------------------- bot control
def pid_alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    try:
        if open(f"/proc/{pid}/stat").read().split(") ")[-1].split()[0] == "Z":
            return False
    except OSError:
        pass
    return True


def tail_text(path, n):
    try:
        with open(path, "rb") as f:
            f.seek(0, 2)
            size = f.tell()
            f.seek(max(0, size - 600_000))
            data = f.read().decode("utf-8", "replace")
    except OSError:
        return ""
    return "\n".join(data.splitlines()[-n:])


class Supervisor(threading.Thread):
    def __init__(self):
        super().__init__(daemon=True)
        try:
            self.want = bool(json.load(open(STATE_FILE)).get("want", True))
        except (OSError, ValueError):
            self.want = True
        self.proc, self.started_at, self.fails, self.next_try = None, 0.0, 0, 0.0
        self.restarts, self.last_error, self.lock = 0, "", threading.RLock()
        self.expected = False                              # True while we stop the bot on purpose

    def save(self):
        json.dump({"want": self.want}, open(STATE_FILE, "w"))

    def pid(self):
        if self.proc is not None:
            if self.proc.poll() is None:
                return self.proc.pid
            self.on_exit(self.proc.returncode)
            self.proc = None
        try:
            pid = int(open(BOT_PID).read().strip())
        except (OSError, ValueError):
            return None
        return pid if pid_alive(pid) else None

    def on_exit(self, code):
        if self.expected:                                  # stopped from the dashboard: not an error
            self.expected, self.last_error, self.fails = False, "", 0
            return
        ran = time.time() - self.started_at
        self.fails = self.fails + 1 if ran < 30 else 0
        self.next_try = time.time() + (min(60, 2 ** self.fails) if self.fails else 2)
        err = tail_text(BOT_ERR, 8).strip()
        self.last_error = (err[-500:] or f"The bot stopped (exit code {code}).") if code not in (0, None) or err else ""
        log("bot exited", code, self.last_error[:120])

    def start_bot(self):
        with self.lock:
            if self.pid() or not read_env().get("BOT_TOKEN"):
                return                                     # no token yet: nothing to start
            err = open(BOT_ERR, "wb")
            self.proc = subprocess.Popen([sys.executable, BOT], cwd=HERE, stdin=subprocess.DEVNULL,
                                         stdout=err, stderr=err, start_new_session=True)
            err.close()
            self.started_at, self.last_error = time.time(), ""
            self.restarts += 1
            log("bot started, pid", self.proc.pid)

    def stop_bot(self):
        with self.lock:
            self.want = False
            self.save()
            pid = self.pid()
            if not pid:
                return
            self.expected = True
            try:
                os.kill(pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            for _ in range(40):
                if not self.pid():
                    return
                time.sleep(0.2)
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            time.sleep(0.5)
            self.pid()

    def restart_bot(self):
        with self.lock:
            self.stop_bot()
            self.want, self.fails, self.next_try = True, 0, 0.0
            self.save()
            self.start_bot()

    def begin(self):
        with self.lock:
            self.want, self.fails, self.next_try = True, 0, 0.0
            self.save()
            self.start_bot()

    def run(self):
        while True:
            try:
                pid = self.pid()
                if self.want and not pid and time.time() >= self.next_try:
                    self.start_bot()
                elif pid and self.started_at and time.time() - self.started_at > 60:
                    self.fails = 0
            except Exception as ex:
                log("supervisor error:", ex)
            time.sleep(2)


SUP = Supervisor()


def run_bot_cli(args, timeout=60, extra_env=None):
    env = dict(os.environ)
    env.update(extra_env or {})
    try:
        p = subprocess.run([sys.executable, BOT] + args, cwd=HERE, capture_output=True, text=True,
                           timeout=timeout, env=env)
        return (p.stdout + ("\n" + p.stderr if p.stderr.strip() else "")).strip()
    except subprocess.TimeoutExpired:
        return "Timed out."


# ------------------------------------------------------------------ database
def bot_version():
    try:
        m = re.search(r'VERSION\s*=\s*"([^"]+)"', open(BOT, encoding="utf-8").read())
        return m.group(1) if m else "1.0.0"
    except OSError:
        return "1.0.0"


def ensure_schema():
    c = sqlite3.connect(DB_PATH)
    try:
        pi_db.init_db(c)
        if "topic_kind" not in {r[1] for r in c.execute("pragma table_info(sms_raw)")}:
            c.execute("alter table sms_raw add column topic_kind text default ''")
            c.commit()
    finally:
        c.close()


def db():
    c = sqlite3.connect(DB_PATH, timeout=20)
    c.row_factory = sqlite3.Row
    c.execute("pragma journal_mode=wal")
    return c


def meta(c, k, d=None):
    r = c.execute("select v from meta where k=?", (k,)).fetchone()
    return r[0] if r else d


def ips():
    out = set()
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        out.add(s.getsockname()[0])
        s.close()
    except OSError:
        pass
    return sorted(out)


# ----------------------------------------------------------------------- api
def api_status():
    c = db()
    try:
        hb = json.loads(meta(c, "hb", "null") or "null")
        env = read_env()
        pid = SUP.pid()
        if hb and pid and hb.get("pid") != pid:
            hb = None                                          # heartbeat of an earlier process
        q = lambda s, *a: c.execute(s, a).fetchone()[0]
        today = datetime.now().strftime("%F")
        rows = c.execute(
            "select rail, sum(case direction when 'in' then amount else 0 end) in_sum, "
            "sum(case when direction='in' then 1 else 0 end) in_n, "
            "sum(case direction when 'out' then amount else 0 end) out_sum, "
            "sum(case when direction='out' then 1 else 0 end) out_n from events "
            "where substr(received,1,10)=? and status!='void' group by rail order by rail", (today,)).fetchall()
        latest = c.execute("select id,rail,direction,amount,party,received from events where status!='void' "
                           "order by received desc, id desc limit 8").fetchall()
        uptime = 0
        if pid and hb and hb.get("pid") == pid:
            uptime = int(time.time() - hb.get("started", time.time()))
        return {
            "version": bot_version(),
            "sup": {"want": SUP.want, "running": bool(pid), "pid": pid, "uptime": uptime,
                    "restarts": SUP.restarts, "last_error": SUP.last_error},
            "hb": hb,
            "settings": {"token_set": bool(env.get("BOT_TOKEN")), "chat_set": bool(env.get("CHAT_ID"))},
            "today": [dict(r) for r in rows],
            "latest": [dict(r) for r in latest],
            "counts": {
                "waiting": q("select count(*) from sms_raw where sent=0"),
                "stored": q("select count(*) from events where status!='void'"),
                "unparsed": q("select count(*) from sms_raw r where rail not in ('skip','dup','noise') and not exists "
                              "(select 1 from events e where e.raw_id=r.id)"),
                "noise": q("select count(*) from sms_raw where rail='noise'"),
                "dups": q("select count(*) from sms_raw where rail='dup'"),
                "hidden": q("select count(*) from sms_raw where rail='skip'"),
            },
        }
    finally:
        c.close()


def api_payments(qs):
    where, args = ["1=1"], []
    if qs.get("rail"):
        where.append("e.rail=?")
        args.append(qs["rail"])
    if qs.get("status"):
        where.append("e.status=?")
        args.append(qs["status"])
    if qs.get("q"):
        where.append("(e.party like ? or e.ref like ? or e.category like ? or e.note like ? "
                     "or r.body like ? or cast(e.amount as text) like ?)")
        args += [f"%{qs['q']}%"] * 6
    off = int(qs.get("offset") or 0)
    c = db()
    try:
        rows = c.execute("select e.*, r.body, r.sender from events e left join sms_raw r on r.id=e.raw_id "
                         f"where {' and '.join(where)} order by e.received desc, e.id desc limit 41 offset ?",
                         args + [off]).fetchall()
        return {"items": [dict(r) for r in rows[:40]], "more": len(rows) > 40}
    finally:
        c.close()


def to_float(x, required=False):
    x = str(x).strip().replace(",", "")
    if x == "":
        if required:
            raise ValueError("The amount is required.")
        return None
    return float(x)


def api_payment_edit(pid, v):
    fields = {}
    try:
        if "direction" in v:
            if v["direction"] not in ("in", "out"):
                return {"error": "Invalid direction."}
            fields["direction"] = v["direction"]
        if "amount" in v:
            fields["amount"] = to_float(v["amount"], True)
        for k in ("balance", "fee"):
            if k in v:
                fields[k] = to_float(v[k])
    except ValueError as ex:
        return {"error": str(ex) if "required" in str(ex) else "Numbers only."}
    if "rail" in v:
        if v["rail"] not in ("vf", "instapay", "other"):
            return {"error": "Invalid rail."}
        fields["rail"] = v["rail"]
    if "status" in v:
        if v["status"] not in ("provisional", "confirmed", "old", "void"):
            return {"error": "Invalid status."}
        fields["status"] = v["status"]
    for k, col in (("party", "party"), ("ref", "ref"), ("time", "received"),
                   ("category", "category"), ("note", "note")):
        if k in v:
            val = str(v[k]).strip()[:200]
            fields[col] = val if k in ("category", "note") else (val or None)
    if not fields:
        return {"error": "Nothing to change."}
    c = db()
    try:
        cur = c.execute(f"update events set {', '.join(k + '=?' for k in fields)} where id=?", list(fields.values()) + [pid])
        c.commit()
        return {"ok": True} if cur.rowcount else {"error": "Payment not found."}
    finally:
        c.close()


def api_payment_resend(pid):
    c = db()
    try:
        r = c.execute("select raw_id from events where id=?", (pid,)).fetchone()
        if not r or not r["raw_id"]:
            return {"error": "No original message for this payment."}
        c.execute("update sms_raw set sent=0, delivered='' where id=?", (r["raw_id"],))
        c.commit()
        return {"ok": True}
    finally:
        c.close()


def api_messages(qs):
    kind, off = qs.get("kind", "all"), int(qs.get("offset") or 0)
    cond = {"unparsed": "r.rail not in ('skip','dup','noise') and not exists (select 1 from events e where e.raw_id=r.id)",
            "noise": "r.rail='noise'", "dup": "r.rail='dup'", "skip": "r.rail='skip'"}.get(kind, "1=1")
    args = []
    if qs.get("q"):
        cond += " and (r.body like ? or r.sender like ?)"
        args = [f"%{qs['q']}%"] * 2
    c = db()
    try:
        rows = c.execute("select r.id,r.sender,r.body,r.received,r.rail,(select id from events e where e.raw_id=r.id) as event_id "
                         f"from sms_raw r where {cond} order by r.id desc limit 41 offset ?", args + [off]).fetchall()
        return {"items": [dict(r) for r in rows[:40]], "more": len(rows) > 40}
    finally:
        c.close()


def api_logs(qs):
    n = max(10, min(int(qs.get("n") or 200), 2000))
    src = qs.get("src", "bot")
    if src == "err":
        return {"text": tail_text(BOT_ERR, n)}
    if src == "manager":
        return {"text": tail_text(MGR_LOG, n)}
    text = tail_text(BOT_LOG, n)
    if len(text.splitlines()) < n and os.path.exists(BOT_LOG + ".1"):
        text = tail_text(BOT_LOG + ".1", n - len(text.splitlines())) + "\n" + text
    return {"text": text.strip("\n")}


DEFAULT_RULES = {}


def rules_defaults():
    if not DEFAULT_RULES:
        try:
            DEFAULT_RULES.update(json.loads(run_bot_cli(["--rules-default"], 20)))
        except ValueError:
            pass
    return DEFAULT_RULES


def api_rules_get():
    d = rules_defaults()
    cur = json.loads(json.dumps(d))
    try:
        f = json.load(open(RULES_FILE, encoding="utf-8"))
        for k in cur:
            if isinstance(f.get(k), list):
                cur[k] = f[k]
    except (OSError, ValueError):
        pass
    return {"rules": cur, "defaults": d, "presets": pi_parser.BANK_PRESETS}


def clean_rules(r):
    d = rules_defaults()
    out = {}
    for k in d:
        lst = r.get(k, d[k])
        if not isinstance(lst, list) or len(lst) > 500:
            raise ValueError(f"Invalid list: {k}")
        out[k] = [str(x).strip()[:80] for x in lst if str(x).strip() and "\n" not in str(x)]
    return out


def api_tg_token(token):
    token = token or read_env().get("BOT_TOKEN", "")
    if not token:
        return {"error": "Enter a token first."}
    try:
        with urllib.request.urlopen(f"https://api.telegram.org/bot{token}/getMe", timeout=15) as r:
            return {"ok": True, "username": json.load(r)["result"]["username"]}
    except Exception:
        return {"error": "Telegram rejected the token or cannot be reached."}


def export_csv_bytes():
    c = db()
    try:
        buf = io.StringIO()
        w = csv.writer(buf)
        w.writerow(["id", "received", "rail", "direction", "amount", "fee", "balance",
                    "party", "ref", "status", "category", "note"])
        w.writerows(c.execute("select id,received,rail,direction,amount,fee,balance,party,ref,status,category,note "
                              "from events order by received, id").fetchall())
        return ("\ufeff" + buf.getvalue()).encode("utf-8")
    finally:
        c.close()


def backup_bytes():
    path = P("dl_backup.tmp")
    src = dst = None
    try:
        src, dst = sqlite3.connect(DB_PATH), sqlite3.connect(path)
        src.backup(dst)
        dst.close()
        dst = None
        src.close()
        src = None
        with open(path, "rb") as f:
            return f.read()
    finally:
        if dst is not None:
            dst.close()
        if src is not None:
            src.close()
        if os.path.exists(path):
            os.remove(path)


def restore_backup_b64(b64_data):
    if not b64_data or not isinstance(b64_data, str):
        return {"error": "No backup file provided."}
    try:
        raw = base64.b64decode(b64_data, validate=True)
    except Exception:
        return {"error": "Invalid backup encoding."}
    if len(raw) < 100 or not raw.startswith(b"SQLite format 3\x00"):
        return {"error": "This file is not a valid SQLite database."}
    tmp = P("restore_upload.tmp")
    src = dst = None
    was_running = bool(SUP.pid()) or SUP.want
    try:
        with open(tmp, "wb") as f:
            f.write(raw)
        src = sqlite3.connect(tmp)
        chk = src.execute("pragma quick_check").fetchone()
        if not chk or chk[0] != "ok":
            return {"error": "Database integrity check failed."}
        tables = {r[0] for r in src.execute("select name from sqlite_master where type='table'")}
        if not {"sms_raw", "events", "state", "meta"}.issubset(tables):
            return {"error": "This database is not a Payment Inbox backup."}
        if SUP.pid():
            SUP.stop_bot()
        dst = sqlite3.connect(DB_PATH, timeout=30)
        src.backup(dst)
        dst.commit()
        dst.close()
        dst = None
        src.close()
        src = None
        ensure_schema()
        if was_running and read_env().get("BOT_TOKEN"):
            SUP.begin()
        return {"ok": True}
    except sqlite3.DatabaseError:
        return {"error": "Could not read this SQLite database."}
    finally:
        if dst is not None:
            dst.close()
        if src is not None:
            src.close()
        if os.path.exists(tmp):
            os.remove(tmp)


def restart_self():
    log("restarting the dashboard")
    os.execv(sys.executable, [sys.executable, os.path.abspath(__file__)])


# ---------------------------------------------------------------------- http
class H(BaseHTTPRequestHandler):
    server_version = "PaymentInbox"

    def log_message(self, *a):
        pass

    # helpers
    def session(self):
        ck = SimpleCookie(self.headers.get("Cookie", ""))
        tok = ck["pi_session"].value if "pi_session" in ck else ""
        s = SESSIONS.get(tok)
        if s and s["exp"] > time.time():
            s["exp"] = time.time() + SESSION_SECONDS
            return tok, s
        SESSIONS.pop(tok, None)
        return None, None

    def send(self, code, body, ctype="application/json; charset=utf-8", headers=None):
        if isinstance(body, (dict, list)):
            body = json.dumps(body, ensure_ascii=False).encode("utf-8")
        elif isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Security-Policy", "default-src 'self'; script-src 'unsafe-inline'; "
                         "style-src 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'")
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def host_ok(self):
        if load_cfg().get("lan"):
            return True
        local = ("127.0.0.1", "localhost", "[::1]")
        if self.headers.get("Host", "").split(":")[0] not in local:
            return False
        for h in ("Origin", "Referer"):
            v = self.headers.get(h, "")
            if v and (urllib.parse.urlparse(v).hostname or "") not in ("127.0.0.1", "localhost", "::1"):
                return False
        return True

    def body(self, max_bytes=2_000_000):
        n = int(self.headers.get("Content-Length") or 0)
        if n > max_bytes:
            raise ValueError("too large")
        raw = self.rfile.read(n) if n else b""
        return json.loads(raw.decode("utf-8")) if raw else {}

    def cookie_headers(self, tok):
        return {"Set-Cookie": f"pi_session={tok}; HttpOnly; SameSite=Strict; Path=/; Max-Age={SESSION_SECONDS}"}

    # routing
    def do_GET(self):
        self.route("GET")

    def do_POST(self):
        self.route("POST")

    def route(self, method):
        try:
            if not self.host_ok():
                return self.send(403, {"error": "Host not allowed"})
            u = urllib.parse.urlparse(self.path)
            path, qs = u.path, {k: v[0] for k, v in urllib.parse.parse_qs(u.query).items()}
            if method == "GET" and path == "/":
                return self.send(200, open(UI_FILE, encoding="utf-8").read(), "text/html; charset=utf-8")
            if method == "GET" and path == "/manifest.webmanifest":
                return self.send(200, {
                    "name": "Payment Inbox", "short_name": "PayInbox", "start_url": "/",
                    "display": "standalone", "background_color": "#0e1215", "theme_color": "#0f766e",
                    "icons": [{"src": "/icon.svg", "sizes": "any", "type": "image/svg+xml"}],
                }, "application/manifest+json; charset=utf-8")
            if method == "GET" and path == "/icon.svg":
                svg = ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128">'
                       '<rect width="128" height="128" rx="28" fill="#0f766e"/>'
                       '<text x="64" y="80" font-size="64" text-anchor="middle" fill="#fff" '
                       'font-family="system-ui,sans-serif" font-weight="700">£</text></svg>')
                return self.send(200, svg, "image/svg+xml; charset=utf-8")
            tok, sess = self.session()
            cfg = load_cfg()
            if method == "GET" and path == "/api/state":
                return self.send(200, {"needs_setup": "hash" not in cfg, "authed": bool(sess),
                                       "csrf": sess["csrf"] if sess else ""})
            if method == "POST" and path in ("/api/login", "/api/setup"):
                return self.auth(path, cfg)
            if not sess:
                return self.send(401, {"error": "Not logged in"})
            if method == "POST" and self.headers.get("X-CSRF") != sess["csrf"]:
                return self.send(403, {"error": "Bad request token"})
            if method == "GET":
                return self.get(path, qs)
            return self.post(path, tok)
        except (BrokenPipeError, ConnectionResetError):
            pass
        except Exception as ex:
            log("request error:", self.path, type(ex).__name__, ex)
            try:
                self.send(500, {"error": f"{type(ex).__name__}: {ex}"})
            except Exception:
                pass

    def auth(self, path, cfg):
        d = self.body()
        pw = str(d.get("password", ""))
        now = time.time()
        for k in [k for k, (_, u) in FAILS.items() if u and u <= now]:
            FAILS.pop(k, None)
        ip = self.client_address[0]
        cnt, until = FAILS.get(ip, (0, 0))
        if until > now:
            return self.send(429, {"error": f"Too many attempts. Wait {int(until - now)} seconds."})
        if path == "/api/setup":
            if "hash" in cfg:
                return self.send(400, {"error": "A password is already set."})
            if len(pw) < 6:
                return self.send(400, {"error": "At least 6 characters."})
            set_password(cfg, pw)
            save_cfg(cfg)
        elif not check_pw(pw):
            cnt += 1
            FAILS[ip] = (cnt, time.time() + 60 if cnt >= 5 else 0)
            return self.send(401, {"error": "Wrong password."})
        FAILS.pop(ip, None)
        return self.send(200, {"ok": True}, headers=self.cookie_headers(new_session()))

    def get(self, path, qs):
        if path == "/api/status":
            return self.send(200, api_status())
        if path == "/api/payments":
            return self.send(200, api_payments(qs))
        if path == "/api/messages":
            return self.send(200, api_messages(qs))
        if path == "/api/logs":
            return self.send(200, api_logs(qs))
        if path == "/api/rules":
            return self.send(200, api_rules_get())
        if path == "/api/chats":
            c = db()
            try:
                seen = json.loads(meta(c, "seen_chats", "{}") or "{}")
            finally:
                c.close()
            return self.send(200, {"chats": seen})
        if path == "/api/settings":
            env, cfg = read_env(), load_cfg()
            vals = {k: env.get(k, DEFAULTS[k]) for k in DEFAULTS if k != "BOT_TOKEN"}
            tok = env.get("BOT_TOKEN", "")
            return self.send(200, {"values": vals, "token_set": bool(tok), "token_hint": tok[-4:],
                                   "presets": pi_parser.BANK_PRESETS,
                                   "network": {"lan": bool(cfg.get("lan")), "port": int(cfg.get("port", 8080)), "ips": ips()}})
        if path == "/download/export.csv":
            return self.send(200, export_csv_bytes(), "text/csv; charset=utf-8",
                             {"Content-Disposition": "attachment; filename=payments.csv"})
        if path == "/download/backup.sqlite3":
            return self.send(200, backup_bytes(), "application/octet-stream",
                             {"Content-Disposition": "attachment; filename=payment_inbox_backup.sqlite3"})
        return self.send(404, {"error": "Not found"})

    def post(self, path, tok):
        d = self.body(20_000_000 if path == "/api/backup/restore" else 2_000_000)
        if path == "/api/backup/restore":
            return self.send(200, restore_backup_b64(d.get("data", "")))
        m = re.fullmatch(r"/api/bot/(start|stop|restart)", path)
        if m:
            {"start": SUP.begin, "stop": SUP.stop_bot, "restart": SUP.restart_bot}[m.group(1)]()
            return self.send(200, {"ok": True})
        if path == "/api/logout":
            SESSIONS.pop(tok, None)
            return self.send(200, {"ok": True}, headers={"Set-Cookie": "pi_session=; Max-Age=0; Path=/"})
        if path in ("/api/telegram/demo", "/api/telegram/report", "/api/telegram/check"):
            arg = {"demo": "--demo", "report": "--report", "check": "--check"}[path.rsplit("/", 1)[1]]
            return self.send(200, {"output": run_bot_cli([arg], 90) or "(no output)"})
        if path == "/api/telegram/token":
            return self.send(200, api_tg_token(str(d.get("token", "")).strip()))
        if path == "/api/reconcile":
            rail, amt = str(d.get("rail", "")), str(d.get("amount", "")).strip()
            if not amt:
                return self.send(200, {"error": "Enter the balance."})
            return self.send(200, {"output": run_bot_cli(["--reconcile", rail, amt], 30)})
        m = re.fullmatch(r"/api/payments/(\d+)", path)
        if m:
            return self.send(200, api_payment_edit(int(m.group(1)), d.get("values", {})))
        m = re.fullmatch(r"/api/payments/(\d+)/resend", path)
        if m:
            return self.send(200, api_payment_resend(int(m.group(1))))
        m = re.fullmatch(r"/api/messages/(\d+)/reparse", path)
        if m:
            try:
                return self.send(200, json.loads(run_bot_cli(["--reparse", m.group(1)], 30).splitlines()[-1]))
            except (ValueError, IndexError):
                return self.send(200, {"error": "The bot could not process this message."})
        if path == "/api/rules":
            try:
                rules = clean_rules(d.get("rules", {}))
            except ValueError as ex:
                return self.send(200, {"error": str(ex)})
            json.dump(rules, open(RULES_FILE, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
            if d.get("restart") and SUP.want:
                threading.Thread(target=SUP.restart_bot, daemon=True).start()
            return self.send(200, {"ok": True})
        if path == "/api/rules/test":
            try:
                rules = clean_rules(d.get("rules", {}))
            except ValueError as ex:
                return self.send(200, {"error": str(ex)})
            out = run_bot_cli(["--preview", str(d.get("text", ""))[:2000], str(d.get("sender", ""))[:60]], 20,
                              {"PI_RULES_JSON": json.dumps(rules, ensure_ascii=False)})
            try:
                return self.send(200, json.loads(out.splitlines()[-1]))
            except (ValueError, IndexError):
                return self.send(200, {"error": out[-300:] or "Test failed."})
        if path == "/api/logs/clear":
            for f in (BOT_LOG, BOT_LOG + ".1", BOT_ERR, MGR_LOG):
                if os.path.exists(f):
                    open(f, "w").close()
            return self.send(200, {"ok": True})
        if path == "/api/settings":
            env = read_env()
            clean, err = validate_settings(d.get("values", {}), env)
            if err:
                return self.send(200, {"errors": err})
            write_env(clean)
            if d.get("restart") and clean and read_env().get("BOT_TOKEN") and (SUP.want or clean.get("BOT_TOKEN")):
                threading.Thread(target=SUP.restart_bot, daemon=True).start()
            return self.send(200, {"ok": True})
        if path == "/api/password":
            if not check_pw(str(d.get("old", ""))):
                return self.send(200, {"error": "The current password is wrong."})
            new = str(d.get("new", ""))
            if len(new) < 6:
                return self.send(200, {"error": "At least 6 characters."})
            cfg = load_cfg()
            set_password(cfg, new)
            save_cfg(cfg)
            keep = SESSIONS.get(tok)                         # log out other devices, keep this one
            SESSIONS.clear()
            if keep:
                SESSIONS[tok] = keep
            return self.send(200, {"ok": True})
        if path == "/api/network":
            port = str(d.get("port", "")).strip()
            if not (port.isdigit() and 1024 <= int(port) <= 65535):
                return self.send(200, {"error": "Port must be 1024 to 65535."})
            cfg = load_cfg()
            cfg["lan"], cfg["port"] = bool(d.get("lan")), int(port)
            save_cfg(cfg)
            threading.Timer(1.0, restart_self).start()
            return self.send(200, {"ok": True, "url": f"http://{self.headers.get('Host', '127.0.0.1').split(':')[0]}:{port}/"})
        return self.send(404, {"error": "Not found"})


def main():
    if fcntl is not None:
        lock = open(P("manager.lock"), "w")
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            sys.exit("The manager is already running")
    open(P("manager.pid"), "w").write(str(os.getpid()))
    ensure_schema()
    SUP.start()
    if SUP.want and not SUP.pid():
        SUP.next_try = 0
    cfg = load_cfg()
    port, host = int(cfg.get("port", 8080)), "0.0.0.0" if cfg.get("lan") else "127.0.0.1"
    try:
        srv = ThreadingHTTPServer((host, port), H)
    except OSError as ex:
        log("cannot open the dashboard port:", ex)
        sys.exit(1)
    srv.daemon_threads = True
    log(f"dashboard on http://{host}:{port}")
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
