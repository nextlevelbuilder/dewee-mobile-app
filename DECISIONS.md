# Decisions

2026-12-01 | Approved product direction; engineering details below are baselines/candidates, not release approval.

| ID | Decision |
|---|---|
| MD01 | Separate public Apache-2.0 repo with both iOS and Android |
| MD02 | Native Swift/SwiftUI/UIKit, Kotlin/Compose/Views; no hybrid main UI |
| MD03 | Parallel development; independent mobile release gates, no blocker for desktop/web G7 |
| MD04 | Progressive parity: V1 command center, V2 standalone, V3 advanced operations, V4 native enhancements |
| MD05 | Gateway sole business authority; share versioned schemas/fixtures/design specs, not React UI |
| MD06 | Independent native client logic; Rust/KMP only after measured benefit and review |
| MD07 | First-party native OIDC code + PKCE, separate mobile session audience, OS secure storage |
| MD08 | Durable server jobs and inbox; APNs/FCM/Web Push best-effort hints |
| MD09 | Memory-first cache; scoped encrypted SQLite only after validation |
| MD10 | Isolated WebViews only for gated HTML capabilities; native trusted UI |
| MD11 | Remote Computer Use through Gateway and trusted target broker; no phone-wide automation |
| MD12 | Proposed physical-device performance/accessibility budgets, calibrate M0 |
| MD13 | V2–V4 require evidence, owner scope and owning gates |
| MD14 | Owner gates: supported OS, dependencies, store accounts/IDs, signing, billing, region/privacy, release |

Measure accepted work, time to useful result, approval resolution and recovery, not message volume. Revisit with evidence. [ADR register](docs/adr/README.md), [roadmap](plans/ROADMAP.md).

## MD15–MD17: owner-approved live workspace (2026-12-03)

| ID | Decision |
|---|---|
| MD15 | C: native multimodal live workspace, typed @ / # $, multimedia, voice control, camera/screen, group rooms and translation; shared schemas, independent gates |
| MD16 | D3: adaptive listener/on-demand/proactive/moderator, scoped track consent and human priority |
| MD17 | E3: configurable data-kind/participant lifecycle, review and promote via canonical stores; default no raw recording |

[ADR 0005](docs/adr/0005-multimodal-live-workspace.md), [design](docs/MULTIMODAL-LIVE-WORKSPACE.md). L0 validates candidates, no dependency approval. M5 unaffected.
