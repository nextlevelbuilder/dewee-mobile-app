# Decisions

## Existing Cloud users first · 2026-12-12

The [early iOS submission](plans/ROADMAP.md) is a scoped exception to the four-tab and joint pilot sequence below. It uses Chats and Settings for existing accounts in ready Cloud workspaces. Apply iOS portions of OG-0 through OG-2. Android, self-hosted and push evidence remains due at the full pilot. This decision does not authorize signing, submission or publication.

## Full mobile program

2026-12-01 (refined 2026-12-05) | Approved product direction and M0 baseline choices; signing, store submission, and release approval remain separate Owner Gates (OG-0 / OG-1 / OG-2).

| ID | Decision |
|---|---|
| MD01 | Separate public Apache-2.0 repo with both iOS and Android |
| MD02 | Native Swift/SwiftUI/UIKit, Kotlin/Compose/Views; no hybrid main UI; V1 uses 4 core tabs (`Chats`, `Inbox`, `Tasks`, `More`) |
| MD03 | Parallel development; independent mobile release gates, no blocker for desktop/web G7 |
| MD04 | Progressive parity: V1 command center (splitting M2a Super Agent chat from M2b Native Rooms and M2c optional Media), V2 standalone (in-app account deletion moves earlier to iOS 1.0, owner decision 2026-12-14), V3 advanced operations, V4 native enhancements |
| MD05 | Gateway sole business authority; share versioned schemas, golden fixtures, and W3C design tokens (`shared/tokens/dewee-tokens.json`), not React UI |
| MD06 | Independent native client logic using a symmetric layered architecture; Rust/KMP deferred until measured parity-defect and performance evidence |
| MD07 | First-party native OIDC code + PKCE S256, separate mobile session audience, single-process serialized token refresh, OS device-bound secure storage, optional local step-up biometrics/passcode for high-impact approvals |
| MD08 | Durable server jobs and inbox; APNs/FCM/Web Push best-effort generic hints only (no lock-screen secrets or direct Approve/Deny buttons); no iOS NSE auth fetch in V1 |
| MD09 | Memory-first cache for V1 M0–M2a (+ small encrypted draft/outbox metadata); promote to scoped encrypted SQLite only at M2a→M2b if physical-device measurements justify it and security/license review passes |
| MD10 | Isolated WebViews only for gated HTML capabilities; native trusted UI for auth, secrets, approvals, and Emergency Stop |
| MD11 | Remote Computer Use through Gateway and trusted target broker; no phone-wide automation |
| MD12 | Physical-device performance/accessibility budgets calibrated at M0 on 4 reference devices (2 iOS, 2 Android); approved minimum OS baseline: **iOS 17+** and **Android API 26 (Android 8.0)+** |
| MD13 | V2–V4 require evidence, owner scope, and owning upstream gates |
| MD14 | Owner Gates: **OG-0** (OS minimums, 4 reference devices, dependencies/licenses, Bundle/App IDs, CI), **OG-1** (OAuth clients, AASA/`assetlinks.json`, APNs/FCM staging), **OG-2** (signing, store accounts, privacy manifest/data safety, read-only V1 billing, pilot go/no-go) |

Measure accepted work, time to useful result, approval resolution, and recovery — not message volume. Revisit with evidence. [ADR register](docs/adr/README.md), [screen map](docs/SCREEN-MAP.md), [roadmap](plans/ROADMAP.md).

## MD15–MD17: owner-approved live workspace (2026-12-03)

| ID | Decision |
|---|---|
| MD15 | C: native multimodal live workspace, typed @ / # $, multimedia, voice control, camera/screen, group rooms and translation; shared schemas, independent gates |
| MD16 | D3: adaptive listener/on-demand/proactive/moderator, scoped track consent and human priority |
| MD17 | E3: configurable data-kind/participant lifecycle, review and promote via canonical stores; default no raw recording |

[ADR 0006](docs/adr/0006-multimodal-live-workspace.md), [design](docs/MULTIMODAL-LIVE-WORKSPACE.md). L0 validates candidates, no dependency approval. M5 unaffected.

## MD18: Adaptive intelligence (owner decision B+B, 2026-12-08)

| ID | Decision |
|---|---|
| MD18 | Cross-cutting post-MVP adaptive intelligence in outcome-driven slices; per-consumer opt-in and qualified activation |

[ADR 0007](docs/adr/0007-adaptive-intelligence.md) and [design](docs/ADAPTIVE-INTELLIGENCE.md): cross-cutting post-MVP, outcome-driven slices. Existing core decisions and trust lanes remain in force; per-consumer opt-in and qualified activation, no new dependency or release approval.
