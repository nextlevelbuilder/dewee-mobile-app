# Mobile UX and agent experience standards

Status: design baseline (synced with the iOS & Android mobile UI design specification), not measured. Applies to native iOS/iPadOS and Android starting at M0. See [PRD](PRD.md), [screen map](SCREEN-MAP.md), [performance](PERFORMANCE.md), [security](SECURITY.md), and [implementation](../plans/IMPLEMENTATION.md).

## Product experience

Optimize time to an **accepted result**, not message volume or feature count. A mobile user should be able to delegate a task, put the phone away, receive a quiet privacy-safe notification, inspect and decide on live state, and accept or request edits from any authorized client. Dewee Gateway owns task truth; the app presents current authorized state. Telegram is a responsiveness reference, not a UI to copy. Native platform conventions take priority over pixel-identical cross-platform screens (see `docs/SCREEN-MAP.md` and `shared/tokens/dewee-tokens.json`).

### V1 navigation architecture (4 core tabs)

V1 ships **4 bottom tabs** (TabView on iOS, NavigationBar on Android; NavigationSplitView / NavigationRail on tablets). Optional M4 **Mini-app** surfaces live inside **More** until `capabilities.apps == live` (at which point a 5th tab may be dynamically enabled if validated at 200% font scale).

| Surface | V1 default |
|---|---|
| **Chats** | Super Agent pinned first + recent sessions (M2a), expanding to native rooms/DM (M2b); native search, scrollable filter chips (never clipped segmented bars), unread & delivery states, accessible composer, explicit attachment review |
| **Inbox** | Actionable items first (approvals, agent questions, blocked items, completed results awaiting review); strictly separates `unread/read` from `unresolved/resolved` |
| **Tasks** | Active / waiting / blocked / completed / failed / cancelled; assignee, step progress, trace reference, result acceptance, and safe cancel/reconcile |
| **More** | Current account/workspace switcher, server profile (Cloud / Self-hosted), agent directory, notifications, language/theme, privacy & app lock, redacted diagnostics preview, and capability-gated entries (Mini-app, Knowledge, DevBox, Devices, Admin only when `live`) |

Use one obvious primary action, localized labels, progressive disclosure, meaningful loading/empty/error states, and native back behavior. Phone uses single-pane navigation; tablets use two-pane split navigation with independent scroll positions and keyboard shortcuts. App startup never requests notification, camera, or microphone permissions; request at the relevant action, explain denial, and continue safely.

## Core acceptance journeys

1. **Existing workspace (Cloud or Self-hosted):** Open app, connect to Dewee Cloud or verify a self-hosted HTTPS server (with version check and optional QR scan), sign in via trusted OS auth, choose an authorized workspace, chat with Super Agent, stream Markdown/code, and reopen real history. Unready users without a ready workspace see an honest setup/support path (no fake rooms or V1 signup). V2 (M6) adds full account signup, workspace creation, Setup Concierge, and in-app account deletion.
2. **Collaboration & honest delivery:** Continue a conversation started on web/desktop, send a message, receive durable ACK, and observe the same state on another client. During network interruption or timeout, show `Pending`, `Unknown (Reconciling)`, or `Failed` honestly (never claim automatic blind retry on uncertain effects), retain drafts safely, and reconcile once.
3. **Delegation & result acceptance:** Assign one bounded real task, leave or force-kill the app, receive a privacy-safe push hint if enabled, return to the live task or inbox, inspect **the agent's self-check verification list** (including explicit caveats/warnings), and explicitly **Accept** or **Request revision** (measured as accepted result, not merely "completed").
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

- **Visual identity:** Share semantic tokens (`shared/tokens/dewee-tokens.json`, derived from Dewee Desktop OKLCH palette into explicit Display-P3/sRGB Light *"Giấy"* and Dark *"Đèn dầu"* values — zero CSS filter hacks). Minimum interactive hit targets: **`>= 44 pt` (iOS) / `>= 48 dp` (Android)** on all buttons, chips, and list actions.
- **Languages & scaling:** English and Vietnamese (`Be Vietnam Pro` body, `Newsreader` display where appropriate, `JetBrains Mono` for IDs/amounts/traces; drop unused decorative fonts from mobile bundles), system/light/dark, device locale/timezone, Dynamic Type / Font Scale up to 200%, VoiceOver/TalkBack, reduced motion, contrast, and native Vietnamese IME (Telex/VNI).
- Never encode status by color alone; pair status color with icon and localized label.
- Verify release builds on actual reference devices per [performance budgets](PERFORMANCE.md).

## UX/AX release evidence

For every shared feature, record: the end-to-end human journey including recovery; the agent discover/request/execute/observe/reconcile lifecycle; actual Gateway authority and trace ID; per-platform capability matrix; and negative role/tenant tests. Unsupported or future-milestone features stay explicitly gated or hidden — never faked. Track time to first useful result, accepted tasks, approval resolution, retry/recovery, notification usefulness, and support friction via privacy-safe aggregate metrics.
