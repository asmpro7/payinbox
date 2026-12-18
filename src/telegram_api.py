"""Telegram Bot API client with flood control, migration handling, and topic fallback."""
from datetime import datetime
import hashlib
import html
import json
import os
import re
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

from db import meta_get, meta_set


class TgError(Exception):
    def __init__(self, code, desc, params):
        super().__init__(f"{code} {desc}")
        self.code, self.desc, self.params = code, str(desc), params


def strip_tags(t):
    return html.unescape(re.sub(r"<[^>]+>", "", t))


class TelegramClient:
    def __init__(self, api_base, token, default_topic="", log_fn=print, db_factory=None):
        self.api_base = api_base
        self.token = token
        self.default_topic = default_topic
        self.log = log_fn
        self.db_factory = db_factory
        self.migrated = {}
        self.send_lock = threading.RLock()
        self.last_send = 0.0
        self.bot_user = ""

    def call(self, method, params=None, timeout=30):
        data = urllib.parse.urlencode(params or {}).encode()
        req = urllib.request.Request(f"{self.api_base}/bot{self.token}/{method}", data=data)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            try:
                d = json.load(e)
            except Exception:
                d = {}
            raise TgError(e.code, d.get("description", e.reason), d.get("parameters") or {})

    def save_migration(self):
        if not self.db_factory:
            return
        d = self.db_factory()
        try:
            meta_set(d, "chat_map", json.dumps(self.migrated))
        finally:
            d.close()

    def send_one(self, chat, text, thread=None):
        """Send with throttling, flood-wait, group-migration and HTML fallback.
        thread: None = default_topic, "" = General, otherwise a topic id.
        Returns None on success, otherwise a short error string."""
        chat = str(self.migrated.get(str(chat), chat))
        thread = self.default_topic if thread is None else str(thread)
        plain = False
        with self.send_lock:
            gap = 1.5 - (time.time() - self.last_send)
            if gap > 0:
                time.sleep(gap)
            for _ in range(4):
                try:
                    params = {"chat_id": chat, "text": strip_tags(text) if plain else text,
                              "disable_web_page_preview": "true"}
                    if not plain:
                        params["parse_mode"] = "HTML"
                    if thread:
                        params["message_thread_id"] = thread
                    self.call("sendMessage", params, timeout=20)
                    self.last_send = time.time()
                    return None
                except TgError as e:
                    new = e.params.get("migrate_to_chat_id")
                    if new:
                        self.migrated[chat] = str(new)
                        self.save_migration()
                        self.log("group migrated", chat, "->", new)
                        chat = str(new)
                        continue
                    if e.code == 429:
                        time.sleep(min(int(e.params.get("retry_after", 5)), 60) + 1)
                        continue
                    if e.code == 400 and "parse" in e.desc.lower() and not plain:
                        plain = True
                        continue
                    if e.code == 400 and "thread not found" in e.desc.lower() and thread:
                        self.log("topic", thread, "not found: posting in General instead")
                        thread = ""
                        continue
                    return f"{e.code} {e.desc}"
                except Exception as e:
                    return f"network {type(e).__name__}"
        return "gave up after retries"

    def send_file(self, chat, path, name, thread=None):
        chat = str(self.migrated.get(str(chat), chat))
        thread = self.default_topic if thread is None else str(thread)
        with open(path, "rb") as f:
            file_bytes = f.read()
        for _ in range(4):
            b = "----pi" + hashlib.md5(os.urandom(8)).hexdigest()
            extra = (f"--{b}\r\nContent-Disposition: form-data; name=\"message_thread_id\"\r\n\r\n{thread}\r\n"
                     if thread else "")
            head = (f"--{b}\r\nContent-Disposition: form-data; name=\"chat_id\"\r\n\r\n{chat}\r\n" + extra +
                    f"--{b}\r\nContent-Disposition: form-data; name=\"document\"; filename=\"{name}\"\r\n"
                    f"Content-Type: application/octet-stream\r\n\r\n").encode()
            body = head + file_bytes + f"\r\n--{b}--\r\n".encode()
            req = urllib.request.Request(f"{self.api_base}/bot{self.token}/sendDocument", data=body,
                                         headers={"Content-Type": f"multipart/form-data; boundary={b}"})
            try:
                with urllib.request.urlopen(req, timeout=60) as r:
                    r.read()
                    return
            except urllib.error.HTTPError as e:
                try:
                    d = json.load(e)
                except Exception:
                    d = {}
                desc = str(d.get("description", e.reason))
                params = d.get("parameters") or {}
                new = params.get("migrate_to_chat_id")
                if new:
                    self.migrated[chat] = str(new)
                    self.save_migration()
                    self.log("group migrated", chat, "->", new)
                    chat = str(new)
                    continue
                if e.code == 429:
                    time.sleep(min(int(params.get("retry_after", 5)), 60) + 1)
                    continue
                if e.code == 400 and "thread not found" in desc.lower() and thread:
                    self.log("topic", thread, "not found: uploading to General instead")
                    thread = ""
                    continue
                raise TgError(e.code, desc, params)

    def setup_menu(self, lang):
        """Registers the command menu and learns the bot username (for /cmd@bot)."""
        try:
            self.bot_user = self.call("getMe").get("result", {}).get("username", "")
            desc = {
                "en": ["Totals for today", "Totals for the last N days", "Latest payments",
                       "Balances seen in SMS", "Check a real balance", "Add note to a payment",
                       "Messages not understood", "Bot health", "CSV of all payments",
                       "Database backup", "Show commands"],
                "ar": ["إجمالي اليوم", "إجمالي آخر عدة أيام", "آخر العمليات", "الأرصدة الظاهرة في الرسائل",
                       "مطابقة الرصيد الفعلي", "إضافة ملاحظة لعملية", "رسائل لم يفهمها البوت",
                       "حالة البوت", "ملف CSV بكل العمليات", "نسخة احتياطية", "عرض الأوامر"],
            }[lang]
            names = ["today", "summary", "last", "balance", "reconcile", "note",
                     "unparsed", "status", "export", "backup", "help"]
            self.call("setMyCommands", {"commands": json.dumps(
                [{"command": c, "description": d} for c, d in zip(names, desc)], ensure_ascii=False)})
        except Exception as ex:
            self.log("menu setup failed:", ex)

    def user_ok(self, cid, user, control):
        if control != "admins":
            return True
        try:
            r = self.call("getChatMember", {"chat_id": cid, "user_id": (user or {}).get("id", 0)})
            return r["result"]["status"] in ("creator", "administrator")
        except Exception:
            return False


def record_seen(db, u):
    """Remember every chat (and topic) the bot hears from, so the dashboard can offer them."""
    for k in ("message", "edited_message", "channel_post", "my_chat_member"):
        msg = u.get(k) or {}
        c = msg.get("chat")
        if not c:
            continue
        seen = json.loads(meta_get(db, "seen_chats", "{}"))
        e = seen.setdefault(str(c["id"]), {"type": c.get("type"), "topics": {}})
        e["title"] = c.get("title") or c.get("username") or c.get("first_name") or ""
        if msg.get("is_topic_message") and msg.get("message_thread_id"):
            tid = str(msg["message_thread_id"])
            name = (((msg.get("reply_to_message") or {}).get("forum_topic_created")) or
                    (msg.get("forum_topic_created")) or {}).get("name")
            e["topics"][tid] = name or e["topics"].get(tid, "")
        e["seen"] = datetime.now().strftime("%F %T")
        meta_set(db, "seen_chats", json.dumps(seen, ensure_ascii=False))
