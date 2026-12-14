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
| `dewee.relayBaseUrl` | `https://relay.staging.invalid/api/client/v1/` (reserved, unreachable) | Staging relay base URL; must be https and end with `/` |
| `dewee.oauthClientId` | empty | Mobile OAuth client; it does not exist until dewee#4256 lands |
| `dewee.oauthRedirectUri` | empty | The https App Link redirect, defined by dewee#4256 |

While the client id is empty, the sign-in screen says that mobile sign-in is not available yet
instead of showing a button that cannot work. The App Link intent filter and `assetlinks.json` are
added once the redirect exists.
