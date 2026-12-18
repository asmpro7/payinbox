#!/data/data/com.termux/files/usr/bin/bash
# Payment Inbox installer for Termux.
# Run it once:   bash payment-inbox-install.sh
# Run it again any time to update. Your settings, rules and data are kept.
set -e
APP="${PI_HOME:-$HOME/payment-inbox}"
NO_PKG=0; NO_START=0
for a in "$@"; do
  case "$a" in --no-pkg) NO_PKG=1;; --no-start) NO_START=1;; esac
done
say() { printf '\n==> %s\n' "$*"; }

say "1/5 Installing packages"
if [ "$NO_PKG" = 0 ] && command -v pkg >/dev/null 2>&1; then
  pkg update -y
  pkg install -y python termux-api termux-tools
fi
PY="$(command -v python3 || command -v python || true)"
[ -n "$PY" ] || { echo "Python is missing. In Termux run: pkg install python"; exit 1; }

say "2/5 Stopping any running version"
kill_in_app() {   # kill processes started from the app folder whose command line contains $1
  for d in /proc/[0-9]*; do
    p="${d#/proc/}"; [ "$p" = "$$" ] && continue
    c="$(tr '\0' ' ' < "$d/cmdline" 2>/dev/null || true)"
    case "$c" in *"$1"*) [ "$(readlink "$d/cwd" 2>/dev/null || true)" = "$APP" ] && kill "$p" 2>/dev/null || true;; esac
  done
}
kill_in_app "payment-inbox.sh"; kill_in_app "manager.py"; sleep 1; kill_in_app "bot.py"; sleep 1

say "3/5 Writing program files to $APP"
mkdir -p "$APP"
cat > "$APP/i18n.py" <<'__PI_I18N_PY__'
@@I18N@@
__PI_I18N_PY__
cat > "$APP/sms_parser.py" <<'__PI_PARSER_PY__'
@@PARSER@@
__PI_PARSER_PY__
cat > "$APP/db.py" <<'__PI_DB_PY__'
@@DB@@
__PI_DB_PY__
cat > "$APP/telegram_api.py" <<'__PI_TELEGRAM_API_PY__'
@@TELEGRAM_API@@
__PI_TELEGRAM_API_PY__
cat > "$APP/bot.py" <<'__PI_BOT_PY__'
@@BOT@@
__PI_BOT_PY__
cat > "$APP/manager.py" <<'__PI_MANAGER_PY__'
@@MANAGER@@
__PI_MANAGER_PY__
cat > "$APP/ui.html" <<'__PI_UI_HTML__'
@@UI@@
__PI_UI_HTML__
cd "$APP"
[ -f rules.json ] || "$PY" bot.py --rules-default > rules.json
[ -f .env ] || { : > .env; }
chmod 600 .env

say "4/5 Setting up start at boot"
mkdir -p "$HOME/.termux/boot"
cat > "$HOME/.termux/boot/payment-inbox.sh" <<EOF
#!/data/data/com.termux/files/usr/bin/sh
termux-wake-lock
cd "$APP"
while true; do "$PY" manager.py > /dev/null 2>&1; sleep 5; done
EOF
chmod +x "$HOME/.termux/boot/payment-inbox.sh"

if [ "$NO_START" = 1 ]; then
  say "Installed. Not started (--no-start)."; exit 0
fi
say "5/5 Starting"
command -v termux-wake-lock >/dev/null 2>&1 && termux-wake-lock || true
nohup sh "$HOME/.termux/boot/payment-inbox.sh" > /dev/null 2>&1 &
sleep 3
PORT="$("$PY" -c "import json;print(json.load(open('dashboard.json'))['port'])" 2>/dev/null || echo 8080)"
URL="http://127.0.0.1:$PORT"
cat <<MSG

Payment Inbox is running.

  Dashboard:  $URL
  (open it in the phone's browser; the first time you create a password)

Next:
  1. In the dashboard open Settings and paste your bot token.
  2. Add the bot to your group, send /start@YourBotName inside the topic,
     then pick the group under "Chats seen" and press Save.
  3. Settings, Apps, Termux, Battery: choose Unrestricted (also Termux:API and Termux:Boot).
  4. Open the Termux:Boot app once so Android allows start at boot.

To update later: run this installer again.
MSG
command -v termux-open-url >/dev/null 2>&1 && termux-open-url "$URL" || true
