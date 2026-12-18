# Contributing to PayInbox

Thank you for helping improve PayInbox! Please read [AGENTS.md](AGENTS.md) and these guidelines before opening a pull request.

## Hard Constraints

1. **Python standard library only**: Do not add third-party `pip` dependencies or compiled extensions.
2. **Termux Python 3.11–3.13 compatibility**: Do not put backslashes inside f-string expressions (`f"{...}"`), and keep OS-specific calls (`fcntl`, `/proc`) guarded.
3. **Bilingual UI & Messages**: Every user-visible string must exist in both English and Arabic (`T`/`M` in `src/bot.py`, `I18N.en`/`I18N.ar` in `src/ui.html`).
4. **Never weaken OTP filtering or secret protection**: `CORE_OTP` must remain active, SQL queries must use bound parameters, and HTML output must be escaped (`html.escape` / `esc()`).
5. **No raw regexes in `rules.json`**: User-editable parser rules must stay plain word/phrase lists.

## Sharing SMS Samples Safely

When submitting an issue or pull request with real bank/wallet SMS wording:
- **Never** paste real OTPs, verification codes, passwords, or PINs.
- **Replace** real phone numbers, account numbers, and personal names/addresses with synthetic placeholders (e.g. `01001234567`, `user@instapay`, `123456789`).
- Keep the **exact surrounding punctuation, Arabic wording, currency format, and line breaks**.

## Local Development & Verification

```bash
# 1. Parser unit tests
python3 tests/test_parser.py

# 2. Full end-to-end suite (manager + bot + fake Telegram + fake termux-sms-list)
cd tests && npm install && cd ..
python3 tests/run_tests.py

# 3. Rebuild the single-file Termux installer after editing src/*
python3 install/build_installer.py

# 4. Smoke-test the built installer in an isolated directory
PI_HOME=/tmp/pi_test HOME=/tmp/h_test bash dist/payment-inbox-install.sh --no-pkg --no-start
```

If you change anything under `src/`, always rebuild `dist/payment-inbox-install.sh` in the same PR so the installer stays in sync.
