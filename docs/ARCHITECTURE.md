# Architecture

Native iOS/iPadOS and Android clients backed by one authoritative Dewee Gateway, with independent mobile release gates. Desktop and Web/PWA remain in `nextlevelbuilder/dewee-desktop-app`. No duplicate identity, policy, task store, or local agent runtime.

## System topology

```mermaid
flowchart TD
 I["iOS (SwiftUI / UIKit hotspots)"] --> S["Swift Client Core (SessionScope + Sync + Cache)"]
 A["Android (Compose / Views hotspots)"] --> K["Kotlin Client Core (SessionScope + Sync + Cache)"]
 S --> G["Dewee Gateway (Authoritative API / Realtime)"]
 K --> G
 G --> R["Canonical Rooms, Tasks, Approvals, Agents"]
 R --> N["Authorized Inbox & Bounded Outbox"]
 N --> AP["APNs"]
 N --> FC["FCM"]
 N --> WP["Web Push (PWA coexistence)"]
 G --> D["DevBox & Trusted Device Broker"]
 C["Pinned Schemas, Fixtures & W3C Design Tokens"] -.-> S
 C -.-> K
```

## Symmetric internal client layering

Although Swift and Kotlin implementations remain independent (ADR 0001, MD06), both clients enforce the same dependency boundaries to prevent logic drift (ADR 0005):

```mermaid
flowchart TD
 UI["Presentation (SwiftUI/UIKit | Compose/Views)"] --> UDF["Feature State / Store (UDF)"]
 UDF --> UC["Domain Use Cases (Send, Approve, Switch Workspace)"]
 UC --> SE["Sync & Reconciliation Engine (Cursor, Watermark, Outbox, Dedup)"]
 UC --> SM["Session & Authority Manager (SessionScope, Single-Flight Refresh, CapabilityMap)"]
 SE --> TR["Transport Adapter (HTTP/SSE or WS v3, Backoff, Trace Headers)"]
 SE --> CS["Scoped Cache (Memory-First; Reviewed Encrypted SQLite Later)"]
 SM --> SS["OS Secure Storage (Keychain ThisDeviceOnly | Keystore + Tink DataStore)"]
 SM --> OS["OS Bridges (ASWebAuthSession / Custom Tabs, APNs / FCM, Biometrics, Pickers)"]
```

### Non-negotiable client invariants

- **Session-scoped isolation (`SessionScope` + `sessionGeneration`):** Transport clients, live streams, in-memory projections, and outbox queues belong to a single active `SessionScope` stamped with a monotonically increasing `sessionGeneration`. Logout or workspace/account switch atomically increments the generation, cancels all scoped Swift tasks / Kotlin coroutines, drops stale in-flight responses, clears UI projections before rendering the next view (zero previous-account flash), and covers sensitive views in the OS task switcher.
- **Single-process auth ownership:** Only the main app process may call token refresh (serialized via one Swift `actor` / Kotlin `Mutex`). App extensions (iOS Share Extension, future Widgets/NSE) never refresh tokens.
- **Capability negotiation (`CapabilityMap`):** Bootstrap advertises server version, `minSupportedClientVersion`, `serverMode` (`hosted | self_hosted`), and per-feature availability (`on | off | scope_required | forbidden | unsupported`). UI visibility is never server policy; the Gateway re-checks every request.
- **Off-main-thread processing:** JSON decoding, Markdown AST block flattening, image decoding, cryptography, and storage I/O execute off the UI thread.
- **Isolated untrusted HTML & remote-only device control:** `WKWebView` / Android `WebView` host only gated, isolated MCP HTML/artifacts/terminals with no secrets and no general native bridge. Auth, secret entry, and approvals always render in trusted native UI. Device execution stays remote through Gateway + trusted broker consent/stop.

## Platform stack candidates (lock at M0 / OG-0)

| Concern | iOS / iPadOS | Android |
|---|---|---|
| UI | SwiftUI; UIKit only for profiled hotspots | Jetpack Compose; Android Views only for profiled hotspots |
| Adaptive layout | TabView (phone) / NavigationSplitView (iPad) | NavigationBar (phone) / NavigationRail + two-pane (`WindowSizeClass`) |
| Concurrency | Swift Concurrency / Actors (`TaskGroup`) | Kotlin Coroutines / `StateFlow` / `Mutex` |
| Network | `URLSession` (incl. background transfer for media) | OkHttp candidate (+ `WorkManager` for media) |
| Storage & Cache | Memory-first; GRDB + vetted encryption candidate | Memory-first; Room + vetted encryption candidate |
| Auth & Secrets | `ASWebAuthenticationSession`, Keychain (`ThisDeviceOnly`) | Custom Tabs + App Links + PKCE, Keystore + Tink DataStore (no deprecated `EncryptedSharedPreferences`) |
| Push | APNs (`sandbox` / `production`, generic `loc-key`) | FCM (`allowBackup="false"`, local token delete on offline logout) |
| OS Integration | `LocalAuthentication`, `BackgroundTasks`, `MetricKit` | `BiometricPrompt`, `WorkManager`, `Play Vitals` / `ApplicationExitInfo` |
| Testing | `XCTest` / `XCUITest`, Instruments | `JUnit` / Compose Test / UI Automator, Macrobenchmark / Perfetto |

Minimum OS versions: iOS and iPadOS 17.4, because the sign-in sheet takes an HTTPS callback only from that version, and Android 8.0 (API 26). Toolchains and dependencies are pinned in `ios/project.yml` and `android/gradle/libs.versions.toml`.

## Observability & trace correlation

- Every client API/RPC call attaches `X-Request-Id` (UUIDv4) and W3C `traceparent` headers so mobile user actions correlate directly with Gateway Traces (RGD / CCP / CLI parity).
- Structured error envelopes expose `request_id` / `trace_id` inside a collapsed technical-details section with a one-tap copy action.
- Diagnostics are opt-in and redacted before preview/send; crash/hang telemetry starts with OS-native surfaces (`MetricKit`, `Play Vitals` / `ApplicationExitInfo`).

## Target repository layout (create only as needed)

```text
ios/                Swift/SwiftUI app, packages, XCTest/XCUITest
android/            Kotlin/Compose app, modules, JUnit/Macrobenchmark
shared/             W3C design tokens (dewee-tokens.json), EN/VI glossary/strings, verified assets
contracts/          Pinned upstream schemas, manifest (commit/digest), generated Swift/Kotlin bindings
tests/conformance/  Shared golden JSON fixtures (compatibility + fail-closed security cases)
tests/benchmarks/   Pinned synthetic 10k-message & streaming benchmark fixtures
docs/               Architecture, contracts, security, UX/AX, screen map, ADRs
plans/              Roadmap, implementation handoff, evidence ledger
```

See [contracts](CONTRACTS.md), [auth & sync](AUTH-SYNC.md), [notifications](NOTIFICATIONS.md), [security](SECURITY.md), [screen map](SCREEN-MAP.md), and [ADRs](adr/README.md).

## Multimodal live interaction

[Design](MULTIMODAL-LIVE-WORKSPACE.md) adds separately gated native composer, media, catalog renderers and OS audio/video/screen adapters to existing Gateway contract; no additional business authority or React sharing. WebRTC/SFU and Gemini 4 Live are candidates pending L0. Track consent, participation and E3 retention are Gateway-owned.

## Adaptive Intelligence (independent post-MVP lane)

[ADR 0007](adr/0007-adaptive-intelligence.md) and [design](ADAPTIVE-INTELLIGENCE.md): Gateway owns decision contracts, routing, policy, task and outcome. Client preserves native/host boundaries, scoped revision-safe interaction and typed capabilities. Remote execution only; native renderers and generated bindings, no autonomous local agent runtime. No competing decision engine.
