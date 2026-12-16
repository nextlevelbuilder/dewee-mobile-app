# Dewee iOS

Native SwiftUI client for the Dewee client relay (`/api/client/v1`). iOS/iPadOS 17+. Unsigned
debug builds only; signing and store work are owner gates (see `docs/RELEASE.md`).

## Layout

| Path | Role |
|---|---|
| `project.yml` | XcodeGen spec. The `.xcodeproj` and `Dewee/Info.plist` are generated, not committed. |
| `Config/Base.xcconfig` | Relay base URL (placeholder `.invalid` host), the staging OAuth client `dewee-ios`, its redirect host and Universal Link redirect, and the optional https support and privacy-policy pages (empty until published; Settings leaves those links out). Override locally in an untracked `Config/Local.xcconfig`; never point at production. |
| `Packages/DeweeCore` | Wire models (meta, workspaces, capabilities, error envelope, chat stream events, sessions, chat history, abort), design tokens, the chat transcript reducer, the Markdown/code-fence splitter and the per-chat draft store. Tolerant of unknown fields; unknown capability states fail closed. `DeweeTestSupport` loads `tests/conformance/`. |
| `Packages/DeweeNetworking` | `RelayClient` over `URLSession` (ephemeral, no cache), `X-Request-Id` + W3C `traceparent` on every call, typed `RelayError` with request id, byte-level SSE parser. |
| `Packages/DeweeAuth` | PKCE S256, `ASWebAuthenticationSession` (https callback, iOS 17.4+), Keychain store (`AfterFirstUnlockThisDeviceOnly`, no sync), single-flight refresh `AuthSession`, revoke on sign-out, `SessionScope`. |
| `Dewee/` | App: Chats and Settings (the iOS 1.0 scope; Inbox and Tasks join when they hold real data), `NavigationSplitView` at regular width, EN/VI String Catalog, empty/offline/error states. `Settings/`: account (server and workspaces of the sign-in, sign out confirmed by name), Privacy and AI, Help and support, and the AI consent prompt. `Chat/`: Super Agent chat gated on the workspace's `chat` capability (anything but `on` stays closed), own chats list, streaming Markdown/code, history, stop, retry, per-chat drafts. |
| `DeweeTests/` | Hosted unit tests: server states, bundled config, tokens, Vietnamese catalog, Keychain round trip, chat gating, independent chats (stop B while A replies), retry and reconcile. |

Tests read the shared synthetic fixtures in `tests/conformance/fixtures/` (copied with identical
names and content from the joint contracts lane, PR #39, which supersedes them when merged).
Wire models are hand-written against the published relay schema (contract `2026-12-15`, pinned in
`contracts/manifest.json`) until generated code replaces them; `RelayClient` is that seam.

## Build and test (macOS with Xcode 16+)

```sh
brew install xcodegen
for p in Packages/*/; do swift test --package-path "$p"; done
xcodegen generate
xcodebuild test -project Dewee.xcodeproj -scheme Dewee \
  -destination 'platform=iOS Simulator,name=iPhone 16' CODE_SIGNING_ALLOWED=NO
```

CI runs the same steps in `.github/workflows/ios.yml`.

## Chat

Each chat owns its stream, run id and draft, so opening chat B while A replies leaves A running,
and stopping B sends `chat/abort` with B's own `session_key` and `run_id` only. The stream lives in
the app's chat store, not in a view, because the relay aborts a run whose client disconnects.
A turn the Gateway may already have accepted (`chat.error` with `turn_accepted`, or a stream that
ends without a terminal frame) is never resent: retry reads history and gives the text back to the
composer only if the turn did not land. A run and its history read-back act only while their turn
is the latest, so a finished turn never ends or trims the next one. Drafts are kept per chat in
Application Support with complete file protection, and every draft is removed when a signed-in session ends,
including one the server ended (not when a stored sign-in cannot be read yet).

## AI consent

Before the first message in a workspace leaves the device, one screen explains in plain words that
what the person types is sent to the AI model their workspace uses. "Allow and send" sends the
message already written; "Not now" keeps it in the composer and sends nothing. The answer is kept
per workspace and server, can be changed in Settings under Privacy and AI, and is removed with the
drafts when the sign-in ends, so the next account on the device is asked again. The relay gives
the app no account id, so the sign-in itself binds the answer to one person. This is a prompt, not
a policy: the Gateway still decides what a model may receive and checks every call.

## Sign-in today

The Gateway publishes the public client `dewee-ios` with the claimed redirect
`https://staging.app.dewee.sh/oauth/client/ios/callback` (staging only), PKCE S256 and token
audience `dewee-client:dewee-ios`. `Base.xcconfig` carries the client id and redirect, and the
`Dewee` target has the Associated Domains entitlement `applinks:staging.app.dewee.sh` (generated
by XcodeGen from `DEWEE_OAUTH_REDIRECT_HOST`). The app offers sign-in when the build has a client id
and an https redirect; `GET /meta` does not advertise mobile sign-in. The server refuses at the
authorize step with `temporarily_unavailable` while `first_party_clients_mobile` is off, and the
exchange answers `invalid_client` on a release that does not know the client; both read as one
plain sentence.

- iOS 17.0 to 17.3: `ASWebAuthenticationSession` cannot return to an https callback before 17.4, so
  the app asks for an iOS update instead of falling back to a custom scheme the relay refuses. The
  deployment target stays 17.0.
- End-to-end sign-in needs a signed build: the Universal Link only opens the app when the server's
  `apple-app-site-association` names the app (`BX6AY8FKFQ.com.nextlevelbuilder.dewee`; the team is
  `DEVELOPMENT_TEAM` in `project.yml`). The relay must also be on `staging.app.dewee.sh`, set in `Config/Local.xcconfig`.
