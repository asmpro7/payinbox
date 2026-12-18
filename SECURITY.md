# Security Policy

## Security Model

PayInbox runs locally on an Android phone inside Termux and communicates directly with the Telegram Bot API over HTTPS.

Key built-in protections:
- **OTP & verification code redaction**: Messages matching `CORE_OTP` (built-in, cannot be disabled from the dashboard) or user-defined `otp` rules are never stored in plain text (`[hidden: looks like a security code]`) and are never posted to Telegram.
- **Secret handling**: `BOT_TOKEN` is stored in `.env` (`chmod 600`), never logged, and never returned by any dashboard API endpoint.
- **Local-only dashboard by default**: `manager.py` binds to `127.0.0.1` and enforces `Host`, `Origin`/`Referer`, `HttpOnly; SameSite=Strict` cookies, `X-CSRF` headers, PBKDF2-SHA256 password hashing (150k iterations), and login brute-force lockouts.
- **LAN mode warning**: Enabling Wi-Fi access (`lan: true`) exposes plain HTTP on the local network; only use it temporarily on trusted networks or behind an encrypted tunnel.

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for security vulnerabilities (especially anything involving OTP bypass, authentication bypass, CSRF/XSS, or token leakage).

Instead, use GitHub's **Private Vulnerability Reporting** ("Security" tab -> "Report a vulnerability") or contact the repository maintainer directly with:
- A description of the vulnerability and impact
- Steps to reproduce (sanitized; never include real bot tokens, phone numbers, or OTPs)
- Suggested fix if available
