# Dewee Mobile

Reply in the collaborator's language. Public engineering docs are English; UI is Vietnamese
and English. Shared Dewee rules and their detail live in the Gateway's
[AGENTS.md](https://github.com/nextlevelbuilder/dewee/blob/dev/AGENTS.md); this file keeps
only what binds every change to the native iOS/iPadOS and Android clients.

Before changing anything, read [DECISIONS.md](DECISIONS.md), [PRD](docs/PRD.md),
[Architecture](docs/ARCHITECTURE.md), [Contracts](docs/CONTRACTS.md),
[Auth & sync](docs/AUTH-SYNC.md), [Notifications](docs/NOTIFICATIONS.md),
[Security](docs/SECURITY.md), [Performance](docs/PERFORMANCE.md),
[UX/AX standards](docs/UX-AX-STANDARDS.md), [Roadmap](plans/ROADMAP.md) and
[Implementation handoff](plans/IMPLEMENTATION.md).

## Product philosophy: Dewee owns the complexity

**Users open the app to solve their own problem, not to learn Dewee.** The journey is
continuous: no concepts to study first, no detours to another screen, device, person or
ticket, no repeated confirmations. Each step finishes the job or hands back a clear result in
the same place. Every extra tap, prompt or piece of jargon must justify itself.

Judge every feature on four experiences together: **UX** (a busy, non-technical owner reaches
a real outcome quickly, with no IDs or jargon), **CX** (integrators reuse one canonical
Gateway contract), **AX** (agents get trusted identity, typed tools, actionable errors and safe
recovery) and **DX** (one obvious way to build, test and ship, documented once). If a user must
work around plumbing Dewee could have handled, that is a product bug, not a docs gap.

### Chat-centric principles

1. **Conversation is the control surface.** The default question for any capability: can an
   authorized user ask an agent to do it in the current conversation? Secure steps (sign-in,
   consent, secret entry) open a hosted or system flow and return to the same conversation.
2. **Approve where you are.** Approvals work from the chat card; a push notification opens
   the app straight to that decision, which fetches live state and asks for device
   authentication when the risk requires it. No approve/deny action on the lock screen or
   in the push payload (MD08, [Notifications](docs/NOTIFICATIONS.md)). A sole owner approves
   their own work; never send them to "ask your admin".
3. **Blocks explain themselves.** A refusal says why in one plain sentence and offers the next
   step (approve here, edit, request access).
4. **Pause is always one step away.** Users see what runs in the background and today's spend,
   with **Pause all / Resume** reachable in one step and from chat.

### Default ON, owner self-serves

- **Product features ship ON, and every feature flag is ON by default and self-managed.** The
  flag is a kill switch, not a gate a customer must ask to open; this includes live, media and
  AI capabilities on staging and in the app. The workspace owner or admin turns any
  workspace (`tenant`) flag on or off themselves in CCP, the API, MCP, the `dewee` CLI and in
  chat, with its description and risk note in plain language. Gateway-wide (`system`) flags
  stay with the install's operator (the self-hosted owner, or the Dewee team on Dewee Cloud);
  a workspace admin never flips one. The app displays and uses the Gateway's flag state and
  never invents its own gate.
- Default ON never relaxes consent, privacy or security: a flag being ON does not replace the
  user's own consent. Sending data to a new processor or capturing camera, microphone or
  screen still asks the person at first use, per consumer, with a working default (see
  [Adaptive intelligence](docs/ADAPTIVE-INTELLIGENCE.md) and
  [Multimodal live workspace](docs/MULTIMODAL-LIVE-WORKSPACE.md)).
- Every setting ships with a working preset (spend limit, schedule, model, notification
  level) shown in plain language and usable immediately; the user customizes later from the
  app, chat, CCP, CLI or MCP. A missing default is a product bug.
- The owner can do everything in their own workspace from the app without operator help.
- Approval stays only where harm leaves the workspace: external sends, publishing and writes;
  money; sensitive data. Everything the requester already has authority for runs without an
  approval step. Step-up authentication and the trusted native approval screen stay in force
  for the approvals that remain. Reviewing a candidate before it enters knowledge or memory
  is a review, not an approval gate: it follows this same rule.

### Mobile UX: "Don't make me think"

- Task first: one clear next action per screen; smart defaults, simple first, advanced behind
  a disclosure.
- Never ask for an ID or show internals. Pick by name; UUIDs, permission keys and jargon
  appear only under a collapsed "Technical details" with the request id to copy.
- State survives: relaunch, process death and re-login return to the same screen, session and
  draft. Deep links and push open the exact item.
- One of each primitive (sheet, confirm, toast, empty state, filter); destructive actions
  confirm by name.
- Every state is designed: skeleton loading, a one-sentence empty state with a starter or
  "Ask Super Agent to set this up", errors with a human sentence and a next action, offline,
  revoked and stale states with safe recovery.
- Native adaptive accessible UI: font scaling to 200%, VoiceOver/TalkBack, keyboard/IME
  (Vietnamese included), reduced motion, light and dark. Check every screen on a small phone,
  a large phone and a tablet.

### Adaptive intelligence (post-MVP)

Model proposes, deterministic policy authorizes, executor acts, evidence verifies (Gateway
ADR 044). Follow [design](docs/ADAPTIVE-INTELLIGENCE.md): goal-first defaults, progressive disclosure, measured end-to-end slices; reuse existing owners and Gateway authority. Protect reading anchor and complete scoped draft deterministically; optional suggestions/decisions never block or overwrite input. Per-consumer opt-in, explicit processor consent, safe bounded fallback and evidence before activation. No raw sensitive telemetry, new privilege or core release dependency. Native mobile remains remote execution, no autonomous local runtime.

## Parity: the Gateway is the authority

The app consumes Gateway contracts; it never reimplements authorization, policy or business
rules. A capability behaves the same here as in CCP, CLI and MCP: same contract, same result,
same errors. Use versioned generated schemas and fixtures; no manual contract forks and no
private upstream source in this public repo. A mobile feature whose capability is missing on
the Gateway, CLI or MCP gets a focused issue in `nextlevelbuilder/dewee` first.

Every PR states each surface it touches, or `N/A because …`:

| Surface | Evidence |
|---|---|
| Gateway API / client relay | Route, contract version, auth, scope, tenant boundary |
| CCP, `dewee` CLI, Dewee MCP | Same capability exists with the same result (link) |
| iOS / Android | Platform implemented, or explicitly gated with a reason |
| Conversation | In-chat journey and hand-off back to the same conversation |
| Traces | App actions carry `X-Request-Id` / `traceparent` and are findable in RGD, CCP and `dewee traces` |
| Docs | This repo's `docs/`; cross-client continuity verified |

## Architecture boundaries

Native Swift and Kotlin, implemented independently. No hybrid main UI, duplicate backend,
local agent runtime or phone-wide Computer Use. No KMP or Rust FFI without evidence. Avoid
empty scaffolding.

## Safety

Security is a boundary, never a UX trade-off; Default ON and self-service never loosen it.

- **Client checks are not authorization.** Effective authority is verified requester ∩
  agent's permitted capabilities ∩ resource ACL ∩ server policy, checked by the Gateway at the
  side effect: at dispatch, retry, replay, attachment and approval. Tenant, user and role come
  from the authenticated session, never from client-supplied IDs, headers or UI state. No
  master key, generic privileged proxy or UI-only policy. Reconcile unknown effects; never act
  on stale authority.
- Secrets are entered only through hosted or system flows, never as chat plaintext; private
  outcomes never go to group rooms (the group sees a neutral status).
- Tokens live only in OS secure storage (Keychain / Android Keystore); never in JS, URLs,
  logs, push payloads or caches. Never print or commit secrets, credentials, customer data or
  private security findings.
- Model output, plugins, HTML and links are untrusted: isolated WebViews, a typed bridge, no
  arbitrary IPC. Trusted target-broker consent and stop remain independent of the app.
- Test wrong tenant/account, revoke, stale approval, suspend/kill, offline, duplicates,
  missed push, cache isolation and bridge denial. Measure release builds on physical devices
  and record evidence in [plans/EVIDENCE.md](plans/EVIDENCE.md) with exact versions,
  commands, hardware, failures and limits.

## Workflow and release boundary

- Claim before coding: assign yourself, add `in progress`, comment `Claimed by <branch>`;
  check assignees, claim comments and open PRs first, and the earliest claim wins. One
  lifecycle label at a time (`in progress` → `blocked` → `in review` → `done` → `shipped`).
  One focused change per PR with an independent QA review (never self-review) and its
  evidence posted on the PR. Preserve upstream ownership. Milestone and platform issue owners are
  tracked in [plans/EVIDENCE.md](plans/EVIDENCE.md).
- Never force-push and never skip hooks (`--no-verify`).
- Staging is the test environment and is open for development; production follows the
  Gateway's production boundary. Run heavy builds through `ak host gate -- <cmd>` when `ak`
  is installed.
- No automatic dispatch, `ai-handle` labelling, merge, signing, store submission or production change without owner
  authorization. Critical or high findings block the affected release; see
  [docs/RELEASE.md](docs/RELEASE.md).
