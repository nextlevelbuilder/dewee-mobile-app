# Architecture

Native iOS/iPadOS and Android clients, one Dewee Gateway, independent mobile release. Desktop/web remain in nextlevelbuilder/dewee-desktop-app. No duplicate identity, policy, task store or agent runtime.

```mermaid
flowchart TD
 I[iOS SwiftUI UIKit] --> S[Swift client sync cache]
 A[Android Compose Views] --> K[Kotlin client sync cache]
 S --> G[Dewee Gateway]
 K --> G
 G --> R[Canonical rooms tasks approvals agents]
 R --> N[Authorized inbox and notifications]
 N --> AP[APNs]
 N --> FC[FCM]
 N --> WP[Web Push]
 G --> D[DevBox and trusted Device Broker]
 C[Versioned contracts and fixtures] -.-> S
 C -.-> K
```

| Concern | iOS | Android |
|---|---|---|
| UI | SwiftUI; UIKit measured hotspots | Compose; Views measured hotspots |
| Concurrency | Swift Concurrency/actors | Coroutines/Flow |
| Network | URLSession | OkHttp candidate |
| Data | Memory; SQLite/GRDB candidate | Memory; Room/SQLite candidate |
| Auth | ASWebAuthenticationSession, Keychain | AppAuth/Custom Tabs candidate, Keystore-backed storage |
| Push | APNs | FCM |
| OS integration | LocalAuthentication, BackgroundTasks | BiometricPrompt, WorkManager |
| Testing | XCTest/XCUITest, Instruments/MetricKit | Compose Test/UI Automator, Macrobenchmark/Perfetto |

Pin versions/minimum OS/licenses at M0, not now. Parsing, storage and networking off UI thread. Local state never grants authority. No KMP/Rust FFI until evidence. WKWebView/Android WebView only isolated gated MCP HTML/artifact/terminal; no general native bridge. Device execution remote, no phone automation.

Target layout (create only as needed): ios/, android/, shared/ (design tokens, strings, assets), contracts/ (generated bindings, fixtures, provenance), tests/conformance/, tests/benchmarks/, docs/, plans/. See [contracts](CONTRACTS.md), [auth](AUTH-SYNC.md), [notifications](NOTIFICATIONS.md).

## Multimodal live interaction

[Design](MULTIMODAL-LIVE-WORKSPACE.md) adds separately gated native composer, media, catalog renderers and OS audio/video/screen adapters to existing Gateway contract; no additional business authority or React sharing. WebRTC/SFU and Gemini 4 Live are candidates pending L0. Track consent, participation and E3 retention are Gateway-owned.
