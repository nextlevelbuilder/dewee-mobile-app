# Security architecture

Design baseline, not a security certification. Dewee Gateway is authoritative. Model outputs, push payloads, HTML, media, deep links, plugins, and guest execution are untrusted data.

## Threat matrix & mandatory controls

| Threat | Mandatory control |
|---|---|
| Cross-tenant / stale role | Verified actor, workspace scope, and current ACL enforced server-side at every request, replay, attachment download, and approval |
| Session interception & replay | Trusted OS auth (`ASWebAuthenticationSession` / Custom Tabs), OIDC Code + PKCE S256, `state`/`nonce`, exact `iss`/`aud`/`redirect_uri`, device-bound secure storage, single-process serialized refresh, rotating token family revocation |
| Device loss, backup & task-switcher leak | OS hardware-backed keystore, `ThisDeviceOnly` Keychain, `allowBackup="false"` + backup exclusion rules, optional biometric app lock, task-switcher privacy cover (`sceneWillResignActive` / `FLAG_SECURE`), memory-first cache, reviewed encryption & instant purge |
| Push & deep-link abuse | Minimal generic lock-screen payload by default, scoped per-install registration, atomic reassignment on account switch, allowlisted deep links only, authenticated live state fetch, no direct Approve/Deny from push |
| HTML & MCP bridge escape | Isolated WebView origin/non-persistent profile, strict CSP, navigation & network restrictions, exact `instance_id`/source/schema validation, bounded typed bridge, zero secrets or general native IPC |
| Replay & unknown side effects | Stable idempotency IDs (`client_message_id`, `action_id`), distinct ACK vs outcome states, reconcile before retry |
| Remote operations abuse | Scoped Gateway grants + trusted target broker consent and high-priority Emergency Stop; no phone-wide automation or local agent runtime |
| Unsafe media & uploads | Explicit OS permissions, destination/scope review before upload, private staged upload, malware/content scan & quarantine, ACL-checked download |
| Supply chain & distribution | Pinned dependencies, Apache-2.0/compatible license audit, SBOM, protected signing credentials, reproducible signed builds |

## Platform-specific device hardening (mandatory from M0/M1)

| Control | iOS / iPadOS | Android |
|---|---|---|
| Credential & key storage | Keychain with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly` (no iCloud Keychain sync or device migration) | Android Keystore (StrongBox when available) + Tink AEAD encrypting Jetpack DataStore (do **not** use deprecated `EncryptedSharedPreferences`) |
| Backup & transfer exclusion | Mark cache/staging directories with `NSURLIsExcludedFromBackupKey = true` | `android:allowBackup="false"` and explicit `data_extraction_rules.xml` blocking cloud backup and D2D transfer for auth, installation ID, and caches |
| Task switcher & screen privacy | Apply blur/brand cover in `sceneWillResignActive` for sensitive views or when app lock is enabled | Apply `WindowManager.LayoutParams.FLAG_SECURE` on Approval, Secret, and Auth screens (or workspace-wide when policy requires) |
| Transport security | App Transport Security (ATS) enforced; cleartext HTTP forbidden in release builds; no certificate-bypass toggle (enterprise CAs installed via MDM) | `network_security_config.xml` forbidding cleartext traffic in release builds; no certificate-bypass toggle (enterprise CAs via Android Enterprise) |
| Clipboard protection | `UIPasteboard.setItems` with short `expirationDate` and `.localOnly` for sensitive snippets | `ClipDescription.EXTRA_IS_SENSITIVE = true` on Android 13+ |
| App extensions (Share / Widget / NSE) | Extensions never call `/auth/refresh`; Share Extension reads only scoped non-secret room snapshots and hands off staged files via protected App Group to Main App | Share intents (`ACTION_SEND`) route through the single Main App auth coordinator and `WorkManager`; widgets redact sensitive text while locked |

## Trusted native UI & release stop conditions

- Authentication, secret entry, approval confirmation (including optional local step-up biometrics/passcode), and Emergency Stop live strictly in trusted native UI outside WebViews.
- Diagnostics are opt-in and redacted with a user-visible preview before sending (zero raw conversation text, audio, screenshots, or credentials).
- Already-delivered pushes or copied bytes on an untrusted device cannot be recalled; fail-closed server authorization and minimal payloads remain primary defenses.
- **Stop conditions:** Any cross-tenant/unauthorized disclosure, unsafe WebView bridge, stale approval execution, multi-process refresh family revocation bug, unreviewed dependency/license, or unresolved Critical/High finding from independent review blocks release and disables the affected capability.
