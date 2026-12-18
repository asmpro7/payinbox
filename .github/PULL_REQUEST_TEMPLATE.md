## Summary

<!-- Describe what this PR changes and why. -->

## Checklist

- [ ] Standard library only (no `pip` packages added)
- [ ] Compatible with Python 3.11–3.13 (no backslashes inside f-string expressions)
- [ ] Bilingual strings updated for both English and Arabic (`src/bot.py` and `src/ui.html`)
- [ ] `python3 tests/test_parser.py` passes
- [ ] `python3 tests/run_tests.py` passes (including `ui_smoke.js` if `tests/node_modules` is installed)
- [ ] `python3 install/build_installer.py` run and `dist/payment-inbox-install.sh` updated if `src/*` changed
