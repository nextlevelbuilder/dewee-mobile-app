# Dewee iOS

Native SwiftUI client for the Dewee client relay (`/api/client/v1`). iOS/iPadOS 17+. Unsigned
debug builds only; signing and store work are owner gates (see `docs/RELEASE.md`).

## Layout

| Path | Role |
|---|---|
| `project.yml` | XcodeGen spec. The `.xcodeproj` and `Dewee/Info.plist` are generated, not committed. |
| `Config/Base.xcconfig` | Relay base URL (placeholder `.invalid` host), OAuth client id and redirect (empty until dewee#4256). Override locally in an untracked `Config/Local.xcconfig`; never point at production. |
| `Packages/DeweeCore` | Wire models (meta, workspaces, capabilities, error envelope, chat stream events), design tokens. Tolerant of unknown fields; unknown capability states fail closed. `DeweeTestSupport` loads `tests/conformance/`. |
| `Packages/DeweeNetworking` | `RelayClient` over `URLSession` (ephemeral, no cache), `X-Request-Id` + W3C `traceparent` on every call, typed `RelayError` with request id, byte-level SSE parser. |
| `Packages/DeweeAuth` | PKCE S256, `ASWebAuthenticationSession` (https callback, iOS 17.4+), Keychain store (`AfterFirstUnlockThisDeviceOnly`, no sync), single-flight refresh `AuthSession`, revoke on sign-out, `SessionScope`. |
| `Dewee/` | App: 4-tab shell (Chats, Inbox, Tasks, More), `NavigationSplitView` at regular width, EN/VI String Catalog, empty/offline/error states. |
| `DeweeTests/` | Hosted unit tests: server states, bundled config, tokens, Vietnamese catalog, Keychain round trip. |

Tests read the shared synthetic fixtures in `tests/conformance/fixtures/` (copied with identical
names and content from the joint contracts lane, PR #39, which supersedes them when merged).
Wire models are hand-written from the relay docs until the relay publishes a schema
(dewee#4257); `RelayClient` is the seam generated code will replace.

## Build and test (macOS with Xcode 16+)

```sh
brew install xcodegen
for p in Packages/*/; do swift test --package-path "$p"; done
xcodegen generate
xcodebuild test -project Dewee.xcodeproj -scheme Dewee \
  -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO
```

CI runs the same steps in `.github/workflows/ios.yml`.

## Sign-in today

No Dewee server registers a mobile OAuth client yet (dewee#4256), so the app shows
"Sign-in for mobile is not enabled on this server yet". It enables sign-in only when the build
has a client id and an https redirect **and** `GET /meta` lists that client under
`sign_in.mobile_clients`. That field is a proposal (see
`tests/conformance/proposed/meta-mobile-sign-in.json`) to settle in dewee#4256.
