# Authentication and sync

## Authentication & server discovery

1. **Hosted and self-hosted connection profiles:**
   - **Dewee Cloud:** Uses official HTTPS auth origin and verified Universal Links (iOS AASA) / App Links (Android `assetlinks.json`).
   - **Self-hosted servers:** User enters an `https://` URL or scans an admin QR code. The client probes discovery over verified TLS (never permitting certificate bypass; enterprise/private CAs must be installed via iOS MDM / Android Enterprise), checks server version compatibility (`minSupportedServerVersion`), and discovers supported login methods (org SSO or server-local account) and capabilities.
   - Each server/account profile uses isolated storage namespaces, caches, and push registrations.
2. **First-party native OIDC + PKCE:**
   - Authorization Code + PKCE S256, cryptographic `state` and `nonce`, separate registered iOS and Android public clients, opened strictly via trusted OS auth surfaces (`ASWebAuthenticationSession` / Android Custom Tabs).
   - No embedded client secrets and no OAuth login WebView.
   - Verify exact `issuer`, `audience`, signature, expiry, and callback URI. Self-hosted servers without domain-verified Universal/App Links may use an approved RFC 8252 fallback (app-private custom scheme) **only** with mandatory PKCE S256, `state`/`nonce`, and explicit host confirmation.
   - SSO userinfo tokens are never Gateway bearers; extend upstream [#3228](https://github.com/nextlevelbuilder/dewee/issues/3228) for a dedicated mobile session audience with short-lived access tokens, rotating refresh token families, replay detection, and server-side revocation. No reuse of desktop credentials or browser cookies.

## Token lifecycle, single-process refresh & step-up confirmation

```mermaid
sequenceDiagram
 participant App as Main App (Single Auth Owner)
 participant Ext as Extension (Share / Widget)
 participant OS as OS Auth (ASWebAuth / Custom Tabs)
 participant GW as Dewee Auth & Gateway

 Note over App,Ext: Hard rule: only Main App calls /auth/refresh
 App->>GW: HTTPS discovery -> capabilities, auth modes
 App->>OS: OIDC Code + PKCE S256 + state + nonce
 OS-->>App: Verified callback
 App->>GW: Exchange code + verifier
 GW-->>App: Short-lived access token + rotating refresh token family
 App->>App: Persist in Keychain (ThisDeviceOnly) / Keystore + Tink
 Note over App: Single-flight TokenRefresher serializes concurrent 401 refreshes
```

- **Device-bound secure storage:** Store credentials only in iOS Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) or Android Keystore + Tink AEAD-encrypted DataStore (never deprecated `EncryptedSharedPreferences`, never backed up to iCloud or Android Auto Backup).
- **Single-flight refresh serialization:** Rotating refresh-token families treat concurrent reuse of a spent token as theft and revoke the whole family. Serialize all refreshes through one in-process coordinator (`actor TokenRefresher` on iOS; `Mutex`-guarded `TokenRefresher` on Android). App extensions **never** refresh tokens; on iOS, Share Extension stages files/metadata in a protected App Group container and hands off to the Main App.
- **Biometrics & local step-up confirmation:** Biometrics provide optional local app lock and optional/policy-driven **local step-up confirmation** (with OS passcode fallback) on high-impact native screens such as irreversible approvals. Biometrics confirm local user intent only; the Gateway always re-authorizes current identity, ACL, and approval validity at side effect.
- **Logout & account/workspace switch:**
  - Atomically increment `sessionGeneration`, cancel all active tasks/subscriptions, purge RAM projections and scoped cache, drop stale in-flight responses, and reset UI before rendering the next account (no previous-account flash).
  - Unregister push installation when reachable; clear delivered notifications, reset badge to `0`, and delete local FCM token (`FirebaseMessaging.deleteToken()` on Android) immediately.
  - **Offline logout:** Clears all local credentials, caches, and notifications immediately and marks server revocation/unregistration as pending online reconciliation. Never claim remote revocation succeeded while offline.

## Foreground transport, sync & outbox reconciliation

Server tasks continue independently of the mobile app. Mobile maintains **no continuous background socket**.

- **Foreground realtime & catch-up (Subscribe-Before-Catchup):**
  1. On cold start, foreground resume, or network path change (`NWPathMonitor` / `ConnectivityManager`), refresh authority/bootstrap if needed.
  2. Open the foreground realtime stream (via a swappable `TransportAdapter` supporting existing Gateway SSE/WS v3 in M2a and durable collab realtime in M2b) and **buffer incoming live events** with a server high-water boundary.
  3. Fetch missing durable history from `lastOpaqueCursor` (or an authorized snapshot if the cursor expired or ACL/policy epoch changed).
  4. Apply durable pages, then drain buffered live events, deduplicating by `(event_id, resource_version)`.
  5. Use heartbeat/idle detection (~25–30 s) for half-open cellular/Wi-Fi transitions, exponential backoff with jitter (capped ~30 s), and proactively close the foreground socket after a short background grace window (~15–30 s).

- **Outbox & unknown-effect state machine:**

```mermaid
stateDiagram-v2
 [*] --> Draft
 Draft --> Pending: Send with stable client_message_id
 Pending --> Confirmed: Durable server ACK (message_id + seq)
 Pending --> Unknown: Network drop / timeout / OS kill before ACK
 Pending --> Rejected: 4xx (403 Denied, 409 Conflict, 413 Too Large)
 Unknown --> Reconciling: Online / foreground resume
 Reconciling --> Confirmed: Matched client_message_id in cursor or receipt
 Reconciling --> FailedRetryable: Confirmed absent on server (user may retry same ID)
 Rejected --> Draft: Surface exact error; no automatic retry
 Confirmed --> [*]
```

- **Storage & offline policy (MD09):** Memory-first cache initially (plus bounded encrypted draft/outbox metadata). Promote to scoped encrypted SQLite only after M0–M2a calibration and security review covering key protection, backup exclusion, retention age, and instant purge on revoke/removal. Offline reads and drafts are policy-gated; offline approvals and remote device control are never allowed.
- **Resilient media transfers (M2c optional):** Execute large attachment uploads via `URLSessionConfiguration.background` (iOS) / `WorkManager` (Android) with presigned chunked/multipart transfers and explicit abort cleanup.

## Mandatory verification

Test on physical devices: wrong issuer/audience/state/nonce; 5 concurrent `401` calls producing exactly 1 refresh call (zero false replay revocations); refresh reuse/revocation recovery; mid-flight workspace switch and offline logout; network drop before ACK (`Unknown → Reconciling → Confirmed` with zero duplicates); OS process kill during streaming; self-hosted TLS rejection of invalid/untrusted certs.
