# Security

Please report a vulnerability in the VoxBar app or VoxBar Cloud privately, through **[Report a vulnerability](https://github.com/huangyingting/voxbar/security/advisories/new)** (the repository's Security tab). Don't open a public issue. Say what is affected, how to reproduce it, and the version (Settings › About in the app, `/healthz` for the server).

We aim to answer within a week. Fixes ship in a stable release; the advisory is published once one is available.

Supported: the newest stable release of the app, and the VoxBar Cloud service as it runs.

## Design notes

Lessons from issues found and fixed, kept so they aren't reintroduced.

- **A server on localhost is reachable from every web page.** A page can't read the answers of a request to `127.0.0.1`, but it can send one, and with DNS rebinding it can read them too. The local MCP server listens on the loopback address only, and refuses a request whose `Host` isn't a loopback name, whose `Origin` (when present) isn't local, or that posts anything but `application/json` (a page can post `text/plain` without asking the browser's permission). With a token set, it compares the `Authorization` header in constant time, and it refuses oversized bodies. Any other local server the app adds needs the same checks (`McpServerService.requestRefusal`).
- **Settings are input.** A saved value of 0 for the app lock's auto-lock ("never") was clamped to a minimum of one minute when settings loaded, so the app locked anyway. Clamp what is invalid, not what is unusual, and test the edges of every range a setting allows.
- **Keys stay with the OS.** The database key and the VoxBar Cloud refresh token live in the system keystore (Android Keystore, iOS Keychain, Windows DPAPI, a user-only file on Linux), never in the database or the settings. A restored encrypted backup is written into the app's own folder, not the user's Documents folder.
- **Secrets never reach the repository or a log.** Signing keys and their passwords live outside the repository (git ignores `key.properties`); CI reads them from secrets, and the jobs that use them are skipped when they are missing. Diagnostics reports redact keys, tokens and personal data before they leave the device.
