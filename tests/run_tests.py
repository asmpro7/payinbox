#!/usr/bin/env python3
"""End-to-end test: real manager + real bot + fake Telegram + fake termux-sms-list.

Run:  python3 tests/run_tests.py          (exit code 0 = everything passed)
Starts everything in a temp folder on free local ports, drives the dashboard API like the UI does,
then cleans up. Needs only the Python standard library.
"""
import base64
import http.cookiejar
import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TD = tempfile.mkdtemp(prefix="pi_test_")
APP = os.path.join(TD, "app")


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


MOCK_PORT, DASH_PORT = free_port(), free_port()
BASE = f"http://127.0.0.1:{DASH_PORT}"
procs = []
cj = http.cookiejar.CookieJar()
opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(cj))
csrf = [""]
fails = [0]


def jw(name, obj):
    with open(os.path.join(TD, name), "w", encoding="utf-8") as f:
        json.dump(obj, f, ensure_ascii=False)


def call(path, body=None, raw=False):
    h = {"X-CSRF": csrf[0]}
    data = None
    if body is not None:
        data = json.dumps(body).encode()
        h["Content-Type"] = "application/json"
    try:
        r = opener.open(urllib.request.Request(BASE + path, data=data, headers=h), timeout=120)
        b = r.read()
        return (r.status, b) if raw else (r.status, json.loads(b or b"{}"))
    except urllib.error.HTTPError as e:
        b = e.read()
        try:
            return e.code, json.loads(b)
        except ValueError:
            return e.code, b[:200]


def ok(name, cond, extra=""):
    print(("PASS " if cond else "FAIL ") + name + ("" if cond or not extra else "  | " + str(extra)[:300]))
    if not cond:
        fails[0] += 1


def wait(fn, secs=30):
    t = time.time()
    while time.time() - t < secs:
        try:
            v = fn()
        except (urllib.error.URLError, ConnectionError, OSError):
            v = None                                   # server not up yet
        if v:
            return v
        time.sleep(0.5)
    return None


def status():
    return call("/api/status")[1]


def sent_messages():
    p = os.path.join(TD, "sent.log")
    return [json.loads(l) for l in open(p, encoding="utf-8")] if os.path.exists(p) else []


def setup():
    os.makedirs(APP)
    for f in ("i18n.py", "sms_parser.py", "db.py", "telegram_api.py", "bot.py", "manager.py", "ui.html"):
        shutil.copy(os.path.join(ROOT, "src", f), APP)
    with open(os.path.join(APP, ".env"), "w") as f:
        f.write(f"TG_API=http://127.0.0.1:{MOCK_PORT}\nPOLL_SECONDS=5\n")
    jw("app/dashboard.json", {"port": DASH_PORT})
    jw("updates.json", [])
    jw("sms.json", [])
    env = dict(os.environ, TEST_DIR=TD, PORT=str(MOCK_PORT),
               PATH=os.path.join(ROOT, "tests", "fake_bin") + os.pathsep + os.environ["PATH"])
    procs.append(subprocess.Popen([sys.executable, os.path.join(ROOT, "tests", "mock_telegram.py")], env=env))
    procs.append(subprocess.Popen([sys.executable, "manager.py"], cwd=APP, env=env,
                                  stdout=open(os.path.join(TD, "manager.out"), "w"), stderr=subprocess.STDOUT))
    if not wait(lambda: call("/api/state")[0] == 200, 15):
        raise SystemExit("manager did not start: " + open(os.path.join(TD, "manager.out")).read())


def teardown():
    for f in ("bot.pid", "manager.pid"):
        try:
            os.kill(int(open(os.path.join(APP, f)).read()), signal.SIGTERM)
        except Exception:
            pass
    for p in procs:
        p.terminate()
    time.sleep(0.5)
    shutil.rmtree(TD, ignore_errors=True)


def run():
    # ---- login / security
    c, r = call("/api/state")
    ok("first run asks to create a password", r["needs_setup"] is True)
    ok("API needs login", call("/api/status")[0] == 401)
    ok("short password rejected", call("/api/setup", {"password": "123"})[0] == 400)
    ok("password created", call("/api/setup", {"password": "secret1"})[1].get("ok"))
    csrf[0] = call("/api/state")[1]["csrf"]
    ok("session + csrf token", bool(csrf[0]))
    try:
        opener.open(urllib.request.Request(BASE + "/api/bot/stop", data=b"{}", headers={"Content-Type": "application/json"}))
        ok("POST without csrf token is refused", False)
    except urllib.error.HTTPError as e:
        ok("POST without csrf token is refused", e.code == 403)
    ok("bot does not start without a token", not status()["sup"]["running"] and not status()["settings"]["token_set"])
    ok("status exposes version", bool(status().get("version")))

    # ---- settings validation and token privacy
    ok("bad token rejected", "BOT_TOKEN" in call("/api/settings", {"values": {"BOT_TOKEN": "bad"}})[1].get("errors", {}))
    ok("field validation", set(call("/api/settings", {"values": {"POLL_SECONDS": "1", "CHAT_ID": "abc"}})[1].get("errors", {})) == {"POLL_SECONDS", "CHAT_ID"})
    token = "123456:ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef"
    ok("token saved", call("/api/settings", {"values": {"BOT_TOKEN": token, "LANGUAGE": "en", "SENDERS": "VF-Cash,Vodafone,InstaPay,CIB"}, "restart": True})[1].get("ok"))
    s = call("/api/settings")[1]
    ok("token never returned", "BOT_TOKEN" not in s["values"] and s["token_set"] and s["token_hint"] == "cdef")
    ok("settings exposes bank presets", len(s.get("presets", [])) >= 5)
    st = wait(lambda: (lambda x: x if x["sup"]["running"] and x["hb"] and x["hb"]["mode"] == "setup" else None)(status()))
    ok("bot runs in setup mode until a group is chosen", st is not None)

    # ---- chats seen (what the user clicks in Settings)
    jw("updates.json", [{"update_id": 1, "message": {"chat": {"id": -100849811129, "type": "supergroup", "title": "Charity Team"},
                          "from": {"id": 7}, "text": "/start@CharityBot", "message_thread_id": 37073, "is_topic_message": True,
                          "reply_to_message": {"forum_topic_created": {"name": "Payments"}}}}])
    chats = wait(lambda: call("/api/chats")[1].get("chats") or None)
    ok("group and topic discovered", chats and chats.get("-100849811129", {}).get("topics", {}).get("37073") == "Payments", chats)

    # ---- go live with SMS
    jw("sms.json", [
        {"_id": 1, "number": "VF-Cash", "received": "2026-12-14 10:00:00", "body": "تم استلام مبلغ 250.00 جنيه من 01001234567. رصيدك الحالي 1250.00 جنيه. رقم العملية 123456789"},
        {"_id": 2, "number": "VF-Cash", "received": "2026-12-14 11:00:00", "body": "Your verification code is 482913"},
        {"_id": 3, "number": "VF-Cash", "received": "2026-12-14 12:00:00", "body": "عرض خاص من فودافون كاش خصم 20%"},
        {"_id": 4, "number": "VF-Cash", "received": "2026-12-14 12:30:00", "body": "حصلت على تبرع جديد 75 جنيه من 01099999999"}])
    ok("group + topic saved", call("/api/settings", {"values": {"CHAT_ID": "-100849811129", "TOPIC_ID": "37073", "BACKFILL": "1"}, "restart": True})[1].get("ok"))
    pays = wait(lambda: call("/api/payments")[1]["items"] or None)
    ok("payment recorded", pays and pays[0]["amount"] == 250.0, pays)
    ok("heartbeat says running", wait(lambda: (status()["hb"] or {}).get("mode") == "running"))
    counts = status()["counts"]
    ok("counts: 1 hidden code, 1 promo, 1 not understood", (counts["hidden"], counts["noise"], counts["unparsed"]) == (1, 1, 1), counts)
    msgs = sent_messages()
    ok("cards posted into the topic", msgs and all(m.get("message_thread_id") == "37073" for m in msgs), msgs[:1])
    ok("security code never posted", not any("482913" in m["text"] for m in msgs))
    ok("promo never posted", not any("خصم 20" in m["text"] for m in msgs))

    # ---- rules editor and re-reading a message
    c, r = call("/api/messages?kind=unparsed")
    ok("unparsed list shows the donation text", len(r["items"]) == 1 and "تبرع" in r["items"][0]["body"], r)
    mid = r["items"][0]["id"]
    rules = call("/api/rules")[1]["rules"]
    rules["credit"].append("حصلت على تبرع")
    r = call("/api/rules/test", {"rules": rules, "text": "حصلت على تبرع جديد 75 جنيه من 01099999999", "sender": "VF-Cash"})[1]
    ok("rule test works before saving", r.get("parsed") and r["parsed"]["kind"] == "ok" and "75.00" in r["card"], r)
    ok("rule test hides security codes", call("/api/rules/test", {"rules": rules, "text": "Your OTP is 1234", "sender": "VF-Cash"})[1].get("hidden_code") is True)
    ok("rules saved", call("/api/rules", {"rules": rules, "restart": True})[1].get("ok"))
    time.sleep(3)
    ok("re-read with new rule creates the payment", call(f"/api/messages/{mid}/reparse", {})[1].get("ok"))
    pays = call("/api/payments")[1]["items"]
    ok("two payments now", len(pays) == 2, [p["amount"] for p in pays])

    # ---- editing payments
    pid = [p for p in pays if p["amount"] == 75.0][0]["id"]
    ok("payment edited", call(f"/api/payments/{pid}", {"values": {"amount": "80", "party": "Edited", "status": "confirmed", "category": "Zakat", "note": "Verified"}})[1].get("ok"))
    r = call("/api/payments?q=Zakat")[1]
    ok("search finds category and edit", len(r["items"]) == 1 and r["items"][0]["amount"] == 80.0 and r["items"][0]["status"] == "confirmed" and r["items"][0]["note"] == "Verified", r)
    ok("void works", call(f"/api/payments/{pid}", {"values": {"status": "void"}})[1].get("ok"))
    ok("voided payment leaves the totals", status()["counts"]["stored"] == 1)
    ok("bad amount rejected", "error" in call(f"/api/payments/{pid}", {"values": {"amount": "x"}})[1])
    ok("resend queues a repost", call(f"/api/payments/{pays[0]['id']}/resend", {})[1].get("ok"))

    # ---- telegram tools
    out = call("/api/telegram/check", {})[1]["output"]
    ok("Check Telegram sees a forum group and posts", "topics ON" in out and "test message: sent" in out, out[-300:])
    ok("test card", "sent" in call("/api/telegram/demo", {})[1]["output"])
    ok("reconcile sets a starting balance", "Starting balance" in call("/api/reconcile", {"rail": "vf", "amount": "1000"})[1]["output"])

    # ---- UI in a fake browser (optional: needs node and `cd tests && npm install`)
    node_path = next((d for d in (os.path.join(ROOT, "tests", "node_modules"), os.environ.get("JSDOM_PATH", "")) if d and os.path.isdir(d)), None)
    if node_path and shutil.which("node"):
        res = subprocess.run(["node", os.path.join(ROOT, "tests", "ui_smoke.js"), BASE, "secret1"],
                             env=dict(os.environ, NODE_PATH=node_path), capture_output=True, text=True, timeout=120)
        print(res.stdout.rstrip())
        if res.returncode: print(res.stderr[-1800:])
        ok("UI smoke test", res.returncode == 0, res.stdout[-300:] + res.stderr[-300:])
    else:
        print("SKIP UI smoke test (run `cd tests && npm install` and have node installed)")

    # ---- logs, downloads, PWA, backup restore
    ok("log has content", len(call("/api/logs?src=bot&n=50")[1]["text"]) > 10)
    c, b = call("/download/export.csv", raw=True)
    ok("CSV export (Excel-friendly)", c == 200 and b.startswith(b"\xef\xbb\xbfid,received") and b"Zakat" in b)
    c, b = call("/download/backup.sqlite3", raw=True)
    ok("database backup", c == 200 and b[:6] == b"SQLite")
    ok("invalid backup rejected", "error" in call("/api/backup/restore", {"data": base64.b64encode(b"not sqlite").decode()})[1])
    ok("valid backup restored", call("/api/backup/restore", {"data": base64.b64encode(b).decode()})[1].get("ok"))
    ok("PWA manifest served", call("/manifest.webmanifest")[0] == 200)

    # ---- process control
    call("/api/bot/stop", {})
    st = status()
    ok("stop works and shows no error", not st["sup"]["running"] and not st["sup"]["want"] and not st["sup"]["last_error"], st["sup"])
    time.sleep(4)
    ok("stays stopped", not status()["sup"]["running"])
    call("/api/bot/start", {})
    ok("start works", wait(lambda: status()["sup"]["running"]))
    pid0 = status()["sup"]["pid"]
    os.kill(pid0, 9)
    ok("auto-restart after a crash", wait(lambda: (lambda s: s["sup"]["running"] and s["sup"]["pid"] != pid0)(status()), 25))

    # ---- failure cases in the bot itself (kicked from group, group upgraded)
    jw("mode.json", {"403": ["-100849811129"]})
    jw("sms.json", json.load(open(os.path.join(TD, "sms.json"))) + [
        {"_id": 9, "number": "VF-Cash", "received": "2026-12-14 15:00:00", "body": "تم استلام مبلغ 5.00 جنيه من 01001234567 رقم العملية 999999999"}])
    ok("kicked bot: problem reported, queue kept", wait(lambda: "send" in (status()["hb"] or {}).get("problems", [])), status()["hb"])
    os.remove(os.path.join(TD, "mode.json"))
    ok("posting resumes when the bot is back", wait(lambda: any("5.00" in m["text"] for m in sent_messages())))

    # ---- password, logout, brute force
    ok("wrong current password", "error" in call("/api/password", {"old": "wrong", "new": "newsecret"})[1])
    ok("password changed", call("/api/password", {"old": "secret1", "new": "newsecret"})[1].get("ok"))
    call("/api/logout", {})
    ok("logged out", call("/api/status")[0] == 401)
    for _ in range(5):
        call("/api/login", {"password": "bad"})
    ok("brute force is locked out", call("/api/login", {"password": "newsecret"})[0] == 429)


if __name__ == "__main__":
    try:
        setup()
        run()
    finally:
        teardown()
    print("\nFAILED: %d" % fails[0] if fails[0] else "\nALL PASSED")
    sys.exit(1 if fails[0] else 0)
