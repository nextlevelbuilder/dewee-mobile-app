# Mobile bootstrap plan

Status: proposed, 2026-12-14. Planning only; no app code, signing, store submission or
production change. This plan sequences existing milestones ([roadmap](../ROADMAP.md),
[implementation handoff](../IMPLEMENTATION.md), [evidence](../EVIDENCE.md)) against what the
Dewee backend actually exposes today. It does not replace those documents or their gates.

## Backend reality (checked 2026-12-14 against `nextlevelbuilder/dewee` `dev`)

Native clients talk to the CCP client relay `/api/client/v1` (served by `apps/dewee-app`),
the same relay Dewee Desktop and chat web use. The Gateway stays the authority behind it.

| Capability | State | Source / issue |
|---|---|---|
| Sign-in `auth/{exchange,refresh,revoke}`, opaque 15-min access + rotating 30-day refresh, replay revokes the family | Exists for desktop (loopback PKCE) and web BFF only; **no mobile client**, `dewee://` not accepted; behind `first_party_clients` (default off) | dewee#3228, **dewee#4256 (new)** |
| Chat SSE `workspaces/{id}/chat/stream`, `history`, `abort`, run status | Exists; run status and detached runs dark | dewee#3228 |
| Sessions list, agents | Partial: own app chats only; Super Agent bootstrap only in CCP | dewee#3228 |
| Approvals, interactions, tasks (with `Idempotency-Key`) | Partial: `first_party_clients_work`, poll only, no unified inbox or live stream | dewee#1440, #3231, #3328, #4213 |
| Push device registration (APNs/FCM) and hints | Missing | dewee#3345 |
| Feature flags / capabilities | Partial: read via `/meta`, `/workspaces/{id}/capabilities`; no toggle or task stop on relay | dewee#3451, **dewee#4261 (new)** |
| Pause all / resume | Gateway and CCP only, no relay route | dewee#4197 |
| Usage, quota, caps | Exists, dark (`first_party_clients_usage`) | dewee#4194 |
| Media upload | Partial, dark (`DEWEE_CLIENT_ATTACHMENTS_ENABLED`) | dewee#3234 |
| Rooms / DM | Missing on relay | dewee#3230, #3231, epic #3829 |
| MCP Apps / forms | Missing | dewee#3232, #3233, #3818 |
| Account deletion | Missing (only optimization-data erasure) | **dewee#4259 (new)**, #2908 |
| Published relay schema and fixtures | Missing (Gateway OpenAPI exists, relay has none) | **dewee#4257 (new)** |
| `traceparent` | Missing (`X-Request-Id` only) | **dewee#4258 (new)** |

## Phase 0: bootstrap (M0 + OG-0, issues #2, #11, #12, #30)

**Stack decision.** Native Swift/SwiftUI (UIKit where needed) and Kotlin/Jetpack Compose,
implemented independently (MD02, MD06, ADR 0001). Reasons: the spec forbids a hybrid main UI
and shared React UI; the hard parts are platform-native (Keychain/Keystore, ASWebAuthenticationSession
/ Custom Tabs, APNs/FCM, background execution, VoiceOver/TalkBack, Vietnamese IME); sibling
repos do not offer reusable mobile code: Desktop is Tauri + TypeScript (its value to mobile is
the auth/refresh/SSE behaviour, not code), dewee-web is the Astro/Workers marketing and admin
surface, dewee-webchat is an embeddable widget with a visitor token. No KMP or Rust FFI until
parity defects or performance evidence justify it. Minimum OS iOS 17, Android API 26 (approved).

Proposed concrete choices (owner confirms at OG-0): Xcode project + Swift Package modules,
`URLSession` with an SSE parser, Swift Concurrency; Gradle version catalog, OkHttp SSE,
Kotlin coroutines/Flow; contract codegen from the published relay OpenAPI (swift-openapi-generator,
openapi-generator Kotlin) pinned by digest in `contracts/manifest.json`.

**Scope**
- Repo layout per [architecture](../../docs/ARCHITECTURE.md): `ios/`, `android/`, `contracts/`,
  `tests/conformance/`, `tests/benchmarks/`; design tokens already in `shared/tokens/`.
- CI: `.github/workflows/ios.yml` (macOS runner, build + unit + XCUITest on simulator),
  `android.yml` (build, lint, unit, instrumented on emulator), `contracts-check.yml` (schema
  digest, golden fixtures), secret scan, SBOM/license audit. Unsigned debug builds only; signing
  stays OG-2.
- Auth skeleton: system browser PKCE, tokens in Keychain/Keystore, single-flight refresh,
  revoke on sign-out, `SessionScope` per account/workspace. Runs against staging only once
  dewee#4256 lands; before that, exercise it against recorded fixtures.
- Gateway connection: staging relay base URL from build config, `/meta` and capabilities
  bootstrap, `X-Request-Id` on every call, typed error envelope with copyable request id.
- Shell: 4 tabs (Chats, Inbox, Tasks, More), tablet split, EN/VI, Dynamic Type/font scale 200%.

**Dewee dependencies:** dewee#4256 (mobile OAuth client), dewee#4257 (relay schema), staging
flags `first_party_clients*` enabled for a test workspace.

**Done when:** both platforms build reproducibly in CI from a clean checkout; golden
conformance passes; the owner's physical iPhone (and the Android emulator until Android
starts) signs in to staging, list workspaces
and read capabilities; refresh replay and revoke fail closed; baselines recorded in
[EVIDENCE.md](../EVIDENCE.md).

**Risks:** dewee#4256 not prioritised blocks real sign-in (mitigation: fixture-driven auth until
then, raise with owner); a single reference device limits performance evidence; no published schema forces hand-written
models that drift (mitigation: block M1 on dewee#4257); physical device availability.

## Phase 1: MVP, Super Agent chat for existing Cloud users (M1 + M2a, #3, #4, #30–#32)

**Scope:** workspace discovery, Super Agent and existing sessions, streaming chat with Markdown,
stop, drafts per session, attachments where the flag allows, recovery after app termination
(re-attach via history and run status), honest offline and revoked states.

**Dewee dependencies:** OG-1 (OAuth clients, AASA and `assetlinks.json`) via dewee#4256; exists: chat stream/history/abort, sessions, agents. Needed: Super Agent
bootstrap on the relay and session run status out of dark (dewee#3228), relay schema (dewee#4257),
`traceparent` (dewee#4258) for trace parity.

**Done when:** a user starts a chat on the phone, continues it on Desktop/web and back with the
same history; termination mid-stream recovers without duplicate sends; wrong-tenant and revoked
tests pass; time to first useful result recorded.

**Risks:** run status/detached runs stay dark; SSE over mobile networks (backgrounding drops the
stream; rely on server-side jobs and re-attach, MD08).

## Phase 2: iOS 1.0 submission readiness (#29, #33, #34)

**Scope:** reviewer workspace, privacy manifest, billing policy (read-only, no external checkout
CTA), account deletion entry point, TestFlight and release checklist ([release](../../docs/RELEASE.md)).

**Dewee dependencies:** in-app account deletion dewee#4259 is required before submission
(owner decision); the app calls it through the client relay.

**Done when:** internal TestFlight build passes independent review; submission and publication
are separate owner decisions. Android follows iOS 1.0 (owner decision).

**Risks:** App Review rejection on deletion or billing; reviewer account provisioning.

## Phase 3: approvals, inbox and push (M3, #5)

**Scope:** unified inbox, approval decisions with live state and device authentication, push
that opens the app to the decision (no lock-screen approve, MD08), Pause all / Resume and
today's spend.

**Dewee dependencies:** exists (dark): approvals, interactions, tasks, usage. Missing: device
registration and hints dewee#3345, unified inbox/live updates and tasks/approvals dewee#1440/#3231/#3328/#4213, pause relay
route dewee#4197.

**Done when:** a pending approval reaches the device, opens to the live decision, resolves once
(idempotent), and a stale or already-resolved approval is refused with a plain reason; missed
push is recovered from the inbox.

**Risks:** push provider setup (OG-1: APNs/FCM staging keys); notification fatigue metrics.

## Phase 4: pilot (M5, #7)

Core V1 pilot on reference devices once M0–M3 pass with OG-2 (signing, store accounts,
privacy/data safety) and an independent security review. Kill switch and rollback verified.

**Dewee dependencies:** everything in Phases 0–3 shipped to staging. **Risks:** single
reference device hides performance outliers; pilot feedback may reopen Phase 1 scope.

## Later phases (independently gated, do not block the pilot)

Risk common to all later phases: each depends on Gateway work that is not yet built, so a
phase starts only when its Dewee issues ship to staging.

| Phase | Scope | Dewee dependencies | Done when |
|---|---|---|---|
| M2b Rooms/DM | native rooms, threads, read cursors | dewee#3230, #3231, #3829 (missing) | cross-client room continuity on both platforms |
| M2c Media / share extension | scoped media, share sheet handoff | dewee#3234 (partial, dark) | upload/download with private lifecycle |
| M4 MCP Apps/forms | isolated WebView, typed bridge | dewee#3232, #3233, #3818 (missing) | bridge-denial tests pass |
| M6 Standalone (V2) | sign-up, workspace create/join, admin, account deletion | dewee#3229, #4259 | store-compliant self-serve account lifecycle |
| M7 Remote ops (V3) | DevBox, Computer Use monitoring, emergency stop | dewee#3235/#3236/#3258/#3259 | stop works without bypassing broker consent |
| M8 Native extras (V4) | Live Activities, widgets, App Intents | none new | measured demand and privacy review |
| Live workspace L0–L6 ([design](../../docs/MULTIMODAL-LIVE-WORKSPACE.md)) | voice, camera/screen, group, translation | dewee#3463/#3455/#3465/#3466 | per-capability real-device evidence |
| Adaptive intelligence ([design](../../docs/ADAPTIVE-INTELLIGENCE.md)) | protected composer, suggestions, execution targets | dewee#3906–#3910 | per-consumer opt-in evidence |

## Parity

Every phase states API, CLI/MCP, CCP/RGD and trace parity. The app adds no business rule: each
capability above must already exist (or be filed) on the Gateway with CLI and MCP equivalents.

## Owner decisions (2026-12-14)

1. **Feature flags are ON by default** for mobile staging and for live/AI capabilities, per
   AGENTS.md. Planning asks Gateway to default `first_party_clients*` ON on staging; a flag
   being ON does not replace per-user consent for new processors or media capture.
2. **Review is not approval.** Knowledge/memory candidate review follows the rule that
   approval stays only where harm leaves the workspace.
3. **iOS 1.0 waits for dewee#4259** (in-app account deletion); a web link is not enough. The
   issue had no owner, so a dedicated session is implementing it in `nextlevelbuilder/dewee`.
4. **Redirect: Universal Links (iOS) and verified App Links (Android)** on the hosted SSO
   domain, as filed in dewee#4256. Reason: the OS verifies domain ownership, so another app
   cannot claim the callback, unlike a custom scheme; PKCE stays mandatory. For Dewee Cloud a custom scheme is
   rejected; self-hosted installs may still use a custom scheme with PKCE per RFC 8252
   ([auth](../../docs/AUTH-SYNC.md)).
5. **CI and devices.** The repo is public, so GitHub-hosted macOS and Linux runners are free
   for it; CI builds and tests on simulators and emulators. Physical-device evidence uses the
   owner's single device and M1 MacBook before any store submission. The four-device
   reference set (MD12, MD14, OG-0) stays the target for the full program; iOS 1.0 is an
   explicit exception that uses that one device; the others are recorded as
   `BLOCKED` limits in [EVIDENCE.md](../EVIDENCE.md), not faked.
6. **iOS first.** Android follows after iOS 1.0; its lane stays independent and does not gate
   iOS.

## Remaining open questions

- Which hosted domain serves `apple-app-site-association` and `assetlinks.json` (SSO domain or
  `dewee.sh`)? Decided in dewee#4256.
- Which physical device model is the reference device (records iPhone model and iOS version)?
