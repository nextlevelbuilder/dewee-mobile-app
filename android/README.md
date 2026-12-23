# Dewee Android

This is the native Kotlin and Jetpack Compose client, on the same relay contract and shared fixtures
as the iOS app. It has three build types: `debug` for development, `staging` for test devices and
`release` for Google Play. As committed, no build reaches a server until it is given a relay address.

| Module | Contents |
|---|---|
| `:core` | Relay wire models (kotlinx.serialization, unknown keys ignored). Capability states fail closed. The chat transcript (history is the source of truth) and the per-chat draft store |
| `:network` | OkHttp relay client: `X-Request-Id` (UUIDv4) and W3C `traceparent` on every call, typed `RelayError`, chat sessions, history, abort and SSE through okhttp-sse |
| `:auth` | PKCE S256, sign-in through Custom Tabs, a Keystore-backed AES-GCM token store, single-flight refresh, revoke |
| `:app` | Four tabs (Chats, Inbox, Tasks, More), a bottom bar on compact widths and a rail on wider ones, EN/VI strings, colours from `shared/tokens`. The open workspace (`workspace/`), navigation (`navigation/`), and the stores and screens of each tab (`chat/`, `work/`, `more/`, `ui/`) |

## Shell

`WorkspaceStore` is the only reader of the account, the workspaces and their capabilities. It opens
one workspace at a time as a `WorkspaceSession`, with that workspace's feature stores in
`WorkspaceFeatures`. A switch, a lost membership or the end of the sign-in cancels the session's
scope first, and an answer that arrives later is dropped, so nothing crosses workspaces or accounts.

- A read belongs in `session.scope`, normally as a `LiveRead`: it reads again when the app returns
  to the foreground and after a confirmed write, and keeps old content, marked, when that fails.
- A write the person confirmed goes through `session.confirmed { }`, which outlives its screen and
  the workspace but not the account, and then reads the live state again.
- A screen is opened with `navigator.open(AppRoute…)`. Routes hold identifiers only, are saved with
  the window, and are drawn in one place, `RouteContent` in `ui/AppShell.kt`.
- A tab or route whose capability is not exactly `on` explains why in one sentence.

The app switcher never shows the app's content. Screens that show approvals call `SecureScreen()`,
which also blocks screenshots. Strings are in one file per area (`strings_chat.xml`,
`strings_work.xml`, `strings_more.xml`), in English and Vietnamese.

## Chat

The Chats tab opens only when the workspace's `chat` capability is exactly `on`. `ChatStore` owns
the list and every open `ChatConversation` while the workspace is open, so a reply keeps streaming
when its screen is left and two chats can reply at once; stopping one aborts only its own `session_key`
and `run_id`. Drafts are written through on every change to `noBackupFilesDir/chat-drafts.json`, so
they survive process death, and are removed whenever the sign-in ends.

A turn whose outcome is unknown (the stream dropped, `chat.error` with `turn_accepted`, or a request
that may have left the device) is never resent. Retry reads the chat's history again: if it holds
more of the person's messages than before the turn, the turn landed; otherwise the text goes back
into the composer. A new chat that never received its session key cannot be read back, so it points
to the chat list instead. Each turn carries a token, so a superseded run or a late history read
cannot end or trim the next turn. Unit tests for this logic are in `app/src/test/.../chat/`.

## More

The More tab holds search, usage, agents, knowledge, connectors, devices and features, each shown
only when its capability is `on` or a new sign-in would turn it on. The account screens (privacy,
account deletion, support, about, licences) need no workspace. The sign-in screen links to the web
pages for privacy, support and account deletion. Stores are in `more/`, screens in `ui/more/`.

- Usage, caps and quota are read-only. The app has no purchase or top-up link.
- Revoking a device or its access is confirmed by name and keeps one idempotency key until the
  server answers. After an unknown outcome the list is read first, and the revoke can be repeated
  only with the same key and only while the item is still listed.
- An owner or admin may change a workspace feature. The switch shows the server's value and moves
  only when the server confirms. A change with an unknown outcome is never sent again.
- Account deletion shows the server's consequences and blockers, needs every closing workspace
  confirmed and an emailed code or the password, and can be cancelled until its date. The app says it
  is scheduled only when the server does. The web page is <https://dewee.sh/delete-account>.
- The AI data answer (`chat/AiConsentStore`) is kept per server and workspace on the device, can be
  withdrawn under Privacy, and is removed when the sign-in ends.
- The diagnostics text holds the app, Android, server host and contract versions and whether someone
  is signed in. It never holds a token, an email address or an identifier of a person.

`SignInScopes` in `:auth` lists the scopes a sign-in asks for;
[AUTH-SYNC.md](../docs/AUTH-SYNC.md) explains why newer ones depend on the server.

## Build

You need JDK 17. The wrapper downloads Gradle 9.6.0 and checks its SHA-256.

```sh
cd android
./gradlew assembleDebug :core:test :network:test testDebugUnitTest lint
```

`.github/workflows/android.yml` runs the same commands on `ubuntu-latest`. Unit tests read the
shared fixtures in `tests/conformance/` and `shared/tokens/dewee-tokens.json` in place.

### Release

A release needs the real relay and the redirect on the same host:

```sh
./gradlew bundleRelease \
  -Pdewee.relayBaseUrl=https://<host>/api/client/v1/ \
  -Pdewee.oauthRedirectUri=https://<host>/oauth/client/android/callback
```

`checkReleaseConfiguration` stops the build when an address has another form, the relay is still
the placeholder, or the two hosts differ. To check shrinking locally without a server, pass `-Pdewee.allowPlaceholderRelay=true`;
this is refused once upload signing is set. Release builds are shrunk by R8, code and resources.
Raise `versionCode` in `app/build.gradle.kts` for every upload.

Signing comes from environment variables only. Keep the keys and passwords out of the repository, in
CI environment secrets or the owner's vault.

| Build type | Variables | Without them |
|---|---|---|
| `release` | `DEWEE_ANDROID_UPLOAD_KEYSTORE_FILE`, `DEWEE_ANDROID_UPLOAD_KEYSTORE_PASSWORD`, `DEWEE_ANDROID_UPLOAD_KEY_ALIAS`, `DEWEE_ANDROID_UPLOAD_KEY_PASSWORD` | Unsigned. Some but not all of them, or the staging key, stops the build |
| `staging` | `DEWEE_ANDROID_STAGING_KEYSTORE_FILE` (PKCS 12, alias `dewee-staging`), `DEWEE_ANDROID_STAGING_KEYSTORE_PASSWORD` | Unsigned |

The upload key is not the app signing key: Google Play holds that one, and its certificate
fingerprint is the one the server's `assetlinks.json` must name for Play installs. The store listing
and its checks are in [docs/store](../docs/store/README.md), the release gates in
[RELEASE.md](../docs/RELEASE.md).

## Configuration

Build properties hold the configuration. None of them is a secret; signing keys are separate, see
[Release](#release).

| Property | Default | Purpose |
|---|---|---|
| `dewee.relayBaseUrl` | `https://relay.staging.invalid/api/client/v1/` (reserved, unreachable) | Relay base URL; must be https and end with `/`. For staging use `https://staging.app.dewee.sh/api/client/v1/`: the redirect must be on the host serving the sign-in |
| `dewee.oauthClientId` | `dewee-android` | The Gateway's public PKCE client for this app |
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
