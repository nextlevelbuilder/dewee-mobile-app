# Product requirements

**iOS 1.0 subset** · [#29](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/29) precedes the full V1 journey below. Existing Cloud login → ready workspace → two independent Super Agent text sessions → leave and recover results. Offer support, privacy, account switching and logout. For no ready workspace, offer retry, switch or support. Exclude signup, automatic provisioning, trials, purchase prompts, self-hosted endpoints, unimplemented tabs and actions requiring unsupported approval.

Coordinate humans and agents from a phone or tablet, progressively becoming a standalone workspace. V1 serves existing entitled accounts with a ready workspace (Cloud or Self-hosted); no desktop needs to be running. V2 adds complete signup, workspace create/join, Setup Concierge, workspace administration, and mandatory in-app account deletion. Semantic parity, platform-idiomatic UX.

| Requirement | Gate | Outcome |
|---|---|---|
| MR01 | M0 | Native phone/tablet shell (4-tab V1 baseline), accessible Giấy/Đèn dầu theme (`dewee-tokens.json`), English/Vietnamese, physical-device baseline on 4 reference devices |
| MR02 | M1 | Verified Cloud/Self-hosted discovery & OIDC login, workspace/server switch, session-generation fencing, revoke/offline logout, capability negotiation, and scoped sync core |
| MR03a | M2a | Super Agent & existing sessions chat, block-level incremental Markdown/code streaming, pagination, composer (+ Voice-to-Draft & zero-state quick prompts), durable ACK, and unknown-effect reconciliation |
| MR03b | M2b | Native Rooms/DM, threads, room creation, monotonic read cursors, and subscribe-before-catchup sync (tracked on `#3230`) |
| MR04 | M2c (optional) | Camera/files/share sheet/voice messages, explicit OS permissions, destination review, background-resilient upload, and scan/quarantine media gate (`#3234`) |
| MR05 | M3 | Agent delegation, task progress/results/cancel, Zero-Inbox actionable queue (with triage & Quick-Reason rework), trusted native approvals (anti-mis-tap + optional local step-up biometrics), and agent self-check result acceptance (`v1 → v2` diff) |
| MR06 | M3 | APNs/FCM per-install registration, quiet preferences, mute/quiet hours, generic lock-screen hints (no lock-screen Approve/Deny), allowlisted deep links, PWA coexistence, and missed-push recovery |
| MR07 | M4 (optional) | Native MCP Forms/MRTR, isolated WebView Apps, portable package permission-diff review; independently gated (lives in `More` until `capabilities.apps == on`) |
| MR08 | M5 | Signed V1 pilot on physical reference devices; performance, accessibility, security, store compliance (native value, billing kept read-only, privacy manifest; spend caps only limit spending and nothing is sold), and rollback gates |
| MR09 | M6 | Signup/create/join, Setup Concierge (`#3229`), agents, members, permissions, integrations, knowledge/memory/vault, usage/budget with no purchase or top-up (owners and admins may change spend caps, which only limit spending; nothing is sold), and **mandatory in-app account deletion** |
| MR10 | M7 | Remote DevBox/Computer Use (high-priority Emergency Stop), scheduling/workflows/analytics/federation shared rooms as upstream gates land |
| MR11 | M8 | Evidence-led Live Activities (with lock-screen redaction), Widgets, App Intents/Shortcuts, wearables; realtime voice moves to the independent #15 live lanes (MD15) |
| MR12 | All | Cross-client continuity, canonical generated contracts, Gateway Trace correlation (`X-Request-Id`/`traceparent`), and explicit unsupported capability gating |

**V1 core journey:** sign in to Cloud or verified Self-hosted server with an existing ready workspace → chat/delegate to Super Agent → leave or force-kill app → receive generic push hint → authenticate and fetch live approval → decide via trusted native UI → review agent self-checks and accept result → resume on Desktop/Web. Unready users receive a verified setup/support path; no fake onboarding or V1 account creation.

V1 ships 4 bottom tabs: **Chats**, **Inbox**, **Tasks**, **More**. Inbox prioritizes blockers. Tablet split navigation, native back, safe areas, keyboard, accessible font scale up to 200%, and `>= 44 pt / 48 dp` hit targets. Do not copy desktop/CCP layout. Gate optional media and MCP independently. Measure accepted task, approval resolution, recovery, and retention. See [UX/AX standards](UX-AX-STANDARDS.md) and [screen map](SCREEN-MAP.md).

## Approved multimodal expansion (MD15–MD17)

See [native live design](MULTIMODAL-LIVE-WORKSPACE.md), #14/#15/#16. MR03/MR04 gain typed @ / # $ references and multimodal assets under #4. MR07 retains MCP and gains independent native A2UI #16. MR11 realtime scope is owned by #15 L0–L6, not an M8 duplicate. Live voice/control/camera/screen/group/translation, adaptive roles and E3 knowledge review are target features, not claims; M5 independent.

## Post-MVP adaptive intelligence outcomes

[Design](ADAPTIVE-INTELLIGENCE.md) and #26: protected composer and semantic reading continuity, optional 0–3 contextual suggestions, intelligent approved widget selection, eligible execution profiles, safe remote execution, verified results and privacy-aware learning. Existing MVP scope and ownership unchanged; no claims of implementation.
