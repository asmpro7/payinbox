# Changelog

All notable changes to PayInbox will be documented in this file.

## [1.0.0] - 2026-12-18

### Added
- Per-chat delivery tracking in `flush()` so partial multi-chat failures only retry unacknowledged chats.
- Localized uptime strings (`en` / `ar`) and in-page confirmation modal in `src/ui.html`.
- Version reporting (`VERSION = "1.0.0"`) in `/api/status`, the Home card, and Telegram `/status`.
- Open-source GitHub repository setup: MIT `LICENSE`, `SECURITY.md`, `CONTRIBUTING.md`, issue/PR templates, and GitHub Actions CI & Release workflows.

### Fixed
- `/unparsed` Telegram command now excludes `noise` messages, matching the dashboard count and filter.
- Removed duplicate `words()` definition in `src/bot.py`.
- Hardened `send_file()` with `MIGRATED` chat resolution, `429 retry_after` handling, and missing-topic fallback to General; cleaned up temporary `export.csv` after `/export`.
- Loaded `meta.chat_map` in `--demo` mode.
- Closed SQLite connections in `finally` blocks across `src/manager.py` and ensured `dl_backup.tmp` cleanup on error.
- Guarded `fcntl` imports for cross-platform unit testing, pruned expired sessions/lockouts, and added `Origin`/`Referer` validation when LAN mode is disabled.
