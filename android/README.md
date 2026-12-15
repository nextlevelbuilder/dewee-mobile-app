# Dewee Android (M0 walking skeleton)

This is the native Kotlin and Jetpack Compose client. It is an unsigned debug build that talks to
staging only. iOS ships first, so this module stays at the M0 skeleton scope (issue #12).

| Module | Contents |
|---|---|
| `:core` | Relay wire models (kotlinx.serialization, unknown keys ignored). Capability states fail closed. |
| `:network` | OkHttp relay client: `X-Request-Id` (UUIDv4) and W3C `traceparent` on every call, typed `RelayError`, chat SSE through okhttp-sse |
| `:auth` | PKCE S256, sign-in through Custom Tabs, a Keystore-backed AES-GCM token store, single-flight refresh, revoke |
| `:app` | Four tabs (Chats, Inbox, Tasks, More), a bottom bar on compact widths and a rail on wider ones, EN/VI strings, colours from `shared/tokens` |

## Build

You need JDK 17. The wrapper downloads Gradle 9.6.0 and checks its SHA-256.

```sh
cd android
./gradlew assembleDebug :core:test :network:test testDebugUnitTest lint
```

`.github/workflows/android.yml` runs the same commands on `ubuntu-latest`. Unit tests read the
shared fixtures in `tests/conformance/` and `shared/tokens/dewee-tokens.json` in place.

## Configuration

Build properties hold the configuration. No secrets are involved.

| Property | Default | Purpose |
|---|---|---|
| `dewee.relayBaseUrl` | `https://relay.staging.invalid/api/client/v1/` (reserved, unreachable) | Staging relay base URL; must be https and end with `/`. Use `https://staging.app.dewee.sh/api/client/v1/`: the redirect must be on the host serving the sign-in |
| `dewee.oauthClientId` | `dewee-android` | The Gateway's public PKCE client for this app (staging) |
| `dewee.oauthRedirectUri` | `https://staging.app.dewee.sh/oauth/client/android/callback` | The claimed https App Link redirect, an exact match on the server |

The server binds tokens to the audience `dewee-client:dewee-android`; the app treats tokens as opaque
and never sends the audience. `MainActivity` has an `android:autoVerify="true"` intent filter for
exactly the redirect's host and path, filled from `dewee.oauthRedirectUri` through manifest
placeholders. Android verifies it against the server's `/.well-known/assetlinks.json`, which answers
404 until the owner records the package and release signing certificate fingerprint there; until
then the link opens in the browser, which shows a neutral "return to the Dewee app" page. Every
Android sign-in shows a consent page on the server, because Android 11 and earlier may offer an
unverified app in a chooser. While the server has `first_party_clients_mobile` off, the redirect
carries `error=temporarily_unavailable` and the app says sign-in is paused. With the client id or
redirect cleared, the sign-in screen says the build is not set up instead of showing a button that
cannot work.
