# Changelog

## 0.3.2 (2026-12-19)

- Administrator steps refuse a result file that someone else put in the temp folder first.
- With a new data folder and another wallet, `device switch` now switches from the wallet the installed service runs for. Before, `device switch` and `device setup` each sent you to the other.
- `agent status` says when open deposits could not be read. Before, they were left out, as if there were none.
- The `sentinel-dvpnd` daemon is the same build as in v0.3.1.

## 0.3.1 - security fixes (2026-12-19)

- Another program on the computer can no longer stand in for a Windows tool while a wallet is created, read or checked: every tool is started by its full path.
- A new key file is created locked to your account, SYSTEM and Administrators. Before, it was locked just after it was created.
- Service setup refuses a service folder that another user planted or owns, and links in its place.
- Connect on launch only picks servers in the cheapest price band. Favourites are still your choice.
- Commands that show or change secrets stay blocked in the in-app command line when flags come first.
- Text in exported history can no longer run as a spreadsheet formula.
- A server whose listed address is on your own computer or local network is never contacted.
- Administrator steps work on accounts whose temp folder has a short name (`JOHNSM~1`). Before, the service could not be installed there.
- Electron 42.11.18 and patched libraries.
- The `sentinel-dvpnd` daemon is the same build as in v0.3.0.

## 0.2.1 - patch release (2026-11-09)

- Running `daemon install --yes` again (reinstall or repair) no longer fails with "System error 1378" when your user is already in the `sentinel-dvpn` group: Windows PowerShell 5.1 turned `net.exe`'s "already a member" line into a fatal error before the script could check for it.
- A node that accepts the session but passes no traffic is now described in plain words everywhere in the app, including the session list ("Connected to the server, but no traffic gets through it. Try another server or protocol."). The raw connection details stay in the app log only (Q0369).
- App-only patch: the Sentinel daemon and CLI are unchanged (fork cut `final6.5`, `90014b2`). Windows x64 and ARM64 installers.

## 0.2.0 - final release (2026-11-09)

- Built on the Sentinel Solana fork cut `final6.5` (`90014b2`): status fails fast (2 s) while the service restarts or stops (Q0469); a tunnel that receives nothing is reported within 2 s and long soaks show no false "Reconnecting" (Q0445, Q0480).
- Elevated service steps accept the Windows service name `sentinel-dvpnd$c0`, so `daemon install` / `daemon set` work again and the kill-switch setting survives a service restart (Q0478).
- Windows x64 and ARM64 installers (0.2.0, plus the 0.1.0 installers rebuilt on the same cut); the Sentinel CLI and daemon are published alongside.

## 0.2.0 - RC2 (2026-11-09)

- Built on the Sentinel Solana fork cut `final6.1` (`02b22fc`).
- RPC config writers: a stored http RPC gate is carried through every settings path; a newly entered RPC stays https-only (Q0468, Q0478).
- Windows x64 and ARM64 installers; the Sentinel CLI and daemon are published alongside.

## 0.1.0 - RC1 (2026-11-08)

- First release candidate, built on fork cut `final6`/`final6.1`.
- Per-session pay-direct and plan subscriptions, kill switch, split tunnelling, full CLI.
