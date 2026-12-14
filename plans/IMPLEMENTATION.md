# Implementation handoff

**First iOS submission** · Follow [the early path](ROADMAP.md) for [#29](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/29). Start #30 and #33 in parallel. Follow #30 with #31 and #32, then join both tracks at #34. Reuse the implementations below. Keep Android independent and preserve full M5 evidence requirements.

2026-12-01 (hardened 2026-12-05) | Proposed execution plan; no automatic implementation dispatch or release approval. [Epic #1](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/1), [roadmap](ROADMAP.md), [screen map](../docs/SCREEN-MAP.md), [evidence ledger](EVIDENCE.md). Start from [decisions](../DECISIONS.md), [PRD](../docs/PRD.md), [architecture](../docs/ARCHITECTURE.md), [auth & sync](../docs/AUTH-SYNC.md), [security](../docs/SECURITY.md), and [UX/AX standards](../docs/UX-AX-STANDARDS.md).

## Ownership and parallel execution

| Lane | Owns | Does not own |
|---|---|---|
| **iOS** | Native Swift, SwiftUI/UIKit, Keychain (`ThisDeviceOnly`), `SessionScope`, APNs, Instruments/MetricKit device evidence | Android implementation, server-side policy |
| **Android** | Native Kotlin, Compose/Views, Keystore+Tink DataStore, `SessionScope`, FCM, Macrobenchmark/Perfetto device evidence | iOS implementation, server-side policy |
| **Joint mobile** | `shared/tokens/dewee-tokens.json`, EN/VI glossary, pinned `contracts/` codegen, golden conformance suite, synthetic 10k/stream fixtures, CI workflows, parity matrix | Shared business backend or premature FFI |
| **Dewee Gateway** | Canonical identity/session (`#3228`), rooms (`#3230`), tasks/approvals (`#3231`), push delivery (`#3345`), schemas | Mobile native UI |
| **Desktop / Web** | Shared React core and G0–G7 release in `dewee-desktop-app` | Mobile native UI or mobile release gates |

One issue/worktree per implementation slice; fresh independent review (never self-review in implementing context); no duplicate ownership. Measure accepted slices and physical-device throughput rather than calendar promises. Re-scout upstream source and issue status before each integration. Release evidence remains `NOT TESTED` until executed.

## Owner Gate schedule (MD14)

| Owner Gate | Lock before | Required owner decisions |
|---|---|---|
| **OG-0 (Foundation)** | Opening M0 code | Minimum OS baseline (**approved: iOS 17+ / Android API 26+**); exact 4 named reference physical devices (2 iOS, 2 Android) + test runner ownership; core dependency/license allowlist; Bundle ID & Application ID; iOS macOS CI + Android Linux CI setup |
| **OG-1 (Auth & Push)** | Completing M1 / starting M3 | Separate iOS & Android OAuth Client IDs; AASA/`assetlinks.json` host domain; self-hosted RFC 8252 fallback policy; staging Apple Developer (APNs) & Firebase (FCM) projects |
| **OG-2 (Pilot & Store)** | Opening M5 pilot | Protected CI signing & store accounts; V1 read-only billing policy (no external checkout CTA); `PrivacyInfo.xcprivacy` & Play Data Safety; reviewer test accounts; single-platform vs dual-platform pilot go/no-go |

## M0: independently runnable native foundations (`#2`, `#11`, `#12`)

- **DoR:** OG-0 locked; fixture envelope agreed with Gateway `#3227` and `dewee-desktop-app`.
- **Provisional slices (6 slices):**
  1. `M0-Joint-1` (`#2`): Finalize `shared/tokens/dewee-tokens.json`, EN/VI glossary, `tests/benchmarks/fixtures/` (10k messages + 40 tok/s stream corpus), and `tests/conformance/` (golden envelope + unknown optional/security field cases).
  2. `M0-Joint-2` (`#2`): Separate CI workflows (`.github/workflows/ios.yml`, `android.yml`, `contracts-check.yml`) with lint, build, golden conformance, SBOM/license audit, and secret scan. `contracts-check.yml` (golden conformance and secret scan) lands first; `ios.yml`, `android.yml` and the SBOM/license audit of each platform's dependencies land with the platform bootstrap PRs (iOS `#11`, Android `#12`), because there are no platform dependencies to audit before then.
  3. `M0-iOS-1` (`#11`): Swift/SwiftUI app scaffold following symmetric layering (ADR 0005), 4-tab phone + iPad split shell, Giấy/Đèn dầu themes, EN/VI, Dynamic Type up to 200%, Keychain & ATS hardening defaults.
  4. `M0-iOS-2` (`#11`): Off-main block-level Markdown/code renderer, 10k timeline + coalesced stream workload, VoiceOver & Vietnamese IME verification, physical iPhone/iPad Instruments/MetricKit baseline.
  5. `M0-Android-1` (`#12`): Kotlin/Compose app scaffold following symmetric layering (ADR 0005), 4-tab phone + `WindowSizeClass` tablet shell, Giấy/Đèn dầu themes, EN/VI, 200% font scale, `allowBackup="false"`, `network_security_config`.
  6. `M0-Android-2` (`#12`): Off-main block-level Markdown/code renderer, 10k timeline + coalesced stream workload, TalkBack & Vietnamese IME verification, physical low/mid & high Android Macrobenchmark/Perfetto baseline.
- **DoD:** Both child gates `#11` and `#12` produce reproducible release builds, 100% golden conformance pass, and real physical-device baseline reports recorded in [EVIDENCE.md](EVIDENCE.md) (simulator alone cannot pass). If hardware or signing is missing, mark `BLOCKED` with exact missing prerequisites.

## V1: M1–M5 vertical slices

| Gate & Slice | Issue & upstream | Provisional slices | Vertical demo & required negative tests |
|---|---|---|---|
| **M1** Auth, Isolation & Sync Core | `#3`; Dewee `#3228` | 5–7 | Cloud & Self-hosted HTTPS discovery (incl. QR, version gate, MDM CA guidance), OS OIDC PKCE, single-flight `TokenRefresher`, `SessionScope`/`sessionGeneration` switch & offline logout, `CapabilityMap` bootstrap, trace headers. **Negative:** wrong `iss`/`aud`/`state`/`nonce`; 5 concurrent `401`s trigger 1 refresh; mid-flight switch drops stale responses; invalid TLS cert refused; offline logout purges local state honestly. |
| **M2a** Super Agent & Existing Sessions | `#4`; Gateway existing + `#3228` | 4–6 | Real Super Agent & existing sessions chat, block-level Markdown/code streaming, Stop button, Jump-to-latest, composer + Outbox (`Draft → Pending → Confirmed / Unknown / Rejected`), cross-client history & trace check. **Negative:** drop network pre-ACK → reconcile without duplicate send; OS kill mid-stream → canonical recovery; jank/RAM checked against M0 baseline. |
| **M2b** Native Rooms/DM | `#4`; Dewee `#3230` | 4–6 | Native rooms/DM, threads, room creation, monotonic read cursors, subscribe-before-catchup watermark handoff. **Negative:** removed member loses history/live immediately; expired cursor falls back cleanly to snapshot. (Promotion decision for encrypted SQLite evaluated at M2a→M2b boundary per MD09 / ADR 0005.) |
| **M2c** Scoped Media & Share (Optional) | `#4`; Dewee `#3234` | 3–5 | Explicit OS permissions, voice capture, destination/scope review, background upload (`URLSession` background / `WorkManager`), scan/quarantine states, iOS Share Extension protected App Group handoff to Main App. **Negative:** denied permissions degrade safely; quarantined file blocked; extension never calls refresh. |
| **M3** Work Center, Approvals & Push | `#5`; `#3231`, `#3328`, `#1440`, `#3345` | 6–8 | Actionable Inbox, Tasks, trusted native Approval UI (with optional local step-up biometrics/passcode), agent self-check result acceptance, APNs/FCM per-install registration, quiet preferences, generic lock-screen hints (no lock-screen Approve/Deny), allowlisted deep links, PWA coexistence. **Negative:** delegate task → force-kill app → generic push → auth + live approval; already-resolved approval blocks duplicate action; push outage recovers via inbox; wrong account/workspace denied. |
| **M4** Isolated MCP (Optional) | `#6`; `#3232`, `#3233` | 4–6 | Native MCP Forms/MRTR, isolated WebView Apps (non-persistent profile, strict CSP, typed bridge), permission-diff install review. **Negative:** cross-origin nav/secret access/native IPC blocked; unsafe capability disabled without blocking M5. |
| **M5** Signed V1 Pilot | `#7`; M0–M3 + OG-2 | 4–6 | Signed TestFlight & Play Internal/Closed builds on reference devices; store compliance (native value 4.2, read-only billing 3.1.1, Privacy Manifest / Data Safety), upgrade/rollback & server kill-switch (`minSupportedClientVersion`), independent security review (0 Critical/High), owner go/no-go. |

Core M5 requires **M0 + M1 + M2a + M3**; **M2b, M2c, and M4** are independently gated and may stay disabled with a truthful `CapabilityMap` and support matrix. Desktop/web G7 and Mobile M5 do not block each other.

## V2–V4 (M6–M8)

- **M6 (`#8`, V2 Standalone):** Full account signup, workspace creation/join, Setup Concierge (`#3229`), Knowledge/AgentWiki, member & agent administration, read-only usage/budget, and **mandatory in-app account deletion** (App Store 5.1.1(v) / Google Play).
- **M7 (`#9`, V3 Remote Ops & Federation):** Remote DevBox sessions, Computer Use monitoring with high-priority Emergency Stop (never bypassing target broker consent; zero phone automation), workflows, and partner shared rooms (`#3235/#3236/#3258/#3259`).
- **M8 (`#10`, V4 Native Extras):** Live Activities / Ongoing Notifications (lock-screen redacted), WidgetKit / Glance widgets, App Intents / Shortcuts (realtime voice moved to the #15 live lanes) — only after measured demand and privacy review.

## Contract & security stop conditions

Use pinned generated schemas/fixtures (`contracts/manifest.json`), verify compatibility for installed versions, run negative security and cross-client continuity tests, and record Gateway Trace correlation. **Immediate stop/disable triggers:** any cross-tenant disclosure, stale approval execution, multi-process refresh replay bug, unsafe WebView bridge, incompatible unreviewed schema, or unvetted dependency/signing path. Disable the affected feature via capability gate; never silently downgrade security. See [evidence template](EVIDENCE.md) and [release gates](../docs/RELEASE.md).

## Live workspace execution handoff

[Design](../docs/MULTIMODAL-LIVE-WORKSPACE.md) and #14 own this independent lane. #4 typed composer/media, #6 Forms/MCP, #16 native catalog, #15 per-platform live implementation. Use L0 shared provider/transport and consent baseline before L1; L2 commands, L3 vision, L4 group, L5 translation, L6 release. Gateway #3466 owns lifecycle. Split slices after contract review; no duplicate M8 voice work or M5 dependency.

## Adaptive Intelligence handoff

[Design](../docs/ADAPTIVE-INTELLIGENCE.md), #26. Recheck active owners/branches; one journey, baseline, minimal integration, matched eval, independent review, per-consumer activation/rollback. #4/#21 retain timeline/composer, #27 suggestions, #9 remote execution. Reuse catalog and existing task/authority. No MVP dependency expansion or automatic implementation.
