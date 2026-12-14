# Mobile UX and agent experience standards

Status: design baseline (synced with the iOS & Android mobile UI design specification and UX audit), not measured. Applies to native iOS/iPadOS and Android starting at M0. See [PRD](PRD.md), [screen map](SCREEN-MAP.md), [performance](PERFORMANCE.md), [security](SECURITY.md), and [implementation](../plans/IMPLEMENTATION.md).

## Product experience

Optimize time to an **accepted result**, not message volume or feature count. A mobile user should be able to delegate a task in seconds, put the phone away, receive a quiet privacy-safe notification, inspect and decide on live state, and accept or request edits from any authorized client. Dewee Gateway owns task truth; the app presents current authorized state. Telegram is a responsiveness reference, not a UI to copy. Native platform conventions take priority over pixel-identical cross-platform screens (see [SCREEN-MAP.md](SCREEN-MAP.md) and [dewee-tokens.json](../shared/tokens/dewee-tokens.json)).

### V1 navigation architecture (4 core tabs & single Job-to-be-Done)

V1 ships **4 bottom tabs** (TabView on iOS, NavigationBar on Android; NavigationSplitView / NavigationRail on tablets). Optional M4 **Mini-app** surfaces live inside **More** until `capabilities.apps == live` (at which point a 5th tab may be dynamically enabled only if verified at 200% font scale).

Each tab owns **one unambiguous user job** (preventing split-brain overlap between Inbox and Tasks):

| Surface | Single Job-to-be-Done | V1 default & badge discipline |
|---|---|---|
| **Chats** | *Converse & initiate work* | Super Agent pinned first + recent sessions (M2a), expanding to native rooms/DM (M2b); pull-down search, scrollable filter chips (never clipped segmented bars), swipe to Pin/Unread/Mute, honest delivery states. Uses calm/neutral counters for DM & mentions rather than red alert badges. |
| **Inbox** | *Zero-Inbox decision queue waiting on YOU* | Exclusively actionable items awaiting the user's decision: Approvals, Agent questions, Blocked permissions, Completed results awaiting acceptance, and direct mentions. Completed items clear out to *"Handled today"*. **No cross-tab "Tasks" filter** that jumps to the Tasks tab. Strictly separates `unread/read` from `unresolved/resolved`. Only **Inbox** uses the red `--seal` attention badge for actionable items. Supports safe swipe-to-Snooze (`30 m / 2 h / Tomorrow`), **never** swipe-to-Approve/Deny. |
| **Tasks** | *Global progress & history monitor* | Active / waiting / blocked / completed / failed / cancelled across user and team; assignee, step progress, trace reference (collapsed), result acceptance, and safe cancel/reconcile. |
| **More** | *Workspace, agents & controls* | Current account/workspace switcher, server profile (Cloud / Self-hosted), agent directory, notifications, language/theme, privacy & app lock, redacted diagnostics preview, and capability-gated entries (Mini-app, Knowledge, DevBox, Devices, Admin only when `live`). |

Phone uses single-pane navigation; tablets use two-pane split navigation with independent scroll positions and keyboard shortcuts (`Cmd/Ctrl+K`, `Cmd/Ctrl+Enter`, `Esc`). App startup never requests notification, camera, or microphone permissions; request at the relevant action, explain denial, and continue safely.

## One-handed ergonomics & 5-second delegation

1. **Thumb-zone navigation:**
   - Support pull-down search on `Chats` so search is reachable one-handed without stretching to the top bar.
   - Support a thumb-reachable **Workspace Switcher bottom sheet** (via long-press on `More` or tapping the workspace title).
   - For users with `>= 2` workspaces or a Self-hosted connection, show a subtle workspace abbreviation chip (with a `--bronze` `SELF-HOSTED` cue on private servers) in the header to prevent cross-workspace mistakes.
2. **Voice-to-Draft & dual-mode mic (5-second delegation):**
   - **Tap mic:** Speak naturally in Vietnamese or English to generate an editable draft transcript directly inside the composer (allowing quick corrections to proper nouns/numbers before sending).
   - **Press-and-hold mic (M2c optional):** Record a voice message with familiar slide-left-to-cancel and slide-up-to-lock ergonomics.
3. **Contextual zero-state & post-response actions:**
   - New or empty Super Agent chats present 3–4 role/workspace-appropriate quick-start chips instead of a blank screen.
   - Completed agent responses offer a compact single-row action strip (`Copy` · `Create Task` · `👍 / 👎` mapped to `chat.feedback` · `Share`).

## Calm waiting, decision clarity & low-friction rework

1. **Calm waiting during long agent runs:**
   - Whenever an agent turn exceeds ~5 s or hands off to a background task, display a quiet reassurance line: *"Running on server · You can leave the app; Dewee will notify you when done or if approval is needed."*
   - **Semantic collapsing for thinking/tool steps:** Collapse tool calls into one human-readable progress line by default (*"Checking HCM & HN inventory (2/4)…"*) and expand details/trace ID on tap.
   - Use a slim non-layout-shifting connection status bar (`28 px`, smooth slide) for brief cellular/Wi-Fi handovers (`Reconnecting…` → `Synced`, auto-dismissing in ~1.5 s).
   - Apply restrained OS haptics on meaningful milestones (approval confirmed, result accepted, Emergency Stop); automatically disable when Reduced Motion or system haptics are off.
2. **Decision safety & anti-mis-tap approvals:**
   - Irreversible approvals (financial spend, external send, destructive ops) separate the primary biometric/passcode confirmation CTA from secondary `Reject` / `Ask agent` controls with clear visual spacing (and optional press-and-hold or slide confirmation for high-impact actions) to prevent accidental taps while walking.
   - **Quick-Reason Sheet on Reject / Request revision:** Tapping `Reject` (on Approval) or `Request revision` (on Result review) opens a compact bottom sheet with 3–4 structured reason chips (e.g., *"Budget/number mismatch"*, *"Wrong timing"*, *"Missing context"*, *"Revise content"*) plus an optional voice/text note so the agent receives actionable rework guidance immediately.
   - **Inbox Triage Queue:** After resolving an Inbox item, display a confirmation toast with a one-tap **"Next item (2/4) →"** action to clear pending decisions smoothly.
   - **Revision diff summary (`v1 → v2`):** When an agent submits a revised result on `Review`, surface a concise summary of what changed from `v1` alongside the agent's self-check verification list.

## Core acceptance journeys

1. **Existing workspace (Cloud or Self-hosted):** Open app, connect to Dewee Cloud or verify a self-hosted HTTPS server (with version check and optional QR scan), sign in via trusted OS auth, choose an authorized workspace, chat with Super Agent, stream Markdown/code, and reopen real history. Unready V1 users without a ready workspace see an honest setup-on-web guide with a *"Check again"* refresh action (no fake rooms or V1 signup). V2 (M6) adds full account signup, workspace creation, Setup Concierge, and in-app account deletion.
2. **Collaboration & honest delivery:** Continue a conversation started on web/desktop, send a message, receive durable ACK, and observe the same state on another client. During network interruption or timeout, show `Pending`, `Unknown (Reconciling)`, or `Failed` honestly (never claim automatic blind retry on uncertain effects), retain drafts safely, and reconcile once.
3. **Delegation & result acceptance:** Assign one bounded real task (typing or Voice-to-Draft), leave or force-kill the app, receive a privacy-safe push hint if enabled, return to the live task or inbox, inspect **the agent's self-check verification list** (including explicit caveats and `v1 → v2` revision diffs), and explicitly **Accept** or **Request revision** (with structured quick reasons).
4. **Trusted human decision:** Open the exact live approval from Inbox or an allowlisted deep link; render strictly inside trusted native UI (unforgeable by mini-apps) showing requester, action, target scope, expiry, irreversible impact, and preview of actual payload; confirm via native controls (with optional local step-up biometrics/passcode). If already resolved or expired on another client, display that canonical outcome instead of a second approval button.
5. **Private sharing & media (M2c optional):** Choose photo, document, or recorded voice via OS picker/permission; review destination workspace/room and scope before upload (with clear external-partner warning in shared rooms); show progress, cancel, scan/quarantine states, and recovery. iOS Share Extension hands off staged items to the Main App rather than refreshing tokens in an extension process.
6. **Interruption & switching:** Background, lock, force-kill, switch networks, or switch workspace/server. Resume via canonical cursor/snapshot. Cover sensitive screens in the OS task switcher, hold safe drafts across session expiry, and never flash previous-account content.

## Native responsiveness

- Stable block-level row IDs, bounded pages, incremental Markdown/code updates, and scroll-anchor preservation (`Jump to latest` pill instead of forced auto-scroll).
- Coalesce stream deltas (`33–50 ms`); never rebuild the conversation per token. Off-main parsing, I/O, decoding, and storage.
- Audio recording and media uploads remain visible, cancellable, and permission-scoped.
- VoiceOver / TalkBack announcements summarize meaningful state changes (run started, approval required, completed, error) rather than announcing every streamed token.
- No hidden permanent background execution, always-on microphone, or phone-wide automation.

## Accessibility, visual tokens & localization

- **Visual identity:** Share semantic tokens ([dewee-tokens.json](../shared/tokens/dewee-tokens.json), derived from Dewee Desktop OKLCH palette into explicit Display-P3/sRGB Light *"Giấy"* and Dark *"Đèn dầu"* values — zero CSS filter hacks).
- **Hit targets & adaptive stacking:** Every interactive control (buttons, chips, inline actions) must meet or exceed **`44 pt` (iOS) / `48 dp` (Android)**. Horizontal 2-button rows and 2-column key-value (`dt/dd`) grids must **automatically stack vertically** at Dynamic Type / Font Scale `>= 150%` (tested up to `200%`) so Vietnamese strings never clip.
- **Locale consistency & calm disclosure:** Keep 100% locale consistency across navigation and back labels (e.g., `‹ Trò chuyện` in VI, `‹ Chats` in EN; never mix English back labels into Vietnamese UI). Keep internal technical identifiers (`sg-1`, `rev 3`, `SESSION-12`, `trace_id`) inside collapsed technical-details disclosures with a copy button.
- **Fonts & status:** English and Vietnamese (`Be Vietnam Pro` body, `Newsreader` display where appropriate, `JetBrains Mono` for IDs/amounts/traces; omit unused decorative fonts from mobile bundles), system/light/dark, device locale/timezone, VoiceOver/TalkBack, reduced motion, contrast, and native Vietnamese IME (Telex/VNI). Never encode status by color alone; pair color with icon and localized label.
- Verify release builds on actual reference devices per [performance budgets](PERFORMANCE.md).

## UX/AX release evidence & pilot metrics

For every shared feature, record: the end-to-end human journey including recovery; the agent discover/request/execute/observe/reconcile lifecycle; actual Gateway authority and trace ID; per-platform capability matrix; and negative role/tenant tests. Unsupported or future-milestone features stay explicitly gated or hidden — never faked.

Track privacy-safe aggregate pilot metrics (zero raw user content) at M5:
- **Time to Delegate (TTD):** App open to useful sent request (proposed target `< 15 s` typed, `< 6 s` Voice-to-Draft).
- **Approval Resolution Time:** Median time from notification tap to verified live decision.
- **First-Pass Acceptance Rate:** Share of results accepted on first review vs sent back for revision.
- **Inbox Zero & 14-day Notification Opt-in Retention:** Share of users keeping notifications enabled after 2 weeks (direct signal against notification fatigue).
- **Mis-tap / Immediate-Undo Rate:** Accidental actions or immediate cancellations on decision screens.

## Multimodal UX / AX / DX / CX

Use [live interaction standards](MULTIMODAL-LIVE-WORKSPACE.md): discoverable typed @ / # $, touch/IME, accessible media playback and captions, explicit capture/stop/denial, same typed action for speech/text/click, provenance review and cross-device task continuity. No new SDK format or duplicate integration. Capability-gated, real-device evidence.

## Cognitive continuity and optional intelligence

[Adaptive UX/AX/DX/CX standards](ADAPTIVE-INTELLIGENCE.md): stable semantic anchors, complete protected draft envelope, atomic outbox, IME/selection and accessibility, no late overwrite or focus/layout jump. Local/empty fallback, no optional inference critical path or default cloud draft egress. Shared typed actions and receipts; measure actual accepted outcomes, latency/cost and recovery on supported hosts.
