#!/usr/bin/env python3
"""Builds dist/payment-inbox-install.sh: one file that embeds src/bot.py, src/manager.py, src/ui.html.

Run from anywhere:  python3 install/build_installer.py
The installer is what the end user downloads to the phone and runs with bash.
"""
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PARTS = {  # placeholder in the template -> (source file, heredoc terminator)
    "@@I18N@@": ("src/i18n.py", "__PI_I18N_PY__"),
    "@@PARSER@@": ("src/sms_parser.py", "__PI_PARSER_PY__"),
    "@@DB@@": ("src/db.py", "__PI_DB_PY__"),
    "@@TELEGRAM_API@@": ("src/telegram_api.py", "__PI_TELEGRAM_API_PY__"),
    "@@BOT@@": ("src/bot.py", "__PI_BOT_PY__"),
    "@@MANAGER@@": ("src/manager.py", "__PI_MANAGER_PY__"),
    "@@UI@@": ("src/ui.html", "__PI_UI_HTML__"),
}


def main():
    tpl = open(os.path.join(ROOT, "install", "installer.sh.tpl"), encoding="utf-8").read()
    for placeholder, (path, terminator) in PARTS.items():
        body = open(os.path.join(ROOT, path), encoding="utf-8").read().rstrip("\n")
        if terminator in body.split("\n"):
            sys.exit(f"{path} contains a line equal to the heredoc terminator {terminator}")
        tpl = tpl.replace(placeholder, body)
    out = os.path.join(ROOT, "dist", "payment-inbox-install.sh")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w", encoding="utf-8", newline="\n") as f:
        f.write(tpl)
    os.chmod(out, 0o755)
    subprocess.run(["bash", "-n", out], check=True)           # syntax check
    print(f"built {out} ({os.path.getsize(out)} bytes)")


if __name__ == "__main__":
    main()
