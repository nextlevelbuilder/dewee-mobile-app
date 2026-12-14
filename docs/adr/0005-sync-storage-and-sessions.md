# ADR 0005: Symmetric client layering, single-process auth, and memory-first storage

- **Status:** Proposed (2026-12-05, target lock at M0)
- **Decisions:** MD06, MD07, MD09, MD12

## Context

Because iOS (Swift) and Android (Kotlin) are implemented independently without shared runtime code, subtle behavioral divergence in token refresh, workspace switching, outbox reconciliation, and local caching is the highest engineering risk. In particular, Dewee's rotating refresh-token family revokes the entire session family on concurrent reuse, making uncoordinated multi-process or multi-request refreshes a severe reliability hazard.

## Decision

1. **Symmetric clean layering across both native clients:**
   `Presentation (SwiftUI/Compose) → Feature State (UDF) → Domain Use Cases → Sync & Session Core → Transport & Scoped Storage → OS Bridges`.
   UI layers never call network APIs, read credentials, or mutate authorization state directly.
2. **Monotonic `SessionScope` & `sessionGeneration` fencing:**
   Bind transport clients, realtime streams, in-memory projections, and outbox workers to a single active `SessionScope`. Account switch or logout atomically increments `sessionGeneration`, cancels all scoped tasks/coroutines, drops any stale in-flight responses, clears UI projections before rendering the next screen (zero previous-account flash), and covers sensitive views in the OS app switcher.
3. **Single-process, single-flight token refresh:**
   Only the main app process may call token refresh, serialized through one `actor TokenRefresher` (Swift) or `Mutex`-guarded `TokenRefresher` (Kotlin). App extensions (iOS Share Extension, future Widgets/NSE) **never** call refresh; iOS Share Extension writes to protected App Group staging and hands off to the main app.
4. **Device-bound secure storage & backup exclusion:**
   - **iOS:** Keychain with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`; exclude caches from iCloud backup (`NSURLIsExcludedFromBackupKey`).
   - **Android:** Android Keystore + Tink AEAD encrypting Jetpack DataStore (do **not** use deprecated `EncryptedSharedPreferences`); disable Android Auto Backup / D2D transfer for auth, installation ID, and cache files.
5. **Memory-first storage with explicit SQLite promotion gate (MD09):**
   Start M0–M2a memory-first (plus small encrypted draft/outbox metadata). Promote to scoped encrypted SQLite (`GRDB` / `Room` with vetted OS file protection or SQLCipher) only after M0–M2a measurements justify persistent offline history or 10k+ cached cold-start targets and security review approves key lifecycle, license, binary size, and purge semantics.

## Alternatives considered

- **Allowing iOS Share Extension to refresh tokens via shared Keychain:** Rejected; concurrent refresh between Main App and Extension triggers server-side replay detection and signs the user out.
- **Mandatory SQLCipher from Day 1:** Deferred; adds native library size, license/build maintenance, and key-rotation complexity before memory-first limits are measured on physical devices.

## Consequences

- Prevents cross-account data leaks, stale-response races, and accidental session-family revocations across both platforms.
- Requires explicit UI gating for features that assume persistent local history (e.g., "7-day offline cache" and local full-text search remain gated until encrypted SQLite passes review).

## Revisit triggers

Re-evaluate persistent encrypted SQLite promotion immediately after M0 baseline measurements and M2a cold-start / offline-draft testing on reference physical devices.
