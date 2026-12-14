# Notification infrastructure

## Authoritative inbox & delivery model

- **Shared Gateway-owned inbox and bounded outbox:** Reuse committed task, approval, and room events via upstream [#3231](https://github.com/nextlevelbuilder/dewee/issues/3231) and [#3345](https://github.com/nextlevelbuilder/dewee/issues/3345) (reusing Work Center `#3328`, Human Interaction `#1440`, and session delivery `#3255`). Do not create a duplicate task or notification engine.
- **Unified recipient policy across APNs, FCM, and Web Push:** Re-verify membership, resource ACL, intended requester, and user preferences (per-event toggles, mute, quiet hours, locale) at **both** enqueue and delivery.
- **Delivery reliability:** Stable delivery IDs, deduplication, bounded retries, invalid-token cleanup (`Unregistered` / `NotRegistered`), and per-tenant fairness. Provider credentials remain strictly server-side.

## Lock-screen privacy & V1 payload rules (non-negotiable)

- **Generic lock-screen preview by default:** Push notifications carry only minimal localized keys (e.g., APNs `alert.loc-key`, generic Android category strings) and an `opaque_event_ref` + `workspace_hint_id`.
- **Forbidden in default push payloads:** Secret values, private agent results, raw message bodies, financial amounts, requester/customer names on locked screens, or authorization tokens.
- **No action buttons on locked push notifications:** Never render direct `Approve` or `Deny` action buttons on lock-screen notifications. Tapping a notification opens the app, enforces app lock/authentication, and fetches the live authoritative approval state before offering any decision control.
- **No iOS Notification Service Extension (NSE) auth fetch in V1:** Avoid credential sharing across extensions and the multi-process refresh-token race (ADR 0003, ADR 0005). If a future opt-in unlocked preview is added post-V1, it requires a separate security review.
- **V4 Widgets & Live Activities:** When introduced in M8, apply OS redaction (`privacySensitive()`) while the device is locked so sensitive task/approval details never appear on lock screens.

## Installation registration, offline logout & PWA coexistence

1. **Scoped installation binding:** Authenticated registration binds `(installation_id, verified_principal, server_origin, authorized_workspace_scope, platform: ios | android | web_push, push_environment: apns_sandbox | apns_production | fcm, push_token, app_bundle_id)`.
2. **Atomic reassignment:** Exactly one active principal binding per installation. Signing into another account on the same device atomically invalidates the prior binding on the server and fences queued sends.
3. **Backup exclusion (Android & iOS):** Exclude `installation_id` and push registration metadata from Android Auto Backup (`allowBackup="false"` / `data_extraction_rules.xml`) and iOS iCloud backup so restoring onto another device never clones an active registration.
4. **Logout & offline logout cleanup:**
   - Online logout unregisters the installation on the server, clears all delivered OS notifications (`removeAllDeliveredNotifications` / `NotificationManager.cancelAll`), and resets badge count to `0`.
   - Offline logout immediately clears delivered OS notifications, resets badge to `0`, invokes `FirebaseMessaging.deleteToken()` on Android to invalidate the local token immediately, and queues a credential-free unregistration reconciliation marker. Because already-delivered pushes cannot be recalled, generic minimal payloads remain mandatory.
5. **Coexistence with Mobile PWA (Web Push):** Because users may install both the Mobile PWA (`chat.dewee.sh`) and Native App on the same phone, the Gateway tracks endpoints by platform (`ios`, `android`, `web_push`) so the user can view registered devices and mute duplicate Web Push delivery in notification settings.

## Allowlisted deep links & canonical recovery

- Only allowlisted internal routes (`room/{id}`, `task/{id}`, `approval/{id}`, `inbox`) with strict ID validation are accepted from push taps or Universal/App Links.
- If the user is signed out or currently viewing a different workspace, hold the parsed `pendingDeepLink` in memory only (short TTL, e.g., 5 minutes), authenticate/verify workspace authority, and then navigate — or show an honest denied/already-resolved state.
- Notification `read/seen` state is strictly separate from resolving the canonical task or approval; cross-client state reconciles via authoritative inbox fetch.
- Missed, delayed, or duplicate pushes and OS process death are expected normal states; opening the app always recovers via inbox catch-up.

## Self-hosted push & physical-device testing

- Self-hosted deployments use BYO APNs/FCM credentials or an approved minimal opaque-token relay (carrying only opaque notification IDs, zero message content) after privacy review.
- **Required physical-device tests (M3):** Foreground, background, and force-killed delivery on real iOS (APNs sandbox + TestFlight production) and Android (FCM + Doze mode); permission opt-out and denial recovery; wrong account / switched workspace; already-resolved or revoked approval; token rotation; provider outage recovery via inbox catch-up.
