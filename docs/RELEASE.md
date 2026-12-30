# Release gates

The listing, questionnaire answers, screenshot plan, release build commands and the checklist of owner steps are in
[Store files](store/README.md). The manual `Release candidate` workflow builds unsigned release files; it never signs,
uploads or submits.

## iOS 1.0 only · [#29](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/29)

Before the full M5 pilot, apply the iOS portions of OG-0, OG-1 (Cloud OAuth and verified callback) and OG-2. Do not require Android, self-hosted, APNs or M3 for this smaller build.

- [#33](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/33) Validate [Apple guidelines](https://developer.apple.com/app-store/review/guidelines/) against actual entitlements, including individual subscriptions. Existing login alone does not establish an IAP exemption. Check 3.1, 4.2, 4.8 and 5.1. Ensure SSO cannot create accounts. Explain recipients and obtain permission before sending personal data to third-party AI. Verify refusal and provider changes.
- Supply an isolated live reviewer workspace, safe sample jobs and exact recovery instructions. Provide access privately through App Store Connect. Check supported SDK, signing, labels, privacy manifest, URLs, screenshots and metadata against the actual binary.
- [#34](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/34) With authorization, run internal TestFlight on two named physical iOS devices. Verify access isolation, expiry, accessibility, termination, recovery, server compatibility and rollback. Require independent architecture and security review, zero unresolved Critical/High issues and explicit owner submission approval.
- Choose [manual release](https://developer.apple.com/help/app-store-connect/manage-your-apps-availability/select-an-app-store-version-release-option/). Keep release/ios-1.0 fixes separate from main. Preserve reviewed behavior, resubmit changed binaries and obtain separate owner approval before publishing.

Mobile releases independently of Web/PWA + Desktop G7 (ADR 0004, MD03).

## V1 M5 scope & optional gates

- **Core V1 M5 requires:** M0 (foundations + physical-device baselines), M1 (native auth + sync core), M2a (real Super Agent & existing sessions chat), and M3 (Work Center tasks, trusted approvals, and APNs/FCM push).
- **Independently gated (do not block V1 M5):** M2b (Native Rooms/DM if `#3230` lags), M2c (Scoped Media if `#3234` or media security gates lag), and M4 (Isolated MCP Forms/Apps). Disabled capabilities must be honestly reflected via `CapabilityMap` and disclosed in the support matrix.
- **V2–V4 (M6–M8):** Deferred to subsequent release gates after V1 pilot evidence and owner approval.

## Store compliance & Owner Gate OG-2 checks

Verify current Apple App Store Review Guidelines and Google Play policies at M0 and again before M5 submission (no store approval guarantee):

1. **Ownership & signing:** Owner-controlled Bundle ID / Application ID, Apple Developer & Google Play accounts, protected CI signing secrets, zero secrets in repo.
2. **Native value (App Store 4.2):** Demonstrate clear native mobile value in V1 (push-to-live-approval workflow, native Face ID / BiometricPrompt confirmation, native incremental Markdown chat & composer, adaptive iPad/tablet split view, Keychain/Keystore isolation).
3. **Billing & entitlement (App Store 3.1.1):** V1 keeps workspace plan/usage views **read-only** (spend caps, which only limit spending, can be changed by owners and admins) with no in-app links to external web checkout or Router top-up unless explicitly reviewed for regional external-link entitlements.
4. **Account deletion (App Store 5.1.1(v) & Google Play):**
   - **V1 (M5):** Restricts sign-in to existing entitled accounts (no in-app account creation) so account creation is not exposed prematurely; confirm reviewer guidance and provide demo test credentials.
   - **V2 (M6 — Hard Blocker):** Opening in-app signup/account creation **mandates** an in-app account deletion flow before M6 release.
5. **Privacy & permissions:** Keep `ios/Dewee/Resources/PrivacyInfo.xcprivacy` and the drafted [store answers](store/answers.md) true for the shipped binary, add permission purpose strings only for enabled capabilities, and keep diagnostics opt-in and redacted.

## CI, verification & rollback discipline

- Separate iOS and Android CI pipelines (build, unit/conformance tests, lint, dependency/license/SBOM verification, contract provenance check).
- Independent iOS and Android physical-device evidence in [EVIDENCE.md](../plans/EVIDENCE.md). A single-platform pilot release if the other platform is blocked requires an explicit owner decision and truthful platform support matrix.
- Required physical-device M5 sign-off: real auth (Cloud + Self-hosted), chat & streaming after app kill, task/inbox/approval/revoke, push delivery & outage recovery, optional media if enabled, performance & accessibility baselines, upgrade/migration test, and server-side kill-switch (`minSupportedClientVersion` + feature flags) without relying on immediate store update propagation.
- Independent security & architecture review with zero unresolved Critical/High findings and explicit owner go/no-go. TestFlight / Google Play Internal/Closed testing only with authorized accounts. No signing setup, store submission, or production rollout from planning.
