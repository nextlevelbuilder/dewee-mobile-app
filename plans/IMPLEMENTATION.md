# Implementation handoff

2026-12-01 | Proposed execution plan; no implementation dispatch or release approval. [Epic #1](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/1), [roadmap](ROADMAP.md), [evidence ledger](EVIDENCE.md). Start from [decisions](../DECISIONS.md), [PRD](../docs/PRD.md), [architecture](../docs/ARCHITECTURE.md) and [UX/AX standards](../docs/UX-AX-STANDARDS.md). This plan refines the existing M0–M8 gates, not a new competing roadmap.

## Ownership and parallel execution

| Lane | Owns | Does not own |
|---|---|---|
| iOS | Native Swift, SwiftUI/UIKit, Keychain, lifecycle, APNs, release build and device evidence | Android implementation, server-side policy |
| Android | Native Kotlin, Compose/Views, Keystore-backed storage, lifecycle, FCM, release build and device evidence | iOS implementation, server-side policy |
| Joint mobile | Shared design tokens/strings, pinned generated bindings, synthetic fixtures, parity and performance matrix | Shared business backend or unnecessary FFI |
| Dewee Gateway | Canonical identity/session, rooms, tasks, approvals, notification projection/delivery and schemas | Mobile UI |
| Desktop/web | Existing shared React core and G0–G7 release | Mobile native UI or mobile release approval |

One issue/worktree per implementation slice; independent review; no duplicate ownership. Use accepted slices and measured throughput, not estimates presented as schedule commitments. Re-scout upstream source and issue status before each integration. A mock-only milestone is never production readiness. Release evidence remains NOT TESTED until executed. No additional repos for contracts unless justified by measured need.

## M0: independently runnable native foundations

- Shared parent [#2](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/2): agree minimal fixture shape and provenance with Gateway [#3227](https://github.com/nextlevelbuilder/dewee/issues/3227), common synthetic timeline/stream workloads, design semantics, device matrix, dependency/license review and acceptance report. Do not invent real routes.
- iOS [#11](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/11): small Swift app, theme/localization, native navigation and timeline fixture, actual iPhone/iPad device evidence.
- Android [#12](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/12): equivalent Kotlin app, native navigation and timeline fixture, actual Android device evidence.
- Pin Swift/Xcode/SDK and Kotlin/Gradle/SDK separately after actual toolchain and store requirement verification. Keep native projects independent and avoid shared runtime code until evidence supports it. Only create directories/modules as needed.
- M0 exit: both child lanes produce reproducible builds, focused tests and physical-device performance/accessibility baselines. Common fixture revision and scope documented. If unavailable hardware, account or signing prerequisite, mark BLOCKED and record exact missing evidence; simulator alone cannot pass. Owner approves supported device/OS and dependency choices.

## V1: M1–M5

| Slice | Client gate and upstream dependency | Vertical demo / exit |
|---|---|---|
| Native sessions | M1 #3; Dewee #3228 | Existing entitled user signs in, selects ready workspace, reads real authorized state. PKCE, separate audiences, native secure storage, callback and refresh rotation tests. |
| Durable sync | M1 #3; #3228/#3230 | Cold/warm resume, network interruption, stable cursor/ACK and dedup; revoked account/workspace cannot repopulate cache. |
| Chat | M2 #4; #3230 | Native Super Agent and room/DM streaming, pagination, composer and real cross-client history. Performance compared with M0. |
| Scoped media | M2 #4; #3234 | Explicit picker/camera/audio capture/sharing, scoped upload, scan and authorized download; optional gate. |
| Work center | M3 #5; #3231/#3328/#1440 | One real agent task, actionable inbox, trusted approval, cancel/resolve and result while mobile app suspended/killed. |
| Notifications | M3 #5; #3345 | Per-install APNs/FCM registration, preferences, generic hints and canonical recovery after missing/late pushes. |
| MCP optional | M4 #6; #3232/#3233 | Native form/interaction and isolated HTML app; no credential/native bridge. Unsupported/unsafe disabled; not V1 blocker. |
| Pilot | M5 #7 | Signed builds on actual reference devices; store readiness, release/upgrade/rollback and independent safety review. |

Core M5 requires M0–M3 acceptance; M4 and media may be disabled with an explicit capability matrix. Desktop/web G7 is not a mobile dependency, and mobile M5 does not block G7. Native iOS/Android evidence is independent; a release on only one platform requires owner decision with explicit support claims. No App Store / Play submission, production rollout or new provider accounts from planning.

## V2–V4

M6 #8: standalone onboarding/workspace/agents/permissions/knowledge and integration management, then deeper admin subject to owner-approved scope. M7 #9: remote DevBox and Computer Use, workflows and federation only after owning upstream gates. M8 #10: mobile-native extras only after demand and privacy review. Keep each future slice independently demoable. A remote request never bypasses target broker consent; no phone-wide automation or local agent runtime.

## Contract and release discipline

Use canonical versioned schemas and fixtures, verify provenance/compatibility for installed clients, run denied/revoke/unknown-effect and cross-client tests, record performance for actual workload. Do not add generic privileged proxy or second state engine. Security stop conditions: any unauthorized disclosure/effect, unsafe bridge, stale approval, incompatible schema or unreviewed dependency/signing path. Disable affected feature; no silent downgrade. Re-evaluate after M0 and pilot. [Evidence template](EVIDENCE.md), [release gates](../docs/RELEASE.md).

## Live workspace execution handoff

[Design](../docs/MULTIMODAL-LIVE-WORKSPACE.md) and #14 own this independent lane. #4 typed composer/media, #6 Forms/MCP, #16 native catalog, #15 per-platform live implementation. Use L0 shared provider/transport and consent baseline before L1; L2 commands, L3 vision, L4 group, L5 translation, L6 release. Gateway #3466 owns lifecycle. Split slices after contract review; no duplicate M8 voice work or M5 dependency.
