# Authentication and sync

## Authentication & server discovery

1. **Hosted and self-hosted connection profiles:**
   - **Dewee Cloud:** Uses official HTTPS auth origin and verified Universal Links (iOS AASA) / App Links (Android `assetlinks.json`).
   - **Self-hosted servers:** User enters an `https://` URL or scans an admin QR code. The client probes discovery over verified TLS (never permitting certificate bypass; enterprise/private CAs must be installed via iOS MDM / Android Enterprise), checks server version compatibility (`minSupportedServerVersion`), and discovers supported login methods (org SSO or server-local account) and capabilities.
   - Each server/account profile uses isolated storage namespaces, caches, and push registrations.
2. **First-party native OIDC + PKCE:**
   - Authorization Code + PKCE S256, cryptographic `state` and `nonce`, separate registered iOS and Android public clients, opened strictly via trusted OS auth surfaces (`ASWebAuthenticationSession` / Android Custom Tabs).
   - No embedded client secrets and no OAuth login WebView.
   - Verify the exact callback URI and `state`. Relay tokens are opaque (`dfa_…`, `dfr_…`): the
     Gateway binds them to the client's audience and checks issuer, audience and expiry itself, so
     the app never parses, sends or verifies the audience. Self-hosted servers without domain-verified Universal/App Links may use an approved RFC 8252 fallback (app-private custom scheme) **only** with mandatory PKCE S256, `state`/`nonce`, and explicit host confirmation.
   - SSO userinfo tokens are never Gateway bearers; extend upstream [#3228](https://github.com/nextlevelbuilder/dewee/issues/3228) for a dedicated mobile session audience with short-lived access tokens, rotating refresh token families, replay detection, and server-side revocation. No reuse of desktop credentials or browser cookies.

## Mobile OAuth clients (staging)

The Gateway registers the native apps as public first-party clients of the client relay
(`nextlevelbuilder/dewee` `dev`, commit `3629c47`; narrative contract
`docs/dewee-client-oauth-and-bff.md`). It is merged but not yet deployed to staging.

| | iOS / iPadOS | Android |
|---|---|---|
| Client id | `dewee-ios` | `dewee-android` |
| Redirect (exact match) | `https://staging.app.dewee.sh/oauth/client/ios/callback` | `https://staging.app.dewee.sh/oauth/client/android/callback` |
| Claimed by | Universal Link: entitlement `applinks:staging.app.dewee.sh` | Verified App Link: `android:autoVerify="true"` intent filter for that host and path |
| Server association file | `/.well-known/apple-app-site-association` (Team ID + bundle id) | `/.well-known/assetlinks.json` (package + signing certificate SHA-256) |
| Token audience | `dewee-client:dewee-ios` | `dewee-client:dewee-android` |
| Consent page | None for a signed-in person, until the app asks for a permission beyond reading and chat (`workspace_controls`, `agents`, `actions`, `devbox_control`, `collab`, `usage_write`, `knowledge_write` among them); then the page lists the permissions | On every sign-in (Android 11 and earlier may offer an unverified app in a chooser) |
| Build configuration | `ios/Config/Base.xcconfig` | `android/app/build.gradle.kts` properties |

- Authorization Code with PKCE S256 is required; there is no client secret, custom scheme or
  loopback redirect. The redirect must be on the host that serves the sign-in, so a staging build
  points its relay at `https://staging.app.dewee.sh/api/client/v1`. The committed relay stays a
  reserved `.invalid` placeholder until someone sets it locally.
- Both apps request the scopes `workspaces chat work usage knowledge connectors`, one for each group
  their tabs and More read (iOS: `SignInScopes`). A server refuses the whole sign-in over a scope it does
  not know, so the apps add the newer scopes only for a server that has shown it knows them: `devices
  search` once its `/meta` offers workspace search, and `workspace_controls` (workspace features,
  stopping a task) once it has also reported workspace features. The newer scopes follow the same rule: `actions`,
  `devbox`, `devbox_control`, `usage_write` and `knowledge_write` once `/meta` says so, `collab` only when it says `collab_mobile`, and
  `agents` and `activity` once a capabilities answer has shown the feature. A sign-in refused with `invalid_scope`
  makes the app forget what capabilities answers showed and read `/meta` again, so the next one asks for less. A capability
  state the app cannot read shows nothing. A known scope that is switched off
  is only left out. A sign-in made with fewer scopes reports the group as `scope_required`, and the
  screen asks the person to sign in again. Neither mobile client may hold `computer`.
- A `401` from the relay means the token was refused before anything was done. The app refreshes once,
  however many requests were refused, and repeats each of them once under the same request id and
  idempotency key; a chat turn is repeated only when it was refused before its stream opened. A refused
  refresh ends the sign-in and says so; one that could not be made keeps it.
- `GET /meta` does not advertise mobile sign-in. The apps offer it when the build has a client id
  and an https redirect. The Gateway's system switch `first_party_clients_mobile` (default on,
  follows `first_party_clients`) gates it: while off, a new sign-in returns to the app with
  `error=temporarily_unavailable` and every workspace route answers `client_unavailable`, while an
  existing sign-in keeps refreshing. A Gateway release that does not know the client answers the
  exchange with `invalid_client`. Both apps say each case in one plain sentence.
- iOS: `ASWebAuthenticationSession` returns to an https callback only on iOS 17.4 and later, and the
  relay refuses a custom scheme, so the deployment target is 17.4.
- The association files answer 404 until the owner records the Apple Team ID and the Android
  signing certificate fingerprint in the staging Worker. The apps never carry either value; the
  Team ID arrives with signing, an owner gate. Until then the OS does not open the callback in the
  app, and the server's callback page shows a neutral "return to the Dewee app" message without
  reading the code. End-to-end sign-in on a device is therefore unverified.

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

Test on physical devices: wrong issuer/audience/state/nonce; wrong redirect; `temporarily_unavailable`
while `first_party_clients_mobile` is off; a token of another client refused by the relay; 5 concurrent `401` calls producing exactly 1 refresh call (zero false replay revocations); refresh reuse/revocation recovery; mid-flight workspace switch and offline logout; network drop before ACK (`Unknown → Reconciling → Confirmed` with zero duplicates); OS process kill during streaming; self-hosted TLS rejection of invalid/untrusted certs.
