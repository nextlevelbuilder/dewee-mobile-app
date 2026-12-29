# Evidence ledger

## Early iOS 1.0 · [#29](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/29)

Record build, contract revision, device and OS, command, evidence link, failures and limitations for each row. Never paste reviewer credentials.

| Workstream | State |
|---|---|
| [#30](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/30) Native foundation and existing Cloud sign-in | NOT TESTED |
| [#31](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/31) Super Agent chat and independent sessions | NOT TESTED |
| [#32](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/32) Server execution and recovery after app termination | NOT TESTED |
| [#33](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/33) App Review compliance and reviewer workspace | NOT TESTED |
| [#34](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/34) Internal TestFlight, release candidate and manual App Store release | NOT TESTED |
| Submission approval / submission / Apple approval / publication | All pending |

The remaining tables track the full program independently.

All gates are currently **NOT TESTED**. Planning and UI design artifacts are not implementation proof.

## Owner Gates

| Owner Gate | Scope | Status | Notes |
|---|---|---|---|
| **OG-0** | Minimum OS, 4 reference physical devices, dependencies/licenses, Bundle/App IDs, CI | **IN PROGRESS** | Minimum OS baseline approved (`iOS 17+`, `Android API 26+`); 4 device models, Bundle/App IDs, dependency allowlist & CI pending |
| **OG-1** | OAuth iOS/Android clients, AASA/`assetlinks.json`, APNs/FCM staging | **NOT TESTED** | Required before M1 exit / M3 start |
| **OG-2** | Signing, store accounts, privacy manifest/data safety, pilot go/no-go | **NOT TESTED** | Required before M5 pilot |

## Milestone Gates

| Gate | Issue | Status | Notes |
|---|---|---|---|
| **M0** | [#2](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/2) | NOT TESTED | Passes only after both `#11` and `#12` pass on physical devices |
| **M0 iOS** | [#11](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/11) | NOT TESTED | Requires 2 named physical iOS/iPadOS devices |
| **M0 Android** | [#12](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/12) | NOT TESTED | Requires 2 named physical Android devices (incl. low/mid-range) |
| **M1** | [#3](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/3) | NOT TESTED | Depends on M0 + `#3228` + OG-1 (OAuth) |
| **M2a** | [#4](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/4) | NOT TESTED | Real Super Agent & existing sessions chat (decoupled from `#3230`) |
| **M2b** | [#4](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/4) | NOT TESTED | Native Rooms/DM (depends on `#3230`); SQLite promotion review point |
| **M2c** | [#4](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/4) | NOT TESTED (optional) | Scoped Media & Share Extension handoff (`#3234`) |
| **M3** | [#5](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/5) | NOT TESTED | Depends on M1 + M2a + `#3231/#3328/#1440/#3345` + OG-1 (APNs/FCM) |
| **M4** | [#6](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/6) | NOT TESTED (optional) | Isolated MCP Forms/Apps (`#3232/#3233`) |
| **M5** | [#7](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/7) | NOT TESTED | Core V1 Pilot (requires M0–M3 + OG-2 + independent review) |
| **M6** | [#8](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/8) | NOT TESTED | V2 Standalone + mandatory in-app account deletion (`#3229`) |
| **M7** | [#9](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/9) | NOT TESTED | V3 Remote DevBox / Computer Use / Federation |
| **M8** | [#10](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/10) | NOT TESTED | V4 Native enhancements (evidence-led) |

## CI-only records (not gate evidence)

CI on hosted runners proves a reproducible build and unit behaviour against synthetic fixtures. It
never moves a gate above `NOT TESTED`; physical devices and real staging sign-in do.

| Date | Slice | Commit / run | Toolchain | Result | Limits |
|---|---|---|---|---|---|
| 2026-12-15 | iOS walking skeleton (#11, #30): `ios/` packages and shell | PR #38 at commit 7c5b0b5, `.github/workflows/ios.yml` run 49360476921 | `macos-latest` runner, macOS 26.7.3, Xcode 26.6 (17F113), Swift 6.3.3; packages in Swift 6 mode | `swift test` for DeweeCore/Networking/Auth (16 + 26 + 25 tests), unsigned generic-device build, ad-hoc signed simulator `xcodebuild test` (8 tests) all pass | Fixture-only: no mobile OAuth client (dewee#4256), no relay schema (dewee#4257); no physical device, Instruments, VoiceOver or IME evidence yet |
| 2026-12-15 | iOS review fixes on PR #38: refresh-token persistence and session-ended handling | PR #38 at commit 7c0fedb, `.github/workflows/ios.yml` run 49375763956 | as above | Pending: the run was not picked up by a hosted macOS runner (capacity); no CI result yet | Scope isolation is partial: sign-out and server-ended sessions call `SessionScopeController.end()` and a test covers it, but nothing calls `activate()` yet because M0 fetches no account or workspace data. Isolation on workspace switch is not delivered until the workspace screen lands |
| 2026-12-29 | Setup cards, DevBoxes, agent and integration management, Pause all and rooms on iOS and Android (#67 to #71) | PR #73 at commit af46295; `.github/workflows/ios.yml` run 52584077081, `android.yml` run 52584077263, `contracts-check.yml` run 52584077125 | iOS: `macos-26-arm64` runner, Xcode 26.6. Android and contracts: the versions the workflows pin | All passed: iOS package tests, unsigned device build, simulator tests and screen renders; Android debug build, lint and unit tests; contract validator and secret scan | Synthetic fixtures only. No physical device and no staging sign-in. The pinned Gateway contract commit is not yet on the Gateway `dev` branch |

## Required evidence record per gate

For every gate transition to `PASS`, record:
1. Pinned repo commit, build digest, `contracts/manifest.json` revision, and upstream Gateway version.
2. Exact build/test/benchmark commands and pass/fail outputs (synthetic data only).
3. Named physical device models, OS versions, refresh rates, thermal/network conditions, workload revision, sample counts, cold/warm start, p50/p95 input latency, jank %, peak RAM, energy, and crash-free rate (as applicable).
4. Negative security tests: wrong tenant/workspace, concurrent 401 refresh serialization, mid-flight switch & offline logout, stale/resolved approval, unknown-effect reconciliation, backup exclusion, lock-screen redaction, and WebView isolation (where applicable).
5. Cross-client continuity proof (Desktop/Web ↔ iOS ↔ Android) and Gateway Trace parity (`X-Request-Id` / `traceparent` visible in RGD/CCP/CLI or explicit N/A).
6. Known limitations, disabled capabilities (`CapabilityMap`), independent reviewer sign-off, and owner decision.

Status definitions: `PASS` = real physical-device evidence verified; `FAIL` = tested and unmet; `BLOCKED` = exact missing prerequisite recorded; `NOT TESTED` = otherwise. Track accepted slices, review cycles, and rework per gate.

## Independent live-workspace capabilities

| Independent capability | Issue | Status |
|---|---|---|
| I0/I1 composer/media | #4 | NOT TESTED |
| Native A2UI | #16 | NOT TESTED |
| L0–L6 live | #15 | NOT TESTED |
| D3/E3 client policy/review | #15 | NOT TESTED |

See [native live design](../docs/MULTIMODAL-LIVE-WORKSPACE.md). No core gate status change.

## Independent Adaptive Intelligence evidence (post-MVP)

| Slice | Owner | Status |
|---|---|---|
| V1 protected interaction / suggestions | #27 + existing composer/timeline owners | NOT TESTED |
| V3/V5 execution target journey | #9 | NOT TESTED |
| V0/V2/V4/V6/V7 contracts/outcomes | #26 + owning Gateway issues | NOT TESTED |

[Design and gates](../docs/ADAPTIVE-INTELLIGENCE.md). No existing acceptance status changed.
