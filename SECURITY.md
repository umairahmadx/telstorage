# Security Policy

## Supported versions

Security fixes are provided for the latest released `1.2.x` line on `main`.

| Version | Supported |
|---|---|
| 1.2.x | Yes |
| < 1.2 | No |

## Reporting a vulnerability

Please **do not** open a public issue for security vulnerabilities.

Report vulnerabilities privately through GitHub Security Advisories:

https://github.com/umairahmadx/telstorage/security/advisories/new

Include as much detail as possible:

- A description of the issue and its impact.
- Steps to reproduce or a proof of concept.
- Affected platform(s), version/commit, and configuration.
- Any suggested mitigation or fix.

Never include real bot tokens, channel IDs, passwords, `.env` contents, or personal file data in a report. Redact or use test credentials.

This is a personal open-source project maintained on a best-effort basis; reports will be acknowledged and investigated as soon as practical.

## Scope

In scope:

- The Flutter client in `lib/` and platform host projects.
- The reference Google Apps Script endpoint in `google_apps_script/`.
- The Cloudflare Worker CORS proxy in `backend/`.
- CI workflows and repository configuration.

Out of scope:

- Vulnerabilities in Telegram, Google Apps Script/Sheets, Cloudflare, storage.to, OpenSubtitles, LRCLIB, or third-party Flutter packages that are not caused by how TelStorage uses them. Report those to the upstream provider.
- The reference auth backend's documented design limitations when deployed for untrusted multi-user exposure (plaintext password comparison in a Google Sheet). See the security notes in [`README.md`](README.md#getting-started) and harden before public deployment.
- Denial of service or rate-limit behavior caused by abusing Telegram's API against its Terms of Service.

## Security design notes

- Files are stored in the private Telegram channel configured by the user; TelStorage does not operate a storage server.
- Bot tokens and channel IDs are stored on-device with `flutter_secure_storage`.
- `.env`, keystores, `key.properties`, and local build credentials are gitignored.
- Uploads are hashed while streaming; downloads are verified against SHA-256 before use.
- The Cloudflare Worker only proxies URLs beginning with `https://api.telegram.org/file/`.
- Public share links upload content to the external `storage.to` service when initiated by the user; subtitles and lyrics query OpenSubtitles and LRCLIB when those features are used.
- Diagnostics logs may contain app metadata and stack traces; redact secrets before sharing a diagnostic report.
