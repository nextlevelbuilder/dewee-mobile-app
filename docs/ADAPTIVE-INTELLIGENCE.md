# Native mobile Adaptive Intelligence and Effortless UX

Status: owner-approved B+B direction, 2026-12-08. [Epic #26](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/26) · [Gateway #3906](https://github.com/nextlevelbuilder/dewee/issues/3906) · [ADR 0007](adr/0007-adaptive-intelligence.md). Post-MVP, independent M5 and G7. Native Swift/SwiftUI/UIKit and Kotlin/Compose/Views; same versioned Gateway schemas/fixtures and UX invariants, never React UI, duplicate backend, local autonomous runtime or phone-wide Computer Use. Lightweight local inference for suggestions is a separately measured optional capability, not an amendment allowing mobile autonomous execution.

## Product experience

One goal, one authorized task, one actionable next step. Dewee owns eligible model/runtime/context/tools, execution, recovery and verification; user does not need to choose models or configure providers. Advanced settings optional; expose effective scope, pin/override, fallback and consent without jargon. Gateway owns policy, task truth, cost/receipt, model/provider and execution target. No credentials in UI, WebView, logs or forwarded to remote runtime. Default no new model egress; per-consumer opt-in/out and explicit processor/data consent separate from product telemetry. Offline/timeout optional intelligence gracefully disappears; never blocks chat, typing or approved work.

## V1: cognitive continuity, protected native drafts, suggestions

Existing #19/#21/#4 own rich editor/timeline, #20 shared contracts, #25 collaboration UX, #15 voice. #27 owns suggestions only. Baseline 74c9f89 is design/contract baseline, not shipped native code.

- Stable reading anchor by verified server/account/workspace/conversation/view, message/block ID and offset, follow-bottom vs history. Preserve during prepend, streaming, media/widget resize, virtualized recycling, rotation, dynamic type, keyboard/sheet, navigation, app background/relaunch. Separate thread/panel anchors, nearest surviving authorized anchor after deletion, no focus steal. Reuse approved scoped storage, no sensitive plaintext cache or new sync service.
- Complete draft envelope with text, media handles, typed @ / # $ refs, cursor/selection, IME/voice transcription revision and scope. Native editor protects Telex/VNI, composition, undo and explicit edits. Atomic durable scoped draft-to-outbox handoff before clearing; pending/ACK/unknown distinct, reconcile before retry. Late suggestions or transcriptions never overwrite newer edits; purge on revoked scope/signout. Don't expand local persistence beyond approved security policy.
- Local deterministic suggestions from committed authorized context, templates and typed available actions; optional bounded local tiny-model candidates only after energy/privacy/accuracy evidence. Optional Gateway #3907 rerank with consent. Dedup, scope/capability filter, relevance, NONE, diversity and threshold; display 0–3. No raw draft sent to cloud by default, no per-keystroke calls. Revision+locale+TTL bind result, cancel on background/nav, ignore late results. Tap stages editable intent without send/effect or overwriting draft/caret/selection/attachments/IME; no layout jump. Offline/deadline/opt-out -> local/empty. VoiceOver/TalkBack, large text, VI/EN, keyboard, touch. Proposed cached <50ms, rerank p95 <350ms, background <800ms only after real device calibration.

```mermaid
flowchart TD
  C[Authorized committed context] --> L[Local candidates]
  L --> P[Dedup scope and capability]
  P --> R[Optional consented Gateway rank]
  R --> S[0 to 3 suggestions or NONE]
  P -->|Offline or opt-out| S
  S --> T[Explicit native draft edit]
  T --> O[Canonical outbox on send]
```

## V2/V4/V6: shared intelligence, native presentation

Consume Gateway profile/decision receipts and safe overrides via versioned schema. No independent router or client authority. #6/#16/#18 own native catalog/renderer and conformance with Desktop ADR 0014 (dewee#3909); #3909 selects approved widget intent/ID, deterministic schema/host/accessibility check, native SwiftUI/Compose rendering or text fallback. Stable IDs, preserve anchor. No arbitrary executable UI, new package format, policy shortcut or widened lane-3 personal DM/lane-4 platform security gates. Trusted native consent/auth/approval/stop separate. Local inference only for permitted bounded suggestions; no local agent runtime. Native apps follow host-specific capabilities and unsupported states.

## V3/V5: remote execution from any client

#9 remote DevBox/Computer Use, #5 durable tasks/inbox, #10 native enhancements; upstream #3908/#3910 and Desktop #344. Choose among authorized registered desktop/DevBox/Gateway targets, inspect task progress/grants/results, use trusted Stop and review, all through canonical Gateway. Target Device Broker independently authorizes resource/current lease and effects; phone never drives device directly or bypasses consent. No permanent background execution, hidden capture, arbitrary shell, forwarded provider secrets or mobile autonomous runtime. Network loss, background, push and kill leave durable server task intact; no automatic replay, reconcile unknown and revoked state on return. Local-only target must never silently migrate to cloud.

## V0/V7: physical-device evidence and privacy

Use shared contract/fixture pins, generated bindings, capabilities, scoped receipts and actual outcomes. No raw draft/media/credentials in traces or optional product telemetry; diagnostic export scrubbed and access scoped, mandatory security audit independent. Off/replay/consented shadow/canary/active/qualified default per consumer; kill/opt-out wins. Matched no-suggestion/local-only/hybrid, task completion and acceptance, cost/time/rework and device frame/energy/RAM/thermal; independent physical iOS/Android, VoiceOver/TalkBack, IME, rotation, suspend/relaunch, wrong tenant/account, revoke, stale result, lost ACK/unknown and offline. Zero unintended draft loss/unauthorized action or egress within declared test model, no unmitigated high/critical. Report actual builds/hardware/model/network and limits; no acceptance on mock. Per-slice opt-in/rollback; V1 UX independent, V4 waits approved catalog, remote execution waits device gates, V6 uses Gateway lane evidence. M5 not blocked, no store release or provider calls in planning.
