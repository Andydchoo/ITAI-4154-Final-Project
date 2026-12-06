# Phase 02 — Jellyfin authentication and multi-server configuration

## Goal
Securely connect to real Jellyfin and manage distinct server accounts.

## Scope
- Choose verified SDK/networking adapter; implement authentication, token Keychain, logout/reauthentication, clear actionable errors.
- Keychain items use `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` and are not synchronizable. Store one stable per-install `DeviceId`. Logout revokes the session on the server before deleting the local token.
- Use the `Authorization: MediaBrowser …` header. Record the user's Jellyfin server version and which legacy auth forms it accepts, and set the minimum supported server version in `docs/ARCHITECTURE.md`.
- Add/remove/switch multiple server profiles (one account per server); separate state by actual server/account identity.
- Configure LAN/Tailscale/HTTPS aliases. Bind each token to the login `ServerId`, and require `/System/Info/Public` `Id == ServerId` before sending credentials or a token to any alias. Fail safely on mismatch. Document that this check catches misconfiguration but does not authenticate the server over plain HTTP.
- Avoid global ATS exceptions and insecure remote transport. Implement the per-alias plain-HTTP policy from `docs/ARCHITECTURE.md`: explicit user opt-in with a warning, private hosts only, HTTPS recommended (Tailscale certificates for remote).
- Add `NSLocalNetworkUsageDescription` and a clear error state when Local Network permission is denied.
- **ATS verification matrix** (record actual results in `docs/ARCHITECTURE.md`): with only `NSAllowsLocalNetworking`, test plain HTTP to a LAN IP literal, a `.local` host, a Tailscale `100.x` literal, a MagicDNS short name and a `*.ts.net` FQDN, plus HTTPS to `*.ts.net`. Do not assume which of these ATS allows.
- Add the shared redactor (see `docs/ARCHITECTURE.md`) and route all networking logs through it, starting this phase.
- Create login/setup UI and basic authenticated API read-only probe.

## Acceptance and actual verification
- Automated mock tests: login success/failure, expired credential, timeout, alias mismatch, Keychain adapter (accessibility attribute asserted), cross-server isolation, URL validation, HTTP policy (token refused for non-private or non-opted-in HTTP hosts), redactor coverage for every token/password form listed in the architecture.
- Simulator build/tests pass. Integration test with user's Jellyfin on a trusted network if available, using env-var credentials via `scripts/test-live.sh` (skipped, not passed, when absent); mark otherwise not verified.
- Tokens never appear in logs, commits, or UI screenshots. Account removal clears relevant tokens without deleting unrelated servers.

## Manual user validation
- Add real Jellyfin, login, relaunch (session restored), switch two configured server profiles if available, test wrong password and no-network error. Validate LAN and Tailscale/HTTPS aliases where configured; do not require sharing credentials with chat.

## Out of scope
Full indexed library/search, audio, downloads, playlists.
