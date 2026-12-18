# Payment Inbox (PayInbox)

[![CI](https://github.com/asmpro7/payinbox/actions/workflows/ci.yml/badge.svg)](https://github.com/asmpro7/payinbox/actions/workflows/ci.yml)
[![Release](https://github.com/asmpro7/payinbox/actions/workflows/release.yml/badge.svg)](https://github.com/asmpro7/payinbox/actions/workflows/release.yml)

[العربية](README.ar.md) · Python 3.11–3.13 (Standard Library Only) · [License: MIT](LICENSE) · [Security](SECURITY.md) · [Contributing](CONTRIBUTING.md)

Vodafone Cash, InstaPay, and bank SMS become clean payment cards in your team's Telegram group. Everything runs on one Android phone in **Termux**, with a bilingual (English / Arabic RTL) mobile web dashboard to edit settings, rules, categories/notes, logs, and backups.

```mermaid
flowchart LR
  SMS["Android SMS Inbox"] -->|"termux-sms-list"| BOT["bot.py + sms_parser.py"]
  BOT -->|"WAL Ledger"| DB["SQLite"]
  BOT -->|"Clean Cards & Alerts"| TG["Telegram Forum Topic(s)"]
  TG -->|"Group Commands"| BOT
  MGR["manager.py (Supervisor & HTTP)"] -->|"Restarts on Crash"| BOT
  PHONE["Phone Browser / PWA"] -->|"http://127.0.0.1:8080"| MGR
```

A payment card looks like this:

```text
📥 Money received · Vodafone Cash
━━━━━━━━━━━━━━
💰 +250.00 EGP
👤 From: 01001234567
🏦 Balance: 1,250.00 EGP
🔖 Ref: 123456789
📊 Received today: 1,750.00 EGP (4)
🕒 14 Dec 2026 · 10:00
```

Cards, reports, dashboard, and command answers support both **English** and **Arabic**.

## Key Features

- **Zero external Python dependencies**: 100% Python standard library for fast, reliable Termux installs.
- **4-step Setup Wizard**: Guides you through bot token testing, automatic group/topic discovery (`Chats seen`), language, and one-tap Egyptian bank/wallet presets (Vodafone Cash, InstaPay, CIB, NBE, Banque Misr, QNB, ALEXBANK, ADIB, Telda).
- **Topic & direction routing**: Post to a single forum topic or optionally route incoming, outgoing, and alert/backup messages to separate topics.
- **Ledger & reconciliation**: Tracks `provisional`, `confirmed`, `old`, and `void` payments; compares wallet balance with `/reconcile`; supports **categories & notes** (`/note <id> <text>` or via dashboard) and Excel-friendly CSV export.
- **Resilient delivery**: Per-chat delivery queue retries only missing chats on failure, handles Telegram group-to-supergroup migrations, rate limits (`429`), and deleted topics.
- **Backup & Restore**: Download `.sqlite3` backups, restore safely from the dashboard, or schedule daily/weekly automatic backups to Telegram.
- **Security & privacy**: Built-in `CORE_OTP` filter blocks OTPs/verification codes from ever being stored or posted. Dashboard listens only on `127.0.0.1` by default with PBKDF2-SHA256 auth, CSRF tokens, and brute-force lockouts.

## What You Need

- An Android phone with the SIM that receives Vodafone Cash and bank SMS.
- Telegram, and a group with topics (regular groups also work).
- About 10–15 minutes.

## Step 1. Create the Bot (in Telegram)

1. Open **@BotFather**, send `/newbot`, pick a name and a username ending in `bot`. Copy the **token** and keep it secret.
2. Add the bot to your team group. It does not need to be an admin.
3. In @BotFather send `/setjoingroups`, choose your bot, then **Disable**, so nobody can add it to other groups.

## Step 2. Install the Apps (on the Phone)

Install these three from **F-Droid** (`f-droid.org`) or the Termux GitHub releases page, all from the same source:

- **Termux**
- **Termux:API**
- **Termux:Boot** (open it once)

Do not use the Google Play Store version of Termux; it is outdated.

## Step 3. Run the Installer

Download `payment-inbox-install.sh` (and optionally `SHA256SUMS.txt`) from the [latest GitHub Release](https://github.com/asmpro7/payinbox/releases/latest), then run in Termux:

```bash
termux-setup-storage
curl -fsSL https://github.com/asmpro7/payinbox/releases/latest/download/payment-inbox-install.sh -o payment-inbox-install.sh
bash payment-inbox-install.sh
```

Allow the **SMS permission** when Android asks (for Termux:API), or enable it manually in **Settings → Apps → Termux:API → Permissions → SMS → Allow**.

## Step 4. Complete the Setup Wizard

1. Open **http://127.0.0.1:8080** in your phone's browser (you can also use Chrome's **Add to Home screen** to install it as a PWA).
2. Create a dashboard password (at least 6 characters). Use **ع / EN** to switch languages anytime.
3. Follow the **4-step Setup Wizard**:
   - **Step 1**: Paste your bot token and tap **Test token**.
   - **Step 2**: Send `/start@YourBotName` inside the Telegram topic you want, then tap the detected topic.
   - **Step 3**: Choose card language and tap the bank/wallet presets you use (or run `termux-sms-list -l 100 | grep '"number"' | sort | uniq -c` in Termux to inspect exact sender names).
   - **Step 4**: Tap **Save settings & start bot**, **Check Telegram**, and **Send a test card**.

## Step 5. Keep Termux Alive

Android aggressively kills background apps. Configure all of these:

1. **Settings → Apps → Termux → Battery → Unrestricted** (repeat for **Termux:API** and **Termux:Boot**).
2. On Xiaomi, Huawei, Oppo, Vivo, and Samsung, enable **Autostart / Never sleep** and lock Termux in the recent apps switcher.
3. On Android 12+: enable **Developer options → Disable child process restrictions**.

**Dead-phone alert (strongly recommended):** Create a free 10-minute check at `healthchecks.io`, connect its Telegram integration to your group, and paste the ping URL in **Settings → Dead-phone alert URL**.

## Dashboard Overview

| Tab | What you do there |
| --- | --- |
| **Home** | View bot health, version, start/stop/restart controls, today's totals, latest payments, and quick Telegram checks. |
| **Payments** | Search/filter payments, edit fields including **category** and **note**, void/restore, repost cards, run **Check a real balance**, and export CSV. |
| **Messages** | Inspect every matching SMS (`Not understood`, `Ignored`, `Duplicates`, `Hidden codes`) and re-read messages after updating rules. |
| **Rules** | Edit plain word/phrase lists and **Test a message** live before saving. |
| **Logs** | Live bot, startup, and dashboard logs with auto-refresh. |
| **Settings** | Token, group/topic & optional direction routing, card field toggles, bank presets, auto-backup, password, LAN mode, backup download & **restore**, and re-launching the Setup Wizard. |

## Group Commands

| Command | What it does |
| --- | --- |
| `/today`, `/summary 30` | Totals for today or the last N days |
| `/last 10` | Latest payments (with `#id` and category) |
| `/balance` | Latest balances seen in SMS + confirmed baselines |
| `/reconcile vf 1250.50` | Compare real wallet balance (`vf`, `instapay`, `other`) |
| `/note 12 Donor Ahmed` | Save a note on payment `#12` |
| `/unparsed` | Messages the bot could not understand |
| `/status` | Bot health, counters, and version |
| `/export`, `/backup` | Send CSV or SQLite backup file to the chat |
| `/help` | List commands |

## Updating, Backup & Troubleshooting

- **Update:** Re-run `bash payment-inbox-install.sh`. Your `.env`, `rules.json`, `dashboard.json`, and SQLite database are preserved.
- **Backup & Restore:** Download from **Settings → Data → Download backup** (or `/backup` in Telegram), and restore anytime from **Settings → Data → Restore backup**.
- **Forgot password:** In Termux run `rm ~/payment-inbox/dashboard.json`, then reopen the dashboard to set a new password.
- **Not seeing cards:** Check **Home** status, press **Check Telegram**, and confirm your bank's exact SMS sender name is listed under **SMS senders to watch**.
