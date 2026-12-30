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
- A screen opens on the tab the person is in, so Back returns to the list, search or task it came
  from. A task leads to its chat and run, an approval to its chat and a case to its run; search leads
  to documents, agents, tasks and team tasks; an agent leads to a new chat with it.
- A tab or route whose capability is not exactly `on` explains why in one sentence.

The app switcher never shows the app's content. Screens that show approvals call `SecureScreen()`,
which also blocks screenshots. Views that several areas use, such as the one `ConfirmDialog`, are in
`ui/SharedViews.kt`. Strings are in one file per area (`strings_chat.xml`,
`strings_work.xml`, `strings_more.xml`), in English and Vietnamese. `res/xml/locales_config.xml` lists
the same languages, so Android offers them for this app alone. Dates, times and amounts use
`appLocale()`, the language whose words are on the screen, never the device's own.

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

## Pause all

Every tab's header and More open the Automations screen while the server's `/meta` has
`automation_controls` (stores in `automation/`, screens in `ui/automation/`). It shows what is
running and today's spend; owners and admins pause and resume after confirming. Each action has a
new idempotency key, which only its own Retry sends again, and the status is read after every write.
A daily limit the server could not read is shown as not known, never as no limit. The consent
question names the workspace's AI processor and fallbacks when `capabilities.ai_processor` does, says
there are others it cannot name with `other_providers`, and names nobody otherwise. A member whose
status carries no spend is told it is not shown.

## Chat

The Chats tab opens only when the workspace's `chat` capability is exactly `on`. `ChatStore` owns
the list and every open `ChatConversation` while the workspace is open, so a reply keeps streaming
when its screen is left and two chats can reply at once; stopping one aborts only its own `session_key`
and `run_id`. Drafts are written through on every change to `noBackupFilesDir/chat-drafts.json`, so
they survive process death, and are removed whenever the sign-in ends.

A message leaves the composer and enters the same file in one write, and stays there until its
outcome is known. A chat keeps all of them in order, so the person can write on while an earlier one
is undecided, and each is decided by itself. One that arrived is shown by history. One that did not is
back in the composer if that is empty, and otherwise above it, to copy, put into the composer or
remove. After a relaunch or a workspace switch nothing else is sent in a chat until history has
decided about what was left open there. A chat keeps at most 20 such messages; then sending waits and
none is dropped. Closing the notice about a message, or stopping its reply, never drops the message:
one the chat did not take is handed back, and any other keeps its copy until history was read. A new
chat that was never named has no history, so its message stays above the composer until the person uses
or removes it. Each unnamed chat has its own entry in the file under a local id, which moves to the
session key once there is one, and "New chat" leads in turn to every one that still holds something.
Picked files are not kept on disk: after a relaunch they are attached again.

A turn whose outcome is unknown (the stream dropped, `chat.error` with `turn_accepted`, or a request
that may have left the device, including any 5xx) is never resent. Coming back to the chat, or
Retry, first asks the relay whether a run is still going
(`capabilities.supports.session_run_status`). While one is, the outcome stays open. Then the history
is read again: the turn landed if a message with its words was stored after those known before it, and
each stored message counts for one turn only (`ArrivedTurns`). Otherwise the person has the text back.
A new chat that never received its session key cannot be read back, so it points to the chat list
instead and keeps the text until the person lets it go. Each turn carries a token, so a
superseded run or a late history read cannot end or trim the next turn.

A stop always names its run, because an abort without `run_id` stops every run of the chat. A reply
stopped before `chat.started` has no id yet: only its stream is closed, and the live state is read. If
a run is going then, it is shown with its own Stop button. In a chat without a session key there is
nothing to read, and the server may still finish that reply. Unit tests for this logic are in `app/src/test/.../chat/`.

History cursors are opaque: they are only sent back and compared for equality. Reading ends when the
next cursor stops moving; a chat longer than one load says so and reads on when asked.

- **Consent.** Nothing the person writes or picks is sent before they agree. `AiConsentStore` keeps
  the answer per server and workspace, and signing out removes it. The answer covers the processors
  named when it was given: a new name, or `other_providers` appearing, asks again.
- **Attachments** use the system photo and document pickers, so the app asks for no storage
  permission. At most 10 files of 10 MB each go with a message (`ChatAttachments`).
- **Delivered files and the person's own attachments** open only from a relay file path, through the relay, into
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

### Setup cards

Where the server says `setup_actions` and the workspace's `actions` capability is `on`, a chat lists
its cards (`GET actions?session_key=`) below the messages (`ChatSetup`). The list is the one truth: it
is read when the chat is shown, when a reply ends or streams a card, after each answer, and while an
open card is on screen. A card is never answered from the stream. A sign-in without the scope is
shown a one-line prompt to sign in again in each chat, as it cannot tell whether a card waits.

A card whose kind or payload holds anything this build does not know is read-only and points to the
Dewee console. So does a secret request: a password or key is never typed into the app, and a console
link is followed only under the `console_origin` the server names. A member answers only an open
`choice_request`. A command is confirmed a second time, by its exact text. Answers and files are sent
only after the chat's AI consent.

A taken answer reaches the agent through its own turn (`chat/stream` with `setup_action_id` and no
message). Such a turn is never resent by the app. The card offers it again only while the list says
`continuation_owed`, including after the 409 reasons `continuation_sent`, `continuation_in_progress`
and `action_closed`.

### How a run ended

A run that was not seen to its end is described from `last_run` of the session status
(`supports.session_last_run`), and only when its `run_id` is the one followed here. An absent
`last_run` means unknown, never completed.
## Rooms and direct messages

The Chats tab offers **Rooms** only while the workspace's `collab` capability is exactly `on`; agents
are offered in them only while its `agent_adapter` child is. `RoomsStore` and `RoomConversation` are
in `rooms/`, screens in `ui/rooms/`. With chat off the Chats tab is the room list, and a sign-in made
before the server offered `collab` to phones is offered to sign in again.

- Nothing read from a room is written to the device; it lives in memory, and leaving a room drops it.
  The person's own unsent draft, and a send of unknown outcome with its `client_message_id`, are kept
  in `noBackupFilesDir/chat-drafts.json` under the workspace, so they survive process death. They are
  removed on sign-out, on lost access to the room or workspace.
- A group or direct message is created by `RoomsStore`, not by the screen, so a recreated screen
  cannot make a second one.
- A room asks for what is new only while it is on screen: every 3 seconds, backing off to 30 after
  failures. Lost access, an expired cursor (410) or a new `policy_epoch` drops everything read.
- A send whose outcome is unknown is retried only by the person, with the identical request and
  `client_message_id`, after the newest messages were read.
- A draft keeps its words together with who may read them, so a private one is never offered again as
  a public one.
- The first message that agents can read asks for the same AI data consent as a chat.
- An owner or admin changes a group's name, topic and visibility (`rooms/update`, never for a direct
  message). Only changed fields are sent with the room's `version`, so a change made meanwhile is
  refused and shown instead of being overwritten. Visibility is stored by the Gateway; reading and
  writing need membership either way, and the screen says so.

## More

The More tab holds search, usage, agents, knowledge, connectors, calendars and tables, the activity
log, devices and features, each shown
only when its capability is `on` or a new sign-in would turn it on. The account screens (privacy,
account deletion, support, about, licences) need no workspace. The sign-in screen links to the web
pages for privacy, support and account deletion. Stores are in `more/`, screens in `ui/more/`.

- Owners and admins create agents, change an agent's tools and set human oversight
  (`agents/AgentAdminStore`). Each change keeps one idempotency key; when the server answers with a
  pending approval, the same change is sent again with its id and key once the person says it was
  decided. An unfinished change (body, key and approval id, no secrets) is kept beside the drafts
  under its workspace, so it survives process death, and is removed on sign-out or when the
  workspace is lost. Retry is offered for a conflict only while the same change is still running.
  An owner or admin whose sign-in lacks `agents` sees the same entries, which lead to signing in again.
  The relay
  has no read of oversight rules, so the screen offers "ask a person first" and "use the workspace
  rule" and replaces existing rules only after saying so.
- Sign-in pages (connector reconnect, Google, the sheet picker) open in the system browser, and only
  when `core/HandoffLinks` accepts the host.
- The activity log reads older pages once; a refresh reads only the newest page.
- Usage and quota are read-only, and the app has no purchase or top-up link. With `caps_write`, an
  owner or admin adds, changes and removes spend caps (`more/SpendCapStore`). A cap is read again
  before it is changed or removed, only changed fields are sent, a removal is confirmed by the cap's
  name, and a create of unknown outcome is never sent again. New caps cover the whole workspace, and
  the limit of one agent's own budget is not edited here.
- With `document_create`, a member adds a document to an agent's knowledge (`more/NewDocumentStore`),
  also without permission to browse it; only an owner or admin may share it with the team. The draft
  and its `Idempotency-Key` are kept until the server answers. The first one asks for the AI consent.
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

### DevBoxes

DevBoxes are listed under More when the workspace's `devbox` capability allows it (`devbox/`,
`ui/devbox/`). A box shows its state, size and recent tasks; a state this build does not know is
shown as unknown, and a cut list says so.

- Wake, sleep and stop appear only when `supports.devbox_control` and the `devbox_control`
  capability are on and the box says `can_control`. A sign-in without the scope is offered to sign
  in again.
- Each action carries the `revision` last read. `interrupt_tasks` is sent only after the person
  confirmed a `devbox_tasks_running` refusal, with the revision they acted on.
- Nothing is sent again by itself. After a refusal or a lost answer the box is read before another
  action is offered. A box that is starting is read every few seconds while it is on screen, for at
  most ten minutes.

`SignInScopes` in `:auth` lists the scopes a sign-in asks for;
[AUTH-SYNC.md](../docs/AUTH-SYNC.md) explains why newer ones depend on the server. `actions`,
`devbox`, `devbox_control` and `collab` follow the `/meta` switches `setup_actions`, `devbox`,
`devbox_control` and `collab_mobile`. `agents`, `activity` and `workspace_controls` have no switch and
are asked for once a capabilities answer of that server spoke of them (`KnownServer`).

## Adding a feature

- Wire models go in `:core`, relay calls in their own `…Routes.kt` file in `:network`. The capability
  groups (`CapabilityGroup`) and `/meta` switches (`RelaySupports`) are already declared.
- Stores go in their own package in `:app`, screens in one under `ui/`, and are created in
  `WorkspaceFeatures`.
- A screen is a route: a case of `AppRoute`, or of `MoreRoute` in `navigation/MoreRoutes.kt` when More
  lists it. A new `AppRoute` also names its group in `AppRoute.capability` (`ui/ShellModel.kt`) and is
  drawn in `RouteContent`. A new `MoreRoute` needs `ENTRIES` and `capabilityGroup` in
  `more/MoreEntries.kt`, its title and line in `ui/more/MoreScreen.kt`, and `MoreRouteContent`.
- Strings go in a file of the feature's own, `strings_<feature>.xml`, in both `values/` and
  `values-vi/`.

## Build

You need JDK 17 for the build and JDK 21 for the app's unit tests, which Gradle finds by itself when
both are installed. The wrapper downloads Gradle 9.6.0 and checks its SHA-256.

```sh
cd android
./gradlew assembleDebug :core:test :network:test testDebugUnitTest lint
```

`.github/workflows/android.yml` runs the same commands on `ubuntu-latest`. Unit tests read the
shared fixtures in `tests/conformance/` and `shared/tokens/dewee-tokens.json` in place.

### Screen tests

`app/src/test/.../screens/` runs the real app on the JVM with Robolectric. `FakeServer` answers the
app's own HTTP client from `SampleWorkspace`, whose content is invented, so nothing leaves the process.
`ScreenRobot` reads and taps what a person would, and `Scene` names each state worth checking. A new
screen gets a scene, a test of what it does, and a look at how it is drawn:

```sh
./gradlew :app:testDebugUnitTest --tests '*ScreenRenderTest*' -Pdewee.screenshotDir=/tmp/dewee-screens
```

This writes every scene as images: phone in light English, dark Vietnamese and Vietnamese at double
text size, and tablet in English. They are for review and are never committed. Without the property
the same test still runs every scene in all four looks, writes nothing, and fails on text that is cut
off or left untranslated and on buttons that are unnamed or too small to hit.

`StoreScreenshotTest` takes the Google Play screenshots in the same way; [how and when](../docs/store/screenshots.md).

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
