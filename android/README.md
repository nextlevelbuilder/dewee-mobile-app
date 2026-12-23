# Dewee Android

This is the native Kotlin and Jetpack Compose client. It is an unsigned debug build that talks to
staging only. It holds the M0 skeleton (issue #12), the shell, Inbox and Tasks,
and the M2a Super Agent chat slice (issue #48), which follows the iOS slice (#44) on the same relay
contract and shared fixtures.

| Module | Contents |
|---|---|
| `:core` | Relay wire models (kotlinx.serialization, unknown keys ignored). Capability states fail closed. The chat transcript (history is the source of truth) and the per-chat draft store |
| `:network` | OkHttp relay client: `X-Request-Id` (UUIDv4) and W3C `traceparent` on every call, typed `RelayError`, chat sessions, history, abort and SSE through okhttp-sse |
| `:auth` | PKCE S256, sign-in through Custom Tabs, a Keystore-backed AES-GCM token store, single-flight refresh, revoke |
| `:app` | Four tabs (Chats, Inbox, Tasks, More), a bottom bar on compact widths and a rail on wider ones, EN/VI strings, colours from `shared/tokens`. The open workspace (`workspace/`), navigation (`navigation/`), and the stores and screens of each tab (`chat/`, `work/`, `ui/`) |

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

## Inbox and Tasks

The Inbox is one queue of command approvals and agent questions, those waiting for this person
first. A case that mirrors a command approval is listed once, as the approval. Tasks holds the
person's own tasks and, for owners and admins, the tasks their teams hand in for review.

- Every decision goes through `Decisions`: it reads the live item again, sends nothing when that is
  no longer what the person read, and takes one decision per item at a time. An approval or case
  decision carries the hash of the command or action that was on screen.
- Only the server's own new state reads as done. An outcome that is unknown says so and is never
  sent again by itself; when the person repeats the same decision, it keeps its idempotency key.
- An approve the server says may already have acted is not offered again. Deny stays available.
- A question with set options is answered in the chat it was asked in. The Inbox says so.
- Stopping a task needs an owner or admin, a server with `task_stop`, and the `workspace_controls`
  scope. Where one is missing, the task says which.
- A task links to its chat and run only when the server names them.

## Chat

The Chats tab opens only when the workspace's `chat` capability is exactly `on`. `ChatStore` owns
the list and every open `ChatConversation` while the workspace is open, so a reply keeps streaming
when its screen is left and two chats can reply at once; stopping one aborts only its own `session_key`
and `run_id`. Drafts are written through on every change to `noBackupFilesDir/chat-drafts.json`, so
they survive process death, and are removed whenever the sign-in ends.

A turn whose outcome is unknown (the stream dropped, `chat.error` with `turn_accepted`, or a request
that may have left the device, including any 5xx) is never resent. Coming back to the chat, or Retry,
first asks the relay whether a run is still going (`capabilities.supports.session_run_status`). While
one is, the outcome stays open. Then the history is read again: if it holds more of the person's
messages than before the turn, the turn landed; otherwise the text goes back into the composer. A new chat that never received its session key cannot be read back, so it points
to the chat list instead. Each turn carries a token, so a superseded run or a late history read
cannot end or trim the next turn. Unit tests for this logic are in `app/src/test/.../chat/`.

History cursors are opaque: they are only sent back and compared for equality. Reading ends when the
next cursor stops moving; a chat longer than one load says so and reads on when asked.

- **Consent.** Nothing the person writes or picks is sent before they agree. `AiConsentStore` keeps
  the answer per server and workspace, and signing out removes it.
- **Attachments** use the system photo and document pickers, so the app asks for no storage
  permission. At most 10 files of 10 MB each go with a message (`ChatAttachments`).
- **Delivered files** open only from a relay file path, through the relay, into
  `cacheDir/chat-files`. That folder is the only path the `FileProvider` shares, and only one file at
  a time, read-only. A type that could run something can only be saved. Closing the workspace or
  signing out empties the folder.
- **Links.** Only `http` and `https` open. A link whose words name another site first shows where it
  really goes.
- **Suggestions** (`ChatSuggestion`) are fixed texts chosen by local rules. They fill the composer and
  never send.
- **Report this answer** is on every agent answer. The relay has no feedback route, so the person
  sees the exact text, chooses what it includes, and the app copies it and opens the public contact
  page. Nothing is sent by the app.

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
