#!/usr/bin/env python3
"""A tiny fake Telegram Bot API for tests (stdlib only).

Env: TEST_DIR (folder with updates.json, mode.json; sent.log is written there), PORT.
  sendMessage   -> appended to sent.log as JSON, honours mode.json:
                   {"403": ["chat id", ...], "migrate": {"old id": "new id"}}; thread 999 = "thread not found"
  sendDocument  -> docs.log
  getUpdates    -> contents of updates.json (filtered by offset)
  getMe / getChat / getChatMember / setMyCommands -> canned answers (chat -100849811129 is a forum)
"""
import json
import os
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TD = os.environ["TEST_DIR"]
PORT = int(os.environ.get("PORT", "18098"))


def path(n):
    return os.path.join(TD, n)


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def reply(self, code, obj):
        b = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        try:
            self.wfile.write(b)
        except (BrokenPipeError, ConnectionResetError):
            pass                                        # the bot was killed mid long-poll

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        method = self.path.split("/")[-1]
        mode = json.load(open(path("mode.json"))) if os.path.exists(path("mode.json")) else {}
        q = {k: v[0] for k, v in urllib.parse.parse_qs(raw.decode("utf-8", "replace")).items()} \
            if method != "sendDocument" else {}
        if method == "sendMessage":
            chat = q["chat_id"]
            if q.get("message_thread_id") == "999":
                return self.reply(400, {"ok": False, "description": "Bad Request: message thread not found"})
            if chat in mode.get("403", []):
                return self.reply(403, {"ok": False, "description": "Forbidden: bot was kicked from the group chat"})
            if chat in mode.get("migrate", {}):
                return self.reply(400, {"ok": False, "description": "Bad Request: group chat was upgraded to a supergroup chat",
                                        "parameters": {"migrate_to_chat_id": int(mode["migrate"][chat])}})
            open(path("sent.log"), "a", encoding="utf-8").write(json.dumps(q, ensure_ascii=False) + "\n")
            return self.reply(200, {"ok": True, "result": {}})
        if method == "sendDocument":
            open(path("docs.log"), "a").write(f"doc {len(raw)} bytes\n")
            return self.reply(200, {"ok": True})
        if method == "getUpdates":
            off = int(q.get("offset", "0"))
            ups = [u for u in json.load(open(path("updates.json"))) if u["update_id"] >= off]
            if not ups and q.get("timeout", "0") != "0":
                time.sleep(1)
            return self.reply(200, {"ok": True, "result": ups})
        if method == "getMe":
            return self.reply(200, {"ok": True, "result": {"username": "CharityBot", "id": 42}})
        if method == "getChat":
            if q["chat_id"] != "-100849811129":
                return self.reply(400, {"ok": False, "description": "Bad Request: chat not found"})
            return self.reply(200, {"ok": True, "result": {"title": "Charity Team", "type": "supergroup", "is_forum": True}})
        if method == "getChatMember":
            return self.reply(200, {"ok": True, "result": {"status": "administrator" if q["user_id"] == "1" else "member"}})
        if method == "setMyCommands":
            return self.reply(200, {"ok": True, "result": True})
        self.reply(200, {"ok": True, "result": {}})


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
