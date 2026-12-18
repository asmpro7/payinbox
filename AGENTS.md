# Payment Inbox: handoff for the next developer or AI agent

Read this file first. It is the complete context of the project: what it is for, how it is built, what is verified, what is not, and where to go next. The user-facing guide is `README.md`.

## 1. What this is

A small system that runs **on an Android phone inside Termux**. It reads the phone's SMS inbox, recognises **Vodafone Cash** and **InstaPay** payment messages, stores them in a SQLite ledger, and posts one clean card per payment into a **Telegram group topic**. A **web dashboard** on the phone (opened in the phone's browser) edits every setting, shows logs and payments, and controls the bot. The Telegram group itself can also control the bot with commands (`/today`, `/balance`, `/reconcile`, ...).

Who uses it: a **charity team**. One person owns the phone and installs it. The team lives in one Telegram group (a forum group with topics) and sees every payment there.

Requirements stated by the user, in their words or close to them:

- The server runs **on the phone, in Termux**.
- Messages are sent to Telegram **automatically, without comments** (clean cards, no chatter).
- **The group controls everything. Nothing private. Do not mask anything** (full phone numbers, names, balances are shown).
- The group is a **topic group**. Cards must go into one topic (the user gave topic id `37073`).
- The messages should be **good in style** (Arabic or English).
- It must be an **installable script with a dashboard** where the user can **edit anything**: keys, settings, rules, see logs.
- Solve problems that may happen in the future (kicked bot, group upgrade, Telegram down, crashes, duplicate SMS, missing SMS, failed transfers).

One deliberate exception to "nothing private": **security codes (OTP, verification codes) are never stored or posted.** A group is not a safe place for them. Keep this.

## 2. Hard constraints (do not break these)

1. **Python standard library only.** No pip packages, no compiled extensions. Termux builds of pip packages (pydantic-core, cryptography) are painful and the installer must stay one command.
2. Must run on Termux's Python (3.11 to 3.13). Do **not** put backslashes inside f-string expressions (invalid before 3.12).
3. Everything the phone user touches must work on a small touch screen, in Arabic (RTL) and English.
4. The bot token is a secret: never returned by any API, never logged, `.env` is `chmod 600`.
5. Dashboard listens on `127.0.0.1` by default. LAN mode is opt-in and warned about.
6. Security codes are hidden (see above). The minimum OTP vocabulary (`CORE_OTP` in `bot.py`) cannot be turned off from the dashboard.
7. All SQL uses bound parameters. All HTML built from message text goes through `html.escape` (Telegram HTML) or `esc()` (dashboard).

## 3. Architecture

```
                 +-------------------- phone (Termux) --------------------+
                 |                                                        |
 Termux:Boot --> | manager.py  (supervisor + web dashboard, port 8080)    |
                 |   |  starts / stops / restarts, auto-restart on crash  |
                 |   v                                                    |
                 | bot.py  (engine)                                       |
                 |   main loop:  termux-sms-list -> parse -> SQLite       |
                 |                       -> queue -> Telegram sendMessage |
                 |   thread:     Telegram getUpdates (group commands)     |
                 |                                                        |
                 | Shared state:  payment_inbox.sqlite3 (WAL), .env,      |
                 |                rules.json, dashboard.json, bot.pid     |
                 +--------------------------------------------------------+
        phone browser  <-- http://127.0.0.1:8080 -->  manager.py + ui.html
        Telegram group <-- HTTPS (Bot API) -->        bot.py
```

Why two processes: if the bot crashes, the dashboard still works and shows why. The manager is the only thing Termux:Boot starts. The bot can also run alone (`python bot.py`) for development.

### File map

| Path | Role |
| --- | --- |
| `src/bot.py` | The engine. SMS reading, parser, ledger, Telegram sending and commands, CLI helpers. ~1100 lines. |
| `src/manager.py` | Supervisor and dashboard HTTP server and JSON API. |
| `src/ui.html` | The whole dashboard: one file, vanilla JS, no libraries, English and Arabic. |
| `install/installer.sh.tpl` | Installer template with placeholders for the three source files. |
| `install/build_installer.py` | Embeds the sources into `dist/payment-inbox-install.sh`. |
| `dist/payment-inbox-install.sh` | The one file the end user downloads and runs. Built output, regenerate after every source change. |
| `tests/run_tests.py` | End-to-end suite (real manager and bot, fake Telegram, fake `termux-sms-list`). |
| `tests/test_parser.py` | Parser unit tests. |
| `tests/ui_smoke.js` | Dashboard UI in jsdom (optional, needs `npm install` in `tests/`). |
| `tests/mock_telegram.py`, `tests/fake_bin/*` | Test doubles. |

Runtime files created next to the program on the phone (`~/payment-inbox`): `.env`, `rules.json`, `dashboard.json`, `manager_state.json`, `payment_inbox.sqlite3`, `bot.pid`, `manager.pid`, `*.lock`, `bot.log`, `bot.err`, `manager.log`.

## 4. Data model (SQLite, WAL mode)

Schema text lives in `bot.py` (`SCHEMA`); `manager.py` reads it from there so there is one source of truth.

- `sms_raw(id, h unique, sender, body, received, rail, sent, tg_text)`: every matching SMS once. `h` = sha256 of `_id|sender|received|body` (dedupe). `rail` is one of `vf`, `instapay`, `other`, or a **marker**: `skip` (security code, body replaced by a placeholder), `noise` (promo), `dup` (same reference seen). `sent` 0 means "still to post" (the retry queue); `tg_text` is the ready HTML card.
- `events(id, raw_id unique, rail, direction in|out, amount, balance, party, ref, received, status, fee)`: one row per understood payment. `status`: `provisional` (new), `confirmed` (matched by `/reconcile`), `old` (existed before first run or before a baseline), `void` (cancelled by a person; excluded from every total).
- `state(rail, baseline)`: last confirmed wallet balance per rail for `/reconcile`.
- `meta(k, v)`: `init` (first run done), `offset` (Telegram update offset), `chat_map` (group id migrations), `last_report`, `seen_chats` (JSON of chats and topics the bot has heard from), `hb` (heartbeat JSON written every loop).

## 5. Life of one SMS

1. `read_sms()` runs `termux-sms-list -l 200` (first loop) then `-l 60`, inbox only, every `POLL_SECONDS` (15).
2. `relevant()`: sender contains one of `SENDERS`, or body contains one of `KEYWORDS`.
3. `process()`:
   - already stored (hash)? stop.
   - security code? store as `skip`, stop.
   - `parse()` returns `None` (promo or chatter)? store as `noise`, stop.
   - kind `ok` with a reference already in `events` for that rail? store as `dup`, stop.
   - otherwise store, and for kind `ok` insert an event. Build the card (with today's running total and an optional missing-SMS warning) into `tg_text`, `sent=0`.
   - The very first run marks everything already in the inbox as `sent=1` and event `old` (so the group is not flooded) unless `BACKFILL=1`.
4. `flush()` posts every `sent=0` row to every chat in `CHAT_ID` (into `TOPIC_ID`), oldest first, 1.5 s apart. On failure it stops and retries next loop.
5. `heartbeat()` writes a status JSON to `meta.hb` each loop.

`parse()` kinds: `ok` (direction and amount found), `failed` (failure words; never counted), `unclear` (amount or direction but not both; posted as "Message not recognised" so nothing disappears), `None` (ignore).

Balance sanity: if an SMS carries a balance, it is compared with the previous event's balance plus or minus the amount (minus fee for outgoing). A mismatch adds a warning line to the card (a message was probably missed).

## 6. Configuration

### `.env` (written by the dashboard; `.env` wins over the process environment)

| Key | Default | Meaning |
| --- | --- | --- |
| `BOT_TOKEN` | none | Telegram bot token |
| `CHAT_ID` | none | Group id(s), comma separated, e.g. `-1001234567890`. Empty = **setup mode** (bot only listens, so the dashboard can show "Chats seen") |
| `TOPIC_ID` | empty | Forum topic id (`message_thread_id`). Empty = General |
| `CONTROL` | `members` | `members` or `admins`: who may use group commands |
| `LANGUAGE` | `en` | `en` or `ar`: cards, reports, command answers |
| `SENDERS` | `VF-Cash,Vodafone,InstaPay` | SMS sender names (substring, case-insensitive). The user's bank sender must be added |
| `KEYWORDS` | InstaPay and Vodafone Cash words | Body words that also match |
| `SHOW_RAW` | `0` | Append the original SMS to each card |
| `TODAY_TOTAL` | `1` | "Received today" line |
| `NOTIFY_START` | `1` | "online" message at start |
| `DAILY_REPORT` | empty | `HH:MM` daily summary in the group |
| `POLL_SECONDS` | `15` | Inbox poll interval (min 5) |
| `BACKFILL` | `0` | Import old messages on the first run |
| `HEALTHCHECK_URL` | empty | healthchecks.io ping, every 5 min, for dead-phone alerts |
| `TG_API`, `DB_PATH` | Telegram API, `payment_inbox.sqlite3` | Test overrides |

### `rules.json` (parser vocabulary, edited in the dashboard)

Lists of plain words (never raw regex, on purpose: a typo cannot break the parser): `credit`, `debit`, `fail`, `ignore`, `otp` (extra to the built-in minimum), `amount_words`, `currency_words`, `balance_words`, `fee_words`, `ref_words`, `party_words`. Defaults are in `DEFAULT_RULES` in `bot.py`. Matching folds Arabic letter variants and Arabic-Indic digits (`fold_ar`). The env var `PI_RULES_JSON` overrides the file (the dashboard uses it to test unsaved rules).

### `dashboard.json`

`{"salt", "hash" (pbkdf2-sha256, 150k), "port": 8080, "lan": false}`. Sessions are in memory (12 h sliding), cookie `pi_session` (HttpOnly, SameSite=Strict), POSTs need header `X-CSRF`. Login is rate limited (5 failures = 60 s). The `Host` header must be localhost unless LAN mode is on (DNS-rebinding guard).

## 7. Bot CLI (`python bot.py ...`)

`--parse "text"`, `--preview "text" [sender]`, `--rules-default`, `--reparse ID`, `--reconcile rail amount`, `--check` (diagnoses token, group id, membership, topic, posts a test), `--demo` (posts a sample card), `--report`, `--find-chats`. No argument = run the engine. The dashboard calls these as subprocesses; keep their output stable (`--preview` and `--reparse` print one JSON line last).

## 8. Dashboard API (all JSON; all need a session except `state`, `login`, `setup`)

GET `/api/state`, `/api/status`, `/api/payments?rail&status&q&offset`, `/api/messages?kind&q&offset`, `/api/logs?src=bot|err|manager&n`, `/api/settings`, `/api/rules`, `/api/chats`, `/download/export.csv`, `/download/backup.sqlite3`.
POST `/api/setup`, `/api/login`, `/api/logout`, `/api/bot/{start|stop|restart}`, `/api/settings`, `/api/rules`, `/api/rules/test`, `/api/payments/{id}`, `/api/payments/{id}/resend`, `/api/messages/{id}/reparse`, `/api/reconcile`, `/api/telegram/{check|demo|report|token}`, `/api/logs/clear`, `/api/password`, `/api/network`.

Errors: validation problems return 200 with `{"errors": {field: message}}` or `{"error": "..."}`; 401 not logged in; 403 bad CSRF token or host; 429 login lockout.

## 9. Telegram decisions and why

- **Long polling (`getUpdates`)**, no webhook: the phone has no public address.
- **Topics**: `message_thread_id` on every send. If Telegram says the thread was not found (topic deleted) the send is retried in General, so a payment is never lost. Command answers go back to the topic the command came from (`is_topic_message`).
- **Group upgrade**: when Telegram answers `migrate_to_chat_id`, the bot stores `old -> new` in `meta.chat_map` and carries on.
- **Flood control**: 1.5 s between sends, `retry_after` honoured on 429, HTML parse failures retried as plain text.
- **Commands in a group**: processed only from chats in `CHAT_ID`; `/cmd@OtherBot` and unknown commands without `@` are ignored silently (other bots in the group); `CONTROL=admins` checks `getChatMember`. The bot registers its command menu with `setMyCommands` so taps insert `/cmd@botname`, which works even with privacy mode on.
- **Setup mode**: with a token but no `CHAT_ID`, the bot only listens and records every chat/topic in `meta.seen_chats`. The dashboard shows them under Settings, "Chats seen", with one-tap "Use this topic".
- **Alerts** (once per problem, and again on recovery): cannot post (kicked, forbidden), Telegram unreachable for 30 min, SMS reading failing 3 times in a row. They are posted in the group. If the bot cannot post at all, nobody can be told: that is what `HEALTHCHECK_URL` is for.

## 10. Testing

```
python3 tests/test_parser.py                  # parser unit tests
python3 tests/run_tests.py                    # end-to-end suite (about 70 checks, ~30 seconds)
cd tests && npm install                       # once, to enable the UI smoke test
python3 tests/run_tests.py                    # now also runs tests/ui_smoke.js in jsdom
JSDOM_PATH=/path/to/node_modules python3 tests/run_tests.py   # if jsdom lives elsewhere
python3 install/build_installer.py            # rebuild dist/payment-inbox-install.sh
```

`run_tests.py` starts the **real** manager and bot in a temp folder with `tests/fake_bin` first on `PATH` (a fake `termux-sms-list` that prints `$TEST_DIR/sms.json`) and a fake Telegram (`mock_telegram.py`, which records every `sendMessage` in `sent.log`, can simulate 403 kicked, group migration, missing topic). It then drives the dashboard exactly as the UI does. Add a check there for every new endpoint or behaviour.

The UI smoke test caught two real race bugs (late responses after switching tabs); keep the `view !== "..."` guards after every `await` in `ui.html`.

## 11. Build and release

Edit only `src/*`, run the tests, then `python3 install/build_installer.py`. The user installs or updates with `bash payment-inbox-install.sh` in Termux. The installer is idempotent: it stops old processes, replaces `bot.py`, `manager.py`, `ui.html`, keeps `.env`, `rules.json`, `dashboard.json` and the database, creates the Termux:Boot script `~/.termux/boot/payment-inbox.sh` (a restart loop around `manager.py`) and starts everything.

## 12. Verified vs NOT verified (important)

Verified here (Linux sandbox, fake Termux and fake Telegram): parser behaviour on the sample messages below, ledger logic, dedupe, retry queue, topics, kicked/migrated handling, reconcile arithmetic, every dashboard endpoint, auth/CSRF/lockout, supervisor start/stop/crash recovery, installer file writing and start, UI flows in jsdom (login, six tabs, Arabic RTL, rules test, chats seen).

**Not verified on a real device. Do these first when a phone is available:**

1. **Real SMS wording.** The patterns were written from assumptions, not from real Vodafone Cash / InstaPay / bank messages. Sample real messages (with phone numbers changed) must be added to `tests/test_parser.py` and the word lists adjusted. InstaPay notices usually come from the **bank's** sender name, not "InstaPay".
2. `termux-sms-list` JSON: assumed fields `_id`, `number` (sender), `received` (`YYYY-MM-DD HH:MM:SS` local time), `body`, `type`. Confirm with `termux-sms-list -l 3` on the phone.
3. Android keeping Termux alive (battery optimisation, vendor killers, Android 12+ phantom process limits). The boot loop and wake lock help but are not proven.
4. Real Telegram behaviour: topic posting, `/cmd@bot` in a forum group, privacy mode, `getChatMember` for admins.
5. The dashboard in the real phone browser (touch, RTL, dark mode). jsdom does not render layout.
6. First-run behaviour on a phone that already has hundreds of SMS (`-l 200` limit).

## 13. Known limitations and gotchas

- The first-run import is limited to the latest 200 inbox messages; later polls look at the latest 60. A burst of more than 60 matching SMS within one poll interval would be missed (very unlikely).
- Direction detection is keyword based. "Money received" and "money sent" lists can overlap in unusual wording; credit is checked first.
- Gap warnings assume the SMS balance only changes through SMS-notified payments. Card payments or fees that send no SMS will trigger false warnings.
- Reconcile treats a fee as part of an outgoing payment only if the SMS shows a fee.
- A restart of the dashboard (`/api/network`) uses `os.execv`; the boot loop in `payment-inbox.sh` is the safety net.
- Sessions are in memory: restarting the manager logs everyone out.
- `termux-wake-lock` is called by the boot script and the bot; the dashboard does not manage it.
- LAN mode is plain HTTP. If this ever needs remote access, put it behind a tunnel with real TLS, do not expose the port.
- Tooling gotchas seen while building: never use `pkill -f` patterns that also match your own shell command line; long-lived test servers need `setsid nohup` or they block the tool.

## 14. Suggested roadmap (in priority order)

1. **Real-message parser pass** (item 12.1). Collect 10 to 20 real messages per rail, add tests, tune the word lists and amount/balance patterns. Possibly add per-bank profiles.
2. Dashboard: a first-run **setup wizard** (token, group, test message, done) instead of the Settings page.
3. Dashboard: edit the card template (which lines, order, emoji) and the Arabic/English wording.
4. Dashboard: **restore from backup** (upload a `.sqlite3`), scheduled automatic backup to the Telegram group.
5. Per-payment **categories or notes** (campaign, donor, case number) and a monthly report by category; CSV per month.
6. Multiple groups/topics routing (e.g. outgoing payments to another topic).
7. Optional PWA install and Arabic digit display option.
8. Better delivery guarantees: mark a message sent only after Telegram acknowledges all chats, per-chat delivery tracking.
9. Split `bot.py` into modules once it is stable, keeping stdlib-only and the single-file installer (build step can concatenate).

## 15. Conventions for changes

- Keep every user-visible string in **both** languages (`T`, `M` in `bot.py`; `I18N.en` and `I18N.ar` in `ui.html`).
- New setting: add to `DEFAULTS` and `validate_settings` in `manager.py`, read it in `bot.py`, add a field in `GROUPS` in `ui.html` with `s_KEY` and `h_KEY` strings in both languages, add a test.
- New parser vocabulary: add a list to `DEFAULT_RULES`, build it with `alt()`/`words()`, add it to `RULE_KEYS` and strings `r_KEY`, `r_KEY_h` in `ui.html`.
- Never log tokens or full request bodies. Never return secrets from an API.
- After any change: tests green, rebuild the installer, test an install in a temp `PI_HOME` (`PI_HOME=/tmp/x HOME=/tmp/h bash dist/payment-inbox-install.sh --no-pkg --no-start`).

## 16. Context about the user's setup

- Phone: Android with Termux, Termux:API and Termux:Boot installed from F-Droid.
- Telegram: a forum group; **topic id 37073** is where cards go. The numeric id `849811129` the user pasted earlier is their **private chat** with the bot, not the group. The real group id (negative, starting `-100`) is found with the dashboard's "Chats seen" or `python bot.py --find-chats`. Do not hard-code ids.
- Languages: the user writes English; the SMS and probably the team use Arabic. Both are first class.
- They prefer complete step-by-step guides, and one script that installs everything.

## 17. First prompts to give the agent in Antigravity

1. "Read AGENTS.md and README.md, run `python3 tests/run_tests.py` and `python3 tests/test_parser.py`, and summarise the state of the project."
2. "Here are real SMS examples from Vodafone Cash and InstaPay (numbers changed): ... Add them to `tests/test_parser.py`, make them pass by adjusting `DEFAULT_RULES` and the patterns in `src/bot.py`, keep the existing tests green."
3. "Implement the setup wizard from section 14, item 2. Keep everything stdlib-only and bilingual. Add tests to `tests/run_tests.py` and `tests/ui_smoke.js`, then rebuild the installer."
