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

- Every feature flag is ON by default. The workspace owner or admin turns any flag on or off
  for their own workspace in CCP, the API, MCP, the `dewee` CLI and in chat, with its
  description and risk note shown; gateway-wide flags are toggled by the install's operator
  (the self-hosted owner, or the Dewee team on Dewee Cloud). The app displays and uses the
  Gateway's flag state and never invents its own gate.
- Default ON never relaxes consent, privacy or security: flags are kill switches, not a way
  around authority, identity, secret or data-processor consent. Capabilities that send data
  to a new processor or capture media stay opt-in per consumer (see
  [Adaptive intelligence](docs/ADAPTIVE-INTELLIGENCE.md) and
  [Multimodal live workspace](docs/MULTIMODAL-LIVE-WORKSPACE.md)).
- Every setting ships with a working preset shown in plain language and usable immediately;
  the user customizes later. A missing default is a product bug.
- The owner can do everything in their own workspace from the app without operator help.
- Approval stays only where harm leaves the workspace: external sends, publishing and writes;
  money; sensitive data. Everything the requester already has authority for runs without an
  approval step. Step-up authentication and the trusted native approval screen stay in force
  for the approvals that remain.

### Mobile UX basics

Task first: one clear next action per screen. Offline, loading, empty, error, revoked and
stale states are designed, not left to defaults, and every failure offers safe recovery.
Native adaptive accessible UI: font scaling, VoiceOver/TalkBack, keyboard/IME and reduced
motion.

### Adaptive intelligence (post-MVP)

Follow [design](docs/ADAPTIVE-INTELLIGENCE.md): goal-first defaults, progressive disclosure, measured end-to-end slices; reuse existing owners and Gateway authority. Protect reading anchor and complete scoped draft deterministically; optional suggestions/decisions never block or overwrite input. Per-consumer opt-in, explicit processor consent, safe bounded fallback and evidence before activation. No raw sensitive telemetry, new privilege or core release dependency. Native mobile remains remote execution, no autonomous local runtime.

## Parity: the Gateway is the authority

The app consumes Gateway contracts; it never reimplements authorization, policy or business
rules. A capability behaves the same here as in CCP, CLI and MCP: same contract, same result,
same errors. Use versioned generated schemas and fixtures; no manual contract forks and no
private upstream source in this public repo. Each change states its API/RPC, CLI/MCP,
CCP/RGD/ACP and trace parity, or N/A, and verifies cross-client continuity.

## Architecture boundaries

Native Swift and Kotlin, implemented independently. No hybrid main UI, duplicate backend,
local agent runtime or phone-wide Computer Use. No KMP or Rust FFI without evidence. Avoid
empty scaffolding.

## Safety

- **Client checks are not authorization.** The Gateway verifies actor, tenant, workspace,
  resource and current permission at dispatch, retry, replay, attachment and approval. No
  master key, generic privileged proxy or UI-only policy. Reconcile unknown effects; never act
  on stale authority.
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

- Claim one issue; one focused change per PR with a fresh independent review; check for
  concurrent work first. Preserve upstream ownership. Milestone and platform issue owners are
  tracked in [plans/EVIDENCE.md](plans/EVIDENCE.md).
- Never force-push and never skip hooks (`--no-verify`).
- No automatic dispatch, `ai-handle` labelling, merge, signing, store submission or production change without owner
  authorization. Critical or high findings block the affected release; see
  [docs/RELEASE.md](docs/RELEASE.md).
