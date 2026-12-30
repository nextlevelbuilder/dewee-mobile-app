# Mobile UI screen map & milestone gating

Maps the iOS & Android UI design baseline (`docs/Dewee Mobile UI (iOS & Android)/`) to the progressive delivery roadmap (`M0`–`M8`) and `CapabilityMap` gates. **No screen outside an active milestone's scope may ship with fake backend behavior.**

## Design-to-engineering alignment rules

1. **V1 navigation is 4 tabs:** `Chats`, `Inbox`, `Tasks`, `More` (`PRD.md`, `UX-AX-STANDARDS.md`). `Mini-app` stays inside `More` (or dynamically adds a 5th tab only when `capabilities.apps == on` at M4+ and verified at 200% font scale).
2. **Lock-screen privacy is non-negotiable:** Default push notifications show generic localized text only and **never** expose private amounts, customer names, message previews, or direct `Approve`/`Deny` buttons on a locked screen (`NOTIFICATIONS.md`, `SECURITY.md`).
3. **Trusted OS auth only:** `SignIn` illustrates the OS system browser sheet (`ASWebAuthenticationSession` / Android Custom Tabs), never an embedded WebView. V1 sign-in targets existing entitled accounts only (in-app account creation moves to V2 M6 alongside mandatory in-app account deletion).
4. **Memory-first honesty (MD09):** Local full-text search ("On this device") and "7-day encrypted offline cache" settings remain gated until encrypted SQLite passes M2a/M2b profiling and security review (ADR 0005).
5. **Tokens, hit targets & localization:** Both platforms consume `shared/tokens/dewee-tokens.json` (explicit Display-P3/sRGB Light *"Giấy"* and Dark *"Đèn dầu"* tokens, zero CSS filter hacks). All interactive targets enforce `>= 44 pt` (iOS) / `>= 48 dp` (Android), horizontal action pairs and key-value rows stack vertically at Font Scale `>= 150%`, back labels stay 100% locale-consistent (`‹ Trò chuyện` in VI, `‹ Chats` in EN), and filter bars use scrollable chips rather than clipped 5-item segmented controls.
6. **Single Job-to-be-Done tabs:** `Chats` (converse/delegate), `Inbox` (Zero-Inbox actionable queue waiting on YOU — no cross-tab `Tasks` filter, red badge reserved for Inbox, swipe-to-Snooze only), `Tasks` (global progress/history), `More` (workspace/agents/settings).

## Screen-to-milestone matrix

| # | Artboard | Target gate | Capability key | Engineering & gating notes |
|---|---|---|---|---|
| 32 | `Platform` | **M0** | Core shell | Source spec for `shared/tokens/dewee-tokens.json` and iOS vs Android idiomatic component mapping; 4-tab V1 baseline |
| 01 | `Main` | **M0 / M1** | Core shell | Entry to Dewee Cloud sign-in, Self-hosted server setup, and EN/VI toggle; gate invite button if `#3228` requires new provisioning |
| 02, 02a, 02b | `SignIn`, `Server`, `ServerSignIn` | **M1** | `auth` | OS Auth Session (not WebView); Self-hosted HTTPS discovery, version check, QR scan, MDM/Enterprise CA guidance (no cert bypass); V1 existing-account copy |
| 03 | `Workspace` | **M1** | `workspaces` | Workspace picker with recency & readiness; hide/gate "Create workspace" (M6) and partner invites (M7) in V1 |
| 29 | `Settings` | **M1 / M3** | Core shell | Account/server switcher, biometric app lock, notifications, theme, EN/VI, redacted diagnostics preview (`request_id`/`trace_id`), logout; gate 7-day offline cache until SQLite promoted; in-app Account Deletion ships in iOS 1.0 (owner decision 2026-12-14, depends on dewee#4259) |
| 33 | `Controls` | **M3** | Owner controls | Today's spend vs daily limit, **Pause all / Resume**, workspace feature flags with plain description and risk note (owner toggles; system flags read-only) |
| 34 | `DeleteAccount` | **iOS 1.0** | Account | Consequences in plain language, ownership transfer first, 30-day grace with cancel, typed confirmation; Gateway-owned via dewee#4259 |
| 35 | `Consent` | **L0 / AI lanes** | Privacy | Per-user first-use consent for microphone, camera, screen and new data processors, naming the processor |
| 31 | `States` | **M1 / M2a** | Core shell | Offline queue, failed send, `Unknown (Reconciling)`, removed-from-room local purge, expired session keeping drafts, force-update prompt, already-resolved approval, unready V1 workspace, empty inbox |
| 06 | `Chats` | **M2a → M2b** | `chat`, `rooms` | M2a shows Super Agent & existing sessions; M2b enables Rooms/DM tabs via horizontal scrollable filter chips |
| 06a | `AgentChat` | **M2a** | `chat` | 1-1 Super Agent streaming chat: block-level Markdown/code, semantic collapsed thinking/tool line, 5 s server-run reassurance, Stop button, Jump-to-latest pill, Voice-to-Draft mic, post-response action strip (`Copy / Task / 👍👎`), `Unknown (Reconciling)` delivery state |
| 07, 08, 09, 11, 12 | `Room`, `Thread`, `Composer`, `Search`, `NewRoom` | **M2a / M2b** | `rooms`, `search` | `Composer` (`@agent` / slash commands) shared across M2a/M2b; `Room`, `Thread`, `NewRoom` land in M2b (`#3230`); `Search` uses server + in-memory cache until SQLite FTS is approved |
| 07a, 28 | `MediaReview`, `ShareExt` | **M2c (Optional)** | `attachments` | Voice recorder + destination/scope review + scan/quarantine states; iOS Share Extension stages to protected App Group and hands off to Main App (no token refresh in extension) |
| 05, 13, 14, 15*, 16, 17, 26 | `Notify`, `Inbox`, `Approve`, `Task`*, `Review`, `Tasks`, `Lock` | **M3** | `inbox`, `tasks`, `approvals` | Quiet notification preferences; `Inbox` Zero-Inbox queue (no cross-tab `Tasks` link, Triage *"Next item"* flow); `Approve` trusted native UI + anti-mis-tap spacing + Quick-Reason sheet on Reject + optional local step-up biometrics; `Review` with agent self-check list + `v1 → v2` revision summary + Quick-Reason on Request revision; `Lock` uses generic hidden content by default with **no** lock-screen Deny/Approve buttons; *MCP Form inside `Task` is gated to M4 |
| 10, 22, 23 | `AppSheet`, `AppStore`, `AppInstall` | **M4 (Optional)** | `apps`, `plugins` | Isolated WebView sandbox & permission diff review; lives under `More` unless `capabilities.apps == on` |
| 04, 20, 30 | `Setup`, `Knowledge`, `Admin` | **M6 (V2)** | `onboarding`, `knowledge`, `members`, `usage` | Full Setup Concierge (`#3229`), Knowledge/AgentWiki, member management, read-only usage/budget (no external checkout CTA) |
| 18, 19 | `More`, `Agent` | **M1–M3 → M6–M7** | `agents` | V1 displays only entries whose capability is `on` (account, agents, settings, notifications, support); hides/gates V2–V3 rows until active |
| 21, 24, 25 | `DevBox`, `Devices`, `Shared` | **M7 (V3)** | `workbench`, `computer-use`, `shared-rooms` | Shown as unavailable (capability not `on`) until upstream gates pass; `Devices` keeps high-priority Emergency Stop and confirms phone is never remotely controlled |
| 27 | `Live` | **M8 (V4)** | Native extras | Live Activity, Ongoing Notification, WidgetKit / Glance; mandatory lock-screen redaction (`privacySensitive()`) |
| T1, T2 | `TabletChat`, `TabletInboxApprove` | **M0 / M2a / M3** | Adaptive UI | iPadOS `NavigationSplitView` & Android two-pane `WindowSizeClass` (`1024×768` reference layout) |

## iOS: what the app draws

Every screen of the iPhone and iPad app and where it opens. Tabs and routes are in `ios/Dewee/Shell/RootView.swift`; the screens under More are in `MoreRoute` (`ios/Dewee/Settings/SettingsView.swift`). A tab or route whose capability is not usable shows one sentence that says why; More leaves such an entry out. [ios/README.md](../ios/README.md) explains the rules behind each area.

| Artboard | iOS screen | Opens from | Needs | What it leaves out |
|---|---|---|---|---|
| `Main`, `SignIn` | `SignInView` | Chats, Inbox and Tasks without a sign-in | None | Self-hosted server (`Server`, `ServerSignIn`), language toggle: the app follows the device language |
| `Workspace` | Workspace list in More, workspace menu in each tab | More, tabs | An account | Creating a workspace, partner invites |
| `Chats` | `ChatsHome`: `ChatsScreen`, and `RoomsList` under a filter | Tab | `chat`; rooms need `collab` and work with chat off | |
| `Room`, `NewRoom` | `RoomScreen`, `NewConversationSheet`, `RoomMembersSheet` | Chats | `collab`; agents need `agent_adapter` | Threads, files, search inside rooms |
| `AgentChat`, `Composer` | `ChatView` with setup cards (`SetupCardView`); sheets for AI data consent and reporting an answer; preview or hand-over of a delivered file | Chats, a task, the person's own approval request, an agent, Search | `chat`; answering a card needs `actions` | Voice to draft, slash commands, thumbs up or down (the relay has no feedback route) |
| `Consent` | `AIConsentView`; withdrawn in `PrivacyView` | First message in a workspace; More, Privacy and AI | None | Microphone, camera and screen: the app asks for none of them |
| `Inbox` | `InboxScreen`, `DecidedApprovalsScreen` | Tab, Inbox | `work` | Snooze |
| `Approve` | `ApprovalScreen`, `InteractionScreen` | Inbox | `work` | Biometric step-up |
| `Tasks` | `TasksScreen` | Tab | `work` | |
| `Task` | `TaskScreen`, `RunScreen` | Tasks, Search; a run from its task or agent request | `work`; stopping also needs owner or admin, `task_stop` and the `workspace_controls` scope | MCP forms ([#3232](https://github.com/nextlevelbuilder/dewee/issues/3232)) |
| `Review` | `TeamTaskScreen` in `TeamTasksList.swift` | Tasks, Search | `work`, owner or admin | Revision comparison |
| `More` | `SettingsView` | Tab | None; each workspace entry has its own capability | |
| `Search` | `WorkspaceSearchScreen` | More | `search` | Search on the device (rule 4) |
| `Agent` | `AgentsScreen`, `NewAgentScreen`, `ManageAgentScreen` | More; Search starts a chat with one | `chat`; creating and changing need `agents`, owner or admin | Editing an agent's model or instructions |
| `Knowledge` | `KnowledgeScreen`, `DocumentScreen` | More, Search | `knowledge` | Editing |
| `Admin` | `UsageScreen` | More | `usage` | Member management, changing a limit, any purchase link |
| `Controls` | `AutomationSheet` (Pause all, Resume, today's spend); `FeaturesScreen` | Every tab's toolbar; More, Workspace features | `automation_controls` in `/meta`; `feature_flags` with owner or admin | Changing the daily limit |
| `Devices` | `DevicesScreen` | More | `devices` | Remote control and Emergency Stop |
| `DevBox` | `DevBoxesScreen`, `DevBoxScreen` | More | `devbox`; wake, sleep and stop need `devbox_control` and a box that allows it | Terminal, files, creating a box |
| None | `ConnectorsScreen`, `ConnectorScreen`, `InstalledSkillsScreen` | More | `connectors`; reconnect and skills need owner or admin | Connecting a new one, installing a skill |
| None | `GoogleScreen`, `AddSheetScreen`, `SourceScreen` | More, Google and data | `sources` | Choosing columns of a sheet |
| None | `ActivityScreen`, `TraceScreen`, `EntitiesScreen` | More, Activity; Knowledge | `activity`; entities need `knowledge` | Filters |
| `Settings` | `PrivacyView`, `SupportView`, `AboutScreen`, sign out | More | None | App lock, notification settings, theme choice |
| `DeleteAccount` | `AccountDeletionScreen` | More, also without a workspace | An account | |
| `States` | Loading, empty, offline, refused and stale states in each screen; unknown outcomes in chats and decisions | Every screen | None | Offline send queue |
| `TabletChat`, `TabletInboxApprove` | At regular width: the tabs in a sidebar, the tab's list, and what is open from it side by side. With nothing open the last column says what to choose. A narrower window hides the sidebar; in a compact one the open item lies on top of its list again | Window size | None | |

These artboards have no iOS screen yet: `Thread` ([#3230](https://github.com/nextlevelbuilder/dewee/issues/3230)); `MediaReview`, `ShareExt` ([#3234](https://github.com/nextlevelbuilder/dewee/issues/3234)); `Notify`, `Lock`, `Live` ([#3345](https://github.com/nextlevelbuilder/dewee/issues/3345)); `AppSheet`, `AppStore`, `AppInstall` ([#3233](https://github.com/nextlevelbuilder/dewee/issues/3233)); `Setup` ([#3229](https://github.com/nextlevelbuilder/dewee/issues/3229)); `Shared` ([#3236](https://github.com/nextlevelbuilder/dewee/issues/3236)).

## Android: what the app draws

Every screen of the Android app and where it opens. Routes are in `navigation/AppRoute.kt` and `navigation/MoreRoutes.kt`; `RouteContent` in `ui/AppShell.kt` maps each to its screen. A tab or route whose capability is not exactly `on` shows one sentence that says why. [android/README.md](../android/README.md) explains the rules behind each area.

| Artboard | Android screen | Opens from | Needs | What it leaves out |
|---|---|---|---|---|
| `Main`, `SignIn` | Sign-in | No sign-in | None | Self-hosted server (`Server`, `ServerSignIn`), language toggle: the app follows the device language, or the one chosen for it in Android's settings |
| `Workspace` | Workspace list in More | More | An account | Creating a workspace, partner invites |
| `Chats` | Chats tab, `Rooms` | Tab | `chat`; rooms need `collab` and are the tab when chat is off | |
| `Room`, `NewRoom` | `Room`, `NewRoom`, `RoomMembers` | Chats | `collab`; agents need `agent_adapter` | Threads, files, search inside rooms |
| `AgentChat`, `Composer` | `Chat`, `NewChat` with setup cards; dialogs for AI data consent, links that name another site, reporting an answer; opening or saving a delivered file | Chats, a task, an approval, an agent | `chat`; answering a card needs `actions` | Voice to draft, slash commands, thumbs up or down (the relay has no feedback route) |
| `Consent` | AI data consent dialog; withdrawn under Privacy | First message, Privacy | None | Microphone, camera and screen: the app asks for none of them |
| `Inbox` | Inbox tab, `DecidedApprovals` | Tab, Inbox | `work` | Snooze |
| `Approve` | `Approval`, `Case` (also private choices) | Inbox | `work` | Biometric step-up |
| `Tasks` | Tasks tab | Tab | `work` | |
| `Task` | `Task`, `Run` | Tasks, Search; a run from its task or case, a trace from a run that names one | `work`; stopping also needs owner or admin, `task_stop` and the `workspace_controls` scope | MCP forms ([#3232](https://github.com/nextlevelbuilder/dewee/issues/3232)) |
| `Review` | `TeamTask` | Tasks, Search | `work`, owner or admin | Revision comparison |
| `More` | More tab | Tab | None; each entry has its own capability | |
| `Search` | `Search` | More | `search` | Search on the device (rule 4) |
| `Agent` | `Agents`, `Agent` | More, Search | `chat` | Editing an agent's model or instructions |
| None | `NewAgent`, `AgentTools`, `AgentOversight` | `Agents`, `Agent` | `agents`, owner or admin | Finer tool and oversight rules |
| `Knowledge` | `Knowledge`, `Document`, `Entities`, `NewDocument` | More, Search | `knowledge`; adding needs `document_create` and works without browsing | Editing, the graph drawing |
| `Admin` | `Usage` (with spend cap changes) | More | `usage`; changing a cap needs `caps_write` | Member management, caps on one agent or model, any purchase link |
| `Controls` | `Automations` (Pause all, Resume, today's spend); `Features` | Every tab's header and More; More | `automation_controls` in `/meta`; `feature_flags` with owner or admin | Changing the daily limit |
| `Devices` | `Devices` | More | `devices` | Remote control and Emergency Stop |
| `DevBox` | `DevBoxes`, `DevBox` | More | `devbox`; wake, sleep and stop need `devbox_control` and a box that allows it | Terminal, files, creating a box |
| None | `Connectors`, `Connector`, `Skills` | More | `connectors`; reconnect and skills need owner or admin | Connecting a new one, installing a skill |
| None | `Sources`, `Source` | More | `sources` | Choosing columns of a sheet |
| None | `Activity`, `Trace` | More | `activity` | Filters |
| `Settings` | `Privacy`, `Support`, `About`, `Licences`, sign out | More | None | App lock, notification settings, theme choice |
| `DeleteAccount` | `AccountDeletion` | More, also without a workspace | An account | |
| `States` | Loading, empty, offline, refused and stale states in each screen; unknown outcomes in chats and decisions | Every screen | None | Offline send queue |
| `TabletChat`, `TabletInboxApprove` | Navigation rail from medium width; list and detail side by side at expanded width | Window size | None | |

These artboards have no Android screen yet: `Thread` ([#3230](https://github.com/nextlevelbuilder/dewee/issues/3230)); `MediaReview`, `ShareExt` ([#3234](https://github.com/nextlevelbuilder/dewee/issues/3234)); `Notify`, `Lock`, `Live` ([#3345](https://github.com/nextlevelbuilder/dewee/issues/3345)); `AppSheet`, `AppStore`, `AppInstall` ([#3233](https://github.com/nextlevelbuilder/dewee/issues/3233)); `Setup` ([#3229](https://github.com/nextlevelbuilder/dewee/issues/3229)); `Shared` ([#3236](https://github.com/nextlevelbuilder/dewee/issues/3236)).

## Repository asset hygiene note

The raw HTML design canvas export (`docs/Dewee Mobile UI (iOS & Android)/`) contains third-party browser preview runtime files (`_runtime/`) and uploaded image/SVG assets (`assets/`). Before committing any design bundle into this public Apache-2.0 repository:
- Audit every asset in `assets/` for license compatibility and attribution,
- Exclude third-party preview runtime binaries (`_runtime/`) or document their license/provenance separately,
- Use `shared/tokens/dewee-tokens.json` and this `SCREEN-MAP.md` as the canonical engineering contract for M0–M8.
