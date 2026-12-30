# Dewee iOS

Native SwiftUI client for the Dewee client relay (`/api/client/v1`). iOS/iPadOS 17.4+. Unsigned
debug builds only; signing and store work are owner gates (see `docs/RELEASE.md`).

## Layout

| Path | Role |
|---|---|
| `project.yml` | XcodeGen spec. The `.xcodeproj` and `Dewee/Info.plist` are generated, not committed. |
| `Config/Base.xcconfig` | Settings shared by both configurations, no secrets: relay base URL (placeholder `.invalid` host), the staging OAuth client `dewee-ios`, its redirect host and Universal Link redirect, and the https support and privacy-policy pages (`https://dewee.sh/contact`, `https://dewee.sh/privacy`; More leaves out a page whose address is not https). |
| `Config/Debug.xcconfig` | Run and test. Put the staging relay in an untracked `Config/Local.xcconfig`; never point it at production. |
| `Config/Release.xcconfig` | Archives. Its server comes from an untracked `Config/Release.local.xcconfig`; `Local.xcconfig` is not read. |
| `Config/check-release-config.sh` | Build phase that stops an archive whose server settings cannot work, such as a placeholder host. |
| `Packages/DeweeCore` | Wire models (group and direct messages, meta, workspaces, capabilities, error envelope, chat stream events, sessions, chat history, abort), design tokens, the chat transcript reducer, the Markdown/code-fence splitter and the per-chat draft store. Tolerant of unknown fields; unknown capability states fail closed. `DeweeTestSupport` loads `tests/conformance/`. |
| `Packages/DeweeNetworking` | `RelayClient` over `URLSession` (ephemeral, no cache), `X-Request-Id` + W3C `traceparent` on every call, typed `RelayError` with request id, byte-level SSE parser. |
| `Packages/DeweeAuth` | PKCE S256, `ASWebAuthenticationSession` (https callback, iOS 17.4+), Keychain store (`AfterFirstUnlockThisDeviceOnly`, no sync), single-flight refresh `AuthSession`, revoke on sign-out, `SessionScope`. |
| `Packages/DeweeFeatures` | Everything between the relay client and the views, compiled and tested on Linux too. `Shell/`: `WorkspaceShell` (account, workspaces, the open one), `OpenWorkspace` (one `WorkspaceContext`, feature flags and the feature stores that live and end with it), routes, `LiveRead`. `Inbox/` and `Tasks/`: the stores and decision rules of those tabs. `Work/`: `DecisionReview`, the one way an answer is sent: read again right before sending, never sent twice as new, checked live when its outcome is unknown. `Chat/`: the chats store, one conversation, attachments, delivered files, run status, Markdown, suggestions and the answer report. `More/`: which entries More offers, usage and spend caps, devices and revocation, knowledge, workspace search, connectors, feature flags, account deletion and the diagnostics text. `DevBox/`: the DevBox list, wake, sleep and stop. |
| `Dewee/` | App: four tabs, Chats, Inbox, Tasks and More, as a tab bar, or at regular width a `NavigationSplitView` with the tab's list beside what is open (`StepLink` rows, one `ShellNavigator` path for both layouts), EN/VI String Catalog, empty/offline/error states. `Shell/`: tabs and navigation, `WorkspaceGate` (every state before a workspace is usable, and one sentence for a feature that is not on), the privacy cover shown while the app is inactive. `Inbox/`: what needs an answer, one approval, one agent request, own requests decided recently. `Tasks/`: own tasks, one task and its stop, team tasks and their review, one run. `Work/`: the routes and decision views both share. `Settings/`, the first screen of More: account (person, server and workspaces of the sign-in, sign out confirmed by name), Privacy and AI, Help and support with the details to copy, and the AI consent prompt. `More/`: search, knowledge, agents, connectors, usage, devices, workspace features, account deletion, about and licence. `DevBox/`: DevBox list, one box and its tasks, the controls. `Chat/`: Super Agent chat gated on the workspace's `chat` capability (anything but `on` stays closed), own chats list, agent choice, photos and files, delivered files in Quick Look, Markdown, history, stop, retry, per-chat drafts, "Report this answer". |
| `DeweeTests/` | Hosted unit tests: server states, sign-in and sign-out (drafts, AI answers and account deletion belong to one sign-in), bundled config, tokens, Vietnamese catalog, Keychain round trip, navigation between tabs. Stores and rules are tested in the packages. `Screens/` renders the app with synthetic data (below). |

Tests read the shared synthetic fixtures in `tests/conformance/fixtures/` in place.
Wire models are hand-written against the published relay schema (contract `2026-12-16`, pinned in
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

### Pictures of every screen

`DeweeTests/Screens/` puts the real root view, stores and relay client in a window of the test host and
answers their requests in memory: `FakeRelay` is the transport and `SampleWorkspace` the synthetic
workspace, in English or Vietnamese. None of it is in the app. After a simulator build, one run saves
every screen for one device, language, appearance and text size in `build/screens/<name>/`:

```sh
scripts/render-screens.sh <simulator udid> iphone-dark-vi vi dark large ScreenRenderTests
```

CI makes four such runs (iPhone light in English, dark in Vietnamese and at an accessibility text size
in Vietnamese; iPad landscape in English with `WidthClassTests`) and keeps the pictures for three days
as the artifact `ios-screens`. The artifact is public like the repository, so the sample never holds
real data. Look at the pictures when you change a view: a run only fails when a screen does not show
what it should. In a plain `xcodebuild test` these tests are skipped.

`StoreScreenshotTests` takes the App Store screenshots the same way, upright on both devices, in the runs
`store-*` of the same artifact ([docs/store/screenshots.md](../docs/store/screenshots.md)).

## Chat

Each chat owns its stream, run id and draft, so opening chat B while A replies leaves A running,
and stopping B sends `chat/abort` with B's own `session_key` and `run_id` only. The stream lives in
the app's chat store, not in a view, because the relay aborts a run whose client disconnects.
A turn the Gateway may already have accepted (`chat.error` with `turn_accepted`, or a stream that
ends without a terminal frame) is never resent: retry reads history and gives the text back to the
person only if the turn did not land. A new chat opened from the list before its session key arrived
stays one conversation: the one that follows the reply takes over the text and files of the other. A run and its history read-back act only while their turn
is the latest, so a finished turn never ends or trims the next one. Drafts are kept per chat in
Application Support with complete file protection, and every draft is removed when a signed-in session ends,
including one the server ended (not when a stored sign-in cannot be read yet).

A message leaves the composer and enters the same file as a sent turn in one write, and stays there
until its outcome is known, whatever is sent after it. Each one is decided by itself: history settles
those it holds, one stored message for one sent message (one the Gateway cut at its size limit counts
when the sent text starts with the part it kept), and the others come back, into the composer
when that is empty and otherwise above it with Copy, "Use this message" and Remove. The app never sends
one again. After a relaunch or a workspace switch nothing is sent in that chat until the undecided ones
are looked up. A first message whose chat was never named cannot be looked up, so it stays above the
composer until the person decides. At most 20 are kept: then sending waits, writing goes on, and none is
dropped. Picked files are kept in memory only; after a relaunch they are attached again. A stopped
message and one whose notice was closed are kept in the same way until history was read. A draft file
that cannot be read yet, because the device is locked, is never written over.

Stopping again after an unconfirmed stop names the run that was stopped, never a newer one. When a reply is
stopped before it has an id, its stream is closed and no abort is sent, since one that names no run stops
whatever the chat runs, also for another device: the app asks what is running, and a run that is going is
shown with its own Stop. Only a server that cannot say what runs gets one abort without a run.

Coming back to the foreground, and every retry, first reads the run's status and the history, so a
reply finished elsewhere appears and an accepted turn is never sent twice. History cursors are opaque:
the app sends one back unchanged and never reads meaning into it.

Photos and files come from the system pickers, so no permission is asked. They are read into memory,
uploaded only on Send and only after the AI consent, at most 10 per message and 10 MB each. A file an
agent delivered is fetched through the relay each time it is opened, shown in Quick Look only when its
type is passive (pictures, PDF, plain text), and its copy is removed when it is closed. A file the person attached
opens the same way when history gives its reference and the workspace reports `own_attachments`;
otherwise only its name shows.

"Report this answer" is on every agent answer. The relay has no feedback route, so the app shows the
exact text, with nothing from the chat in it unless the person adds it, then copies it and opens the
support page or hands it to the share sheet. Suggestions follow fixed local rules; no model is called.

## Setup cards and how a reply ended

A setup card (`dewee.ui-action.v1`) is answered only as `GET actions?session_key=` lists it, never as
a stream showed it. A question, a command preview, a connection test and a file request have fields;
every other kind, and a card with a field this app does not know, is read-only and links to the chat
on the server's console. The app never sends a password or a key. An answer is sent once per press;
when its outcome is unknown the card is read again before the person may decide. The agent then gets
the answer in a chat turn with `setup_action_id` and no message, and that turn is offered again only
while the list says `continuation_owed`. Answering waits for the same AI consent as a message.

A reply followed without its stream says how it ended only from `last_run` of the same `run_id`
(`session_last_run`). Without it the app says it cannot tell, never that the reply finished.

## Background work

On a server whose `/meta` names `automation_controls`, every tab (and a chat on a phone) has one button
for the workspace's background work: its state, today's spend and daily limit, and Pause all or Resume.
It is not shown while the workspace has the controls switched off. A member reads; owners and admins
change. A pause is asked once. Each action gets a new idempotency key; after an unclear answer the state
is read, and only "Try again" repeats the request with the same key. A limit the server could not read is
never shown as no limit.

## Group and direct messages

Under Chats, where the workspace reports `collab` as `on`; agents take part only with its
`agent_adapter` child. A sign-in made before the server offered `collab` to phones says to sign in
again. An open room is read once and then followed with `sync` every 3 seconds while it is on screen
and the app is in front, backing off to 30 seconds while the server cannot answer. Messages are kept
in memory only: leaving the room drops them, and lost access, an expired cursor (410) or a changed
`policy_epoch` purges them before anything is read again. Drafts are kept in memory only too, since a
restored one could lose whom it was meant for. A send whose outcome is unknown is retried only as the
same message with the same `client_message_id`, after looking whether it arrived. A public message in a
group with agents asks for the AI consent first. An owner or admin changes a group's name, topic and
visibility (`rooms/update`, never for a direct message); only changed fields are sent with the room's
`version`, so a change made meanwhile is refused and shown. Visibility is stored by the Gateway;
reading and writing need membership either way, and the screen says so.

## Shell

`WorkspaceShell` reads the account, the workspaces and the open workspace's capabilities once and
shares them. Switching workspace closes the old one first: its stores stop, its answers still under
way are dropped and its screens are left. Coming back to the foreground refreshes the shell and then
every store of the open workspace. A feature store conforms to `WorkspaceStore` and is created with
`open.store { ... }`; a screen opens another one with `ShellNavigator.open(_:)`. A new sign-in asks
for the scopes of `SignInScopes`: a fixed set every server knows; `devices` and `search` where `/meta`
offers workspace search; `actions`, `devbox`, `devbox_control` and `collab` where `/meta` names them
(`setup_actions`, `devbox`, `devbox_control`, `collab_mobile`); `knowledge_write` and `usage_write` where
`/meta` names them; `workspace_controls` also where `/meta`
names `automation_controls`; and `workspace_controls`, `agents` and
`activity`, which `/meta` does not speak of, once this server has reported those features
(`KnownServerScopes`). A
sign-in without a scope says so on the screens that need it until the person signs out and in again, so
workspace features and stopping a task open with the second sign-in on a server new to the device.

## Adding a feature

| What | Where |
|---|---|
| Wire models | A new file in `Packages/DeweeCore`. Capability groups are `CapabilityGroup` (`Workspace.swift`), server support is `RelayMeta.Supports`. |
| Network calls | A new `RelayClient+<Feature>.swift` in `Packages/DeweeNetworking`, and the calls a store needs on `WorkspaceRelay` (`Packages/DeweeFeatures`). |
| Store and rules | A directory `Packages/DeweeFeatures/Sources/DeweeFeatures/<Feature>/`. |
| Screens | A directory `Dewee/<Feature>/`. |
| A screen under More | A case in `MoreEntry` (its capability and `SignInScope`), then title, icon and screen in `Dewee/More/MoreEntryScreen.swift`; More lists it by itself. |
| Screens opened from it | The feature's own route enum, carried by one case of `MoreRoute` (`Dewee/Shell/MoreRoute.swift`). |
| Something another tab opens | `AppRoute` (`Packages/DeweeFeatures/.../Shell/ShellRoute.swift`). |
| Text | The feature's own catalog `Dewee/Resources/<Feature>.xcstrings`, English and Vietnamese, read with `Text("…", tableName: "<Feature>")` or `String(localized: "…", table: "<Feature>")`. XcodeGen picks the file up. A bare `LocalizedStringKey` (such as `MoreEntry.title`) reads `Localizable.xcstrings` only. |

## More

More lists a workspace feature only while the server reports it `on`; Usage, Devices and the others
check again when they open. When one is missing only because this sign-in has no permission for it, More
says to sign in again. Usage links to no purchase.

Owners and admins add, change and delete spend caps where the workspace reports `usage` child
`caps_write`. A new cap covers the whole workspace; caps that follow an agent's monthly budget are
read-only. The routes take no idempotency key: a new cap is never sent again after an unclear answer,
and a change or delete is sent only when the cap, read just before, is still the one shown. Delete asks
by name.

A text document is added under Knowledge where the workspace reports `knowledge` child
`document_create`, also to someone who may not browse the documents. Each document keeps one
idempotency key for as long as the same text is tried again. The draft is held in memory while the
workspace is open and is not written to disk; the first one asks for the AI consent.

A question with set options is answered from the Inbox when the case detail carries `choice`, which the
server sends only to the person asked; option ids are never shown. A run links to its trace when the
timeline names `trace_id` and Activity is on.

Revoking a device or access and changing a feature are confirmed first, and the result shown is the
server's. A request whose answer is unclear is repeated only with the same idempotency key, or not
at all until the live state was read. Account deletion has no idempotency key, so an unclear request
is never sent again by itself. Deletion works without a workspace; signed out, the same screen links
to `https://dewee.sh/delete-account`. The details in Help and support are built by `DiagnosticsText`
from named facts only: no token, email, name, workspace name or message.

DevBoxes (`devbox`) lists boxes, one box and its recent tasks; reading never wakes one. Wake, sleep
and stop show only with `devbox_control` and a box that says `can_control`. Each press is sent once
with the box's `revision`, also after a refused token. Running work is interrupted only after the
person confirms a `devbox_tasks_running` answer. After a refusal or an unknown result the box is read
again before anything is offered, and a woken box is read every 5 seconds until it is ready or
failed, for up to 10 minutes while its screen is up.
Owners and admins create agents and change their tools and human oversight from Agents. Each of these
may wait for approval: the request is kept with its idempotency key and sent again with the approval
id once the case is approved, and nothing is reported done before the server says so. Waiting requests
are held in memory only; after a relaunch the approval stays in the inbox and the change is sent anew.
The client API has no read of the current oversight settings, so the app saves over an unset one and
asks before replacing anything else.

Signing a connector in again, connecting Google and choosing a spreadsheet happen in the system
browser. A console link is opened only on `meta.console_origin`, Google sign-in only on
`accounts.google.com`, and every link only over HTTPS. What happened is read from the server when the
person comes back.

Installed skills and the activity log are read-only; activity rows open their trace. Knowledge links
to the people, places and things it names.

## AI consent

Before the first message in a workspace leaves the device, one screen explains in plain words that
what the person types and the files they add are sent to the AI model their workspace uses. "Allow and send" sends the
message already written; "Not now" keeps it in the composer and sends nothing. When the server names the workspace's AI processor
(`ai_processor` in the capabilities, with any fallbacks), the screen and Privacy and AI name them, and
say there are others they cannot name with `other_providers`; otherwise nobody is named. A yes covers
the processors named when it was given, so a new name, or `other_providers` appearing, asks again. The answer is kept
per workspace and server, can be changed in More under Privacy and AI, and is removed with the
drafts when the sign-in ends, so the next account on the device is asked again. The account id
from `GET /me` guards the same boundary: when a sign-in turns out to belong to someone else than the
last one did, drafts and answers are removed before anything is shown. This is a prompt, not a policy: the Gateway still decides what a model may receive and checks every call.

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

- The app needs iOS 17.4: `ASWebAuthenticationSession` cannot return to an https callback before
  that, and the relay refuses a custom scheme. The deployment target is 17.4.
- End-to-end sign-in needs a signed build: the Universal Link only opens the app when the server's
  `apple-app-site-association` names the app (`BX6AY8FKFQ.com.nextlevelbuilder.dewee`; the team is
  `DEVELOPMENT_TEAM` in `project.yml`). The relay must also be on `staging.app.dewee.sh`, set in `Config/Local.xcconfig`.
