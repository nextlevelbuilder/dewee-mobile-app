# Release gates

Mobile releases independently of Web/PWA + Desktop G7 (ADR 0004, MD03).

## V1 M5 scope & optional gates

- **Core V1 M5 requires:** M0 (foundations + physical-device baselines), M1 (native auth + sync core), M2a (real Super Agent & existing sessions chat), and M3 (Work Center tasks, trusted approvals, and APNs/FCM push).
- **Independently gated (do not block V1 M5):** M2b (Native Rooms/DM if `#3230` lags), M2c (Scoped Media if `#3234` or media security gates lag), and M4 (Isolated MCP Forms/Apps). Disabled capabilities must be honestly reflected via `CapabilityMap` and disclosed in the support matrix.
- **V2–V4 (M6–M8):** Deferred to subsequent release gates after V1 pilot evidence and owner approval.

## Store compliance & Owner Gate OG-2 checks

Verify current Apple App Store Review Guidelines and Google Play policies at M0 and again before M5 submission (no store approval guarantee):

1. **Ownership & signing:** Owner-controlled Bundle ID / Application ID, Apple Developer & Google Play accounts, protected CI signing secrets, zero secrets in repo.
2. **Native value (App Store 4.2):** Demonstrate clear native mobile value in V1 (push-to-live-approval workflow, native Face ID / BiometricPrompt confirmation, native incremental Markdown chat & composer, adaptive iPad/tablet split view, Keychain/Keystore isolation).
3. **Billing & entitlement (App Store 3.1.1):** V1 keeps workspace plan/usage views **read-only** with no in-app links to external web checkout or Router top-up unless explicitly reviewed for regional external-link entitlements.
4. **Account deletion (App Store 5.1.1(v) & Google Play):**
   - **V1 (M5):** Restricts sign-in to existing entitled accounts (no in-app account creation) so account creation is not exposed prematurely; confirm reviewer guidance and provide demo test credentials.
   - **V2 (M6 — Hard Blocker):** Opening in-app signup/account creation **mandates** an in-app account deletion flow before M6 release.
5. **Privacy & permissions:** Complete Apple `PrivacyInfo.xcprivacy` (Privacy Manifest), Google Play Data Safety form, explicit permission purpose strings (only for enabled capabilities), and opt-in redacted diagnostics.

## CI, verification & rollback discipline

- Separate iOS and Android CI pipelines (build, unit/conformance tests, lint, dependency/license/SBOM verification, contract provenance check).
- Independent iOS and Android physical-device evidence in [EVIDENCE.md](../plans/EVIDENCE.md). A single-platform pilot release if the other platform is blocked requires an explicit owner decision and truthful platform support matrix.
- Required physical-device M5 sign-off: real auth (Cloud + Self-hosted), chat & streaming after app kill, task/inbox/approval/revoke, push delivery & outage recovery, optional media if enabled, performance & accessibility baselines, upgrade/migration test, and server-side kill-switch (`minSupportedClientVersion` + feature flags) without relying on immediate store update propagation.
- Independent security & architecture review with zero unresolved Critical/High findings and explicit owner go/no-go. TestFlight / Google Play Internal/Closed testing only with authorized accounts. No signing setup, store submission, or production rollout from planning.
