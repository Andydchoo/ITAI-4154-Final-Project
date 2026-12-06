# FinMusic — Security and Privacy

**Written 2026-12-05 as a single place for rules that already existed.** Nothing here is new: each requirement was set earlier in [`CLAUDE.md`](../CLAUDE.md), [`ARCHITECTURE.md`](ARCHITECTURE.md), [`WORKFLOW.md`](WORKFLOW.md) or a phase, and the "Source" column says where. The verification column repeats what the project's record says; where the record says something was not verified, so does this file.

**DRAFT for the author's review.** § 2 (the threat model) is the one part that was not written down before; it is derived from the existing rules and needs the author's agreement.

---

## 1. What is protected

| Asset | Why it matters |
|---|---|
| The Jellyfin access token (one per server) | Whoever holds it can use the account on the server until it is revoked |
| The password | Typed at sign-in, sent once to the server, never stored |
| Server addresses and the server's identity | They reveal a home network or a tailnet; a wrong address must not receive a token |
| Listening history and library contents | Personal data; they say what a person listens to and when |
| Downloaded music | The user's property; must not be lost or readable by other apps |
| The developer's secrets | Test-account credentials, signing files, the team's local configuration |

## 2. Threat model

FinMusic is a client for a server its user (or someone they trust) runs. It has no backend of its own and no accounts of its own.

**Defended against**

| Threat | Main control |
|---|---|
| A token sent to the wrong machine (a stale LAN address that now belongs to another device, a mistyped host) | Server identity check before any authenticated request (S-03) |
| A passive listener on an untrusted network | HTTPS by default; plain HTTP only by explicit choice and only to private addresses (S-04, S-05) |
| Secrets leaking through logs, crash reports or a shared diagnostics file | One redactor for everything logged or exported (S-09 to S-11) |
| Secrets leaking through backups, widgets or another app extension | Keychain items that never leave the device; widgets get no token (S-01, S-13, S-17) |
| A hostile or broken server response that names a file path | File names built from IDs only (S-14) |
| A redirect that carries the `Authorization` header to another host | Redirects are refused (S-07) |
| One account's data appearing in another's | Every stored record is scoped to a server and account (S-16) |
| An AI coding agent reading, printing or committing secrets | Deny rules, ignore rules and written instructions (§ 5) |

**Not defended against, by decision or by limit**

- **An active attacker on a plain-HTTP connection.** The server identity check catches honest mistakes; it is not authentication. Over HTTP an attacker on the path can fake the server's ID and read the password. Only HTTPS with a valid certificate, or a tunnel such as Tailscale, protects against that. The app warns when HTTP is enabled for an address.
- **A compromised or malicious Jellyfin server.** The server is trusted with the account by definition.
- **A jailbroken or unlocked, stolen device.** Protection is what iOS provides: the Keychain and file protection after the first unlock.
- **Certificate pinning.** Not implemented and not in the requirements; the system's certificate validation is used unchanged. Self-signed certificates are therefore not accepted.

## 3. Requirements

### Authentication and tokens

| ID | Requirement | Source | Verification on record |
|---|---|---|---|
| S-01 | Tokens and the install's `DeviceId` live only in the Keychain and in memory: accessible after first unlock, this device only, not synchronized. Never in logs, the database, `UserDefaults`, widget data or diagnostics | Architecture › Networking; invariant 9 | Phase 09 privacy review; `KeychainTests` |
| S-02 | The token travels only in the `Authorization` header, never in a URL, for the API, streams, downloads and artwork | Architecture › Networking; Phases 18 and 36 | Phase 09 review (a search of the sources for `api_key` finds only the redactor) |
| S-03 | Before credentials or a token go to any address, the app fetches the unauthenticated `/System/Info/Public` and requires the same server ID the token was issued for | Architecture › Networking; invariant 2 | Phase 02 tests; checked on the iPhone for LAN and Tailscale |
| S-04 | The password is never stored. Sign Out ends the session on the server first, then deletes the token. Orphaned tokens are deleted at launch | Phase 02; Phase 09 | Phase 09 review |

### Transport

| ID | Requirement | Source | Verification on record |
|---|---|---|---|
| S-05 | HTTPS is the default. An `http://` address works only if the user enabled it for that address, after a warning, and only for a private host (RFC 1918, link-local, `.local`, an unqualified name, Tailscale's range). A token never goes over HTTP to any other host | Architecture › Plain-HTTP policy (`TransportPolicy`) | Phase 02 tests and UI tests |
| S-06 | No global App Transport Security exception. `NSAllowsLocalNetworking` is the only key; no arbitrary loads, no per-domain exception | `CLAUDE.md`; `Config/FinMusic-Info.plist` | ATS matrix measured on the simulator in Phase 02; the address matrix checked on the iPhone in Phase 09 |
| S-07 | Network sessions are ephemeral: no URL cache, cookies or credential storage on disk. Redirects are never followed | `HTTPTransport.swift` | Phase 09 review |
| S-08 | Local-network access states its purpose (`NSLocalNetworkUsageDescription`) and shows a clear error when the permission is denied | Architecture › Local Network privacy | Phase 02 |

### Logging and diagnostics

| ID | Requirement | Source | Verification on record |
|---|---|---|---|
| S-09 | Every logged URL, header or request body goes through one shared redactor: `api_key` query items, the `Authorization` and legacy token headers, `Token="…"` fragments and password fields | `CLAUDE.md` › Logging; from Phase 02 | `RedactorTests` |
| S-10 | Errors are never logged raw, because a system error can contain a URL, host, path or ID. They go through `Redactor.describe` | Phase 09 (38 log lines and 3 shown error texts were found and fixed) | `DiagnosticScrubTests` |
| S-11 | The diagnostics file is built on the device, shown to the user line by line and shared only by the user. Addresses, names, IDs, file paths and tokens are replaced. Nothing is sent automatically | Phase 09 | `DiagnosticsTests`; an export read on the iPhone in Phase 12 ("no private data found") |
| S-12 | Crash reports are opt-in, off by default, kept on the device, and deleted when the setting is turned off. No third-party crash service | Requirements › Diagnostics; Phase 09 | `DiagnosticsTests`; checked on the iPhone in Phase 09 |

### Storage

| ID | Requirement | Source | Verification on record |
|---|---|---|---|
| S-13 | Databases, downloads, the saved queue, the widget folder and crash reports are excluded from backups. Server profiles are backed up but hold no secrets: a restored phone asks for sign-in again | Phase 09 | `BackupExclusionTests` |
| S-14 | File names come from IDs, never from server-provided strings. Only paths relative to a known base directory are stored | `CLAUDE.md` › Storage; invariant 8 | Package tests |
| S-15 | Files use the protection class "until first user authentication", so a locked phone keeps playing and files are encrypted before the first unlock | Architecture › Storage layout | Code read in Phase 09 |
| S-16 | Every database, queue file, download, artwork and lyrics folder sits under one server-and-account scope | Invariant 6 | Existing tests; Phase 09 review |

### Extensions and third parties

| ID | Requirement | Source | Verification on record |
|---|---|---|---|
| S-17 | Widgets never hold or use a token and never use the network. They read a snapshot with display text and links; the widget target links no Keychain, network or database code | Invariant 10; Phase 08 | `WidgetTests`; a check of the built widget's linked symbols in Phase 08 |
| S-18 | No tracking, analytics, ads or third-party SDK. A privacy manifest declares no tracking and no collected data | Requirements › Diagnostics; Phase 09 | `PrivacyInfo.xcprivacy` for the app and the widget |
| S-19 | The only outside service is the optional LRCLIB lyrics lookup: off by default, sends title, artist, album and length, disclosed next to its switch | Requirements › External services; Phase 07 | Phase 07; Phase 15 review against App Review guideline 5.1.2 |
| S-20 | No third-party code dependencies, so there is no supply chain beyond Apple's SDK | Phases 02 and 03 (SDK and GRDB declined) | `Package.swift` |

## 4. Design decisions made for security

- **Own API client instead of the official Jellyfin Swift SDK (Phase 02).** The SDK's sign-out called an admin endpoint with the token in the URL path, and the identity check, the HTTP policy and the redactor would have had to be wrapped around its request pipeline.
- **Stream authentication changed twice.** Phase 04 passed the header to Apple's player through an undocumented option. Phase 18 replaced that with a local proxy, to avoid a private API in a public release. Phases 33–36 replaced Apple's player with FinMusic's own engine, whose fetchers send the header themselves; the proxy and the undocumented option are both gone.
- **Per address, not per network.** iOS cannot reliably tell an app which network is "trusted" without a location permission, so plain HTTP is allowed per address.
- **Tailscale over plain HTTP is not made to work.** Measured in Phase 02: iOS blocks `http://` to Tailscale addresses and `*.ts.net` names even with local networking allowed. The project did not add an exception; remote access needs HTTPS.
- **The app's own switch is the crash-report consent.** Apple's diagnostics delivered reports even with the system's sharing switches off, so FinMusic saves only reports from after its own setting was turned on.

## 5. Rules for AI coding agents

The AI wrote the code, so the process needed its own controls. These were in force from the first commit.

| Rule | Where it is enforced |
|---|---|
| The agent cannot read `.env*`, local xcconfig files or signing files | Deny rules in [`.claude/settings.json`](../.claude/settings.json) |
| Those files, build output and exported diagnostics are never committed | [`.gitignore`](../.gitignore), created before the first code commit |
| Never read, print or commit secrets; never ask the user to paste credentials into the chat | `CLAUDE.md` › Secrets |
| Live-test credentials come only from environment variables; tests skip when they are missing; none in shared Xcode schemes, fixtures or commit messages | `CLAUDE.md`; `WORKFLOW.md`; `scripts/test-live.sh` |
| No destructive change to the real Jellyfin library or the home network without specific approval; read-only calls preferred; a test account for writes | `CLAUDE.md` › Scope |
| No invented endpoints, SDK interfaces, entitlements or test results | `CLAUDE.md` › Scope |
| Build output is kept quiet so logs with paths and hosts don't flood the session | `CLAUDE.md` › Build output |
| Names from the user's music library stay out of committed files; tests and screenshots use a fictional sample library | `Design/Screenshots/README.md`; the mock library in the package |
| Nothing is pushed without asking | `CLAUDE.md` › Approval checkpoint |
| No command is run against the physical iPhone; diagnostics exports are handed over by the user | Author's instruction during the project |

## 6. Known limits and open items

- **Plain HTTP exposes the password** to anyone on the path when the user enables it (§ 2). The warning text says so.
- **The server ID check is not authentication** over HTTP (§ 2).
- **Live playlist writes were never tested against a real server**, because no test account was available; they are covered by mocks.
- **The ATS matrix** was measured on the simulator; on the iPhone only the two cases in daily use were checked (home network over HTTP, Tailscale over HTTPS).
- **The Debug-only test checklist** writes the tester's notes into the diagnostics file as typed; the redactor cannot know song or artist names. The screen says so, and Release builds have no such screen.
- **Before any public release** ([`research/PUBLIC_RELEASE.md`](research/PUBLIC_RELEASE.md)): replace the personal contact address used for LRCLIB, review the App Store privacy details, add an in-app privacy policy, and answer the export-compliance question (the app uses only the system's HTTPS).
- **No independent security review** has been done. The Phase 09 privacy review was carried out by the AI and read by the author; the code audit of 2026-11-08 ([`research/CODE_AUDIT.md`](research/CODE_AUDIT.md)) looked at code quality, not security.

## 7. Reporting a problem

FinMusic is a personal project. A security problem can be reported through the repository's issue tracker; please leave out server addresses and tokens.
