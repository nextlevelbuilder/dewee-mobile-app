# ADR 0004: Progressive parity and independent mobile release gates

- **Status:** Accepted (2026-12-01, refined 2026-12-05)
- **Decisions:** MD03, MD04, MD13, MD14

## Context

Shipping full desktop parity (onboarding, native rooms, media, MCP apps, DevBox, Computer Use, federation, and OS widgets) in a single mobile release would couple V1 to every upstream epic and stall delivery indefinitely. Conversely, releasing a mock-only shell would violate product completeness and store review standards.

## Decision

1. **Four progressive product stages:**
   - **V1 (M0–M5):** Agent command center for existing entitled accounts and ready workspaces.
   - **V2 (M6):** Standalone workspace (signup, workspace creation/join, Setup Concierge, management, and mandatory in-app account deletion).
   - **V3 (M7):** Remote DevBox, remote Computer Use monitoring/stop, workflows, and federation as upstream gates mature.
   - **V4 (M8):** Evidence-led OS-native enhancements (Live Activities, Widgets, Shortcuts/App Intents, wearables); realtime voice moves to the independent #15 live lanes (MD15, ADR 0006).
2. **Decouple early real chat from Native Rooms:** Split M2 into **M2a** (real Super Agent & existing sessions chat immediately after M1/#3228), **M2b** (Native Rooms/DM when `#3230` lands), and **M2c** (optional Scoped Media when `#3234` lands).
3. **Independent release gates & store-safe V1 scope:** Mobile does not block Desktop/Web G7, and G7 does not block Mobile M5. Optional M2c (media) and M4 (MCP) are independently gated and may be disabled in V1 pilot. V1 keeps billing/usage read-only (no external checkout CTAs) and defers account creation to V2 to avoid premature store billing/deletion blockers.
4. **Explicit Owner Gates (OG-0, OG-1, OG-2):** Bind MD14 owner decisions (OS minimums, reference hardware, licenses, Bundle/App IDs, OAuth/APNs/FCM credentials, signing, store policy) to concrete milestone entry points.

## Alternatives considered

- **Coupling M2 strictly to `#3230` Native Rooms:** Rejected; leaves Mobile unable to verify real end-to-end chat with Gateway after M1 until the full collaboration store lands.
- **Shipping a 5-tab V1 UI with a disabled Mini-app tab:** Rejected; V1 uses 4 core tabs (`Chats`, `Inbox`, `Tasks`, `More`) and activates `Mini-app` only when `capabilities.apps == live`.

## Consequences

- Enables an independently verifiable, useful V1 pilot on real devices sooner while preserving the full target PRD.
- Requires honest capability gating (`on | off | scope_required | forbidden | unsupported`) so deferred screens never present fake functionality.

## Revisit triggers

Re-baseline slice throughput, platform release synchronization, and V2 scope after M0 physical-device calibration and M5 pilot metrics.
