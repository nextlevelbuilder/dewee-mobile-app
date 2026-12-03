# Mobile UX and agent experience standards

Status: design baseline, not measured. Applies to native iOS/iPadOS and Android, starting at M0. See [PRD](PRD.md), [performance](PERFORMANCE.md), [security](SECURITY.md) and [implementation](../plans/IMPLEMENTATION.md).

## Product experience

Optimize time to an accepted result, not message volume or feature count. A mobile user should be able to give a task, put the phone away, receive a useful notification, make a decision and inspect the result from any authorized client. Dewee Gateway owns task truth; the app presents current authorized state. Telegram is a responsiveness reference, not a UI to copy. Native conventions take priority over pixel-identical cross-platform screens.

| Surface | V1 default |
|---|---|
| Chats | Recent rooms/DM and Super Agent, native search, unread and delivery states; accessible composer and explicit attachment review |
| Inbox | Needs input/approval first, mentions and relevant outcomes; separate unread/read from unresolved/resolved |
| Tasks | Active/waiting/completed/failed/cancelled; assignee, real progress, next action, result and safe cancel/reconcile |
| More | Current account/workspace, device capability, notifications, language/theme, privacy, app lock, connection and support |

Use one obvious primary action, localized labels, progressive disclosure, meaningful loading/empty/error states and native back behavior. Phone uses single-pane navigation; tablets can use split navigation with independent scroll position. Respect safe areas, keyboard, touch targets and system gestures. App startup never requires notification, camera or microphone permission; request at the relevant action, explain denial and continue safely.

## Core acceptance journeys

1. **Existing workspace:** open app, use trusted Dewee sign-in, choose authorized workspace, view existing chat, ask Super Agent, receive and reopen real history. No fake rooms or mandatory desktop use. V1 uses an existing entitled account and ready workspace; V2 adds full new account/workspace setup.
2. **Collaboration:** continue a conversation started on web/desktop, send a message, receive durable ACK and see the same room/DM state on another authorized device. During reconnect show pending/failed/unknown honestly, retain safe draft and reconcile once.
3. **Delegation:** assign one bounded real task, leave app, receive push if enabled, return to the current task or authorized inbox. Server work does not depend on foreground app. Show verified result, errors, blocked reason and cancellation outcome.
4. **Human decision:** open exact current approval from inbox or authenticated deep link; show requester, resource, proposed effect, consequences and expiry; accept/deny only through trusted native controls after current authorization. If already resolved on another client, show that result, not a second approval button.
5. **Private sharing:** choose document, image or recorded audio via OS permission/picker; review destination and scope before upload. Show progress, cancel, quarantine/denial and recovery. Private outcomes stay private. Media is independently gated.
6. **Interruption:** background, lock, kill, change network or switch workspace. Resume authorized state through canonical cursor/snapshot, not background WebSocket assumptions. If auth expired, return to safe context after reauth. No stale screen flash across accounts.

## Native responsiveness

Use stable row IDs, bounded pages, incremental Markdown/code updates and scroll anchor preservation. Coalesce stream deltas at a measured cadence; never rebuild the entire conversation per token. Parsing, I/O, decoding and database work off the UI thread. Respect user scroll away from latest and provide an explicit jump-to-latest action; do not auto-jump on each delta. Keep audio recording and uploads visible, cancellable and permission-scoped. Accessibility announcements summarize meaningful state changes rather than every token. No hidden permanent agent execution, always-on microphone or phone-wide automation.

## Accessibility and localization

Both clients support English/Vietnamese, system/light/dark, device locale/timezone, text scaling, VoiceOver/TalkBack, meaningful labels and focus order, reduced motion, contrast and native keyboard/IME. Test Vietnamese composition, long strings, long code blocks, landscape/tablet and large text. Never encode status only by color. Share semantic design tokens and translation meaning, not React UI or identical native layout. Verify release builds on actual devices per [performance budgets](PERFORMANCE.md).

## UX/AX release evidence

For every shared feature: record the human journey from start to recovery; the agent's discover/request/execute/observe/reconcile journey; actual backend authority and trace; capability matrix for each platform; current role/tenant tests. An OS-only or later feature is explicitly unsupported, not faked. Track time to first useful result, accepted tasks, approval resolution, retry/recovery, opt-in notification usefulness and support issues with privacy-safe aggregate metrics. Proposed numeric targets require calibration; do not claim measured UX from a mock.

## Multimodal UX / AX / DX / CX

Use [live interaction standards](MULTIMODAL-LIVE-WORKSPACE.md): discoverable typed @ / # $, touch/IME, accessible media playback and captions, explicit capture/stop/denial, same typed action for speech/text/click, provenance review and cross-device task continuity. No new SDK format or duplicate integration. Capability-gated, real-device evidence.
