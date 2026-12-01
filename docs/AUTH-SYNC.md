# Authentication and sync

First-party native OIDC authorization code + PKCE S256, state/nonce, trusted external OS auth, separate iOS/Android registered clients and exact verified Universal/App Links or approved fallback. Verify issuer/audience/signature/expiry/callback. No embedded secret or OAuth login WebView. SSO userinfo token not Gateway bearer; extend #3228 for mobile audience and short-lived access/rotating refresh/revoke. No desktop credentials/browser cookie reuse. Self-host verified HTTPS and capability discovery, no universal hosted SSO assumption.

Keychain/Keystore-backed encrypted storage, native network layer. Serialize refresh, handle reuse/revoke. Biometrics local lock only. Logout/switch cancels subscriptions, purges keys/cache, unregisters push; no previous account flash. Reauthorize all effects.

Server tasks continue independent of app. Foreground/cold start/network change refresh authority and catch up opaque cursor/snapshot then dedup live. Stable pending message ID, durable ACK; unknown reconcile, no blind replay. No continuous background socket. Memory-first, scoped encrypted SQLite only after policy/key/backup/age/purge review; offline read/drafts policy-gated, no offline approvals/control. Test physical devices, wrong issuer/audience/state/nonce, replay, expiry, tenant, kill/restart, network and revoke.
