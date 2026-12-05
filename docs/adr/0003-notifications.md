# ADR 0003: Durable inbox and minimal best-effort push hints

- **Status:** Accepted (2026-12-01, refined 2026-12-05)
- **Decisions:** MD08

## Context

iOS and Android aggressively suspend or terminate background processes, throttle background network sockets, and provide no delivery SLA for APNs or FCM. Meanwhile, agent tasks and approvals must continue reliably on the server after the user puts their phone away, without leaking sensitive workspace data onto the lock screen.

## Decision

1. **Server-owned durable inbox/outbox:** Reuse committed Gateway task, approval, and room events (`#3231`, `#3345`, `#3328`, `#1440`) as the authoritative inbox. Do not maintain a continuous background socket or a second mobile notification engine.
2. **Push as minimal best-effort hint:** APNs and FCM payloads carry only generic localized keys (e.g., APNs `loc-key`) and an opaque event reference — **never** secret payloads, private results, monetary amounts, or actionable approval/denial buttons on the lock screen by default.
3. **No Notification Service Extension (NSE) auth fetch in V1:** Avoid sharing session credentials with an iOS NSE process in V1 (24 MB RAM limit, 30 s timeout, and multi-process refresh-token race risk). Full authoritative state is fetched in the main app after authentication.
4. **Reconciliation over delivery guarantees:** Missed, delayed, duplicated, or out-of-order pushes are expected; opening the app always catches up from the canonical inbox. Notification `read/seen` state is distinct from resolving the underlying approval/task.
5. **Multi-channel coexistence:** Track each device/platform endpoint (`ios | android | web_push`) under the shared inbox so users running both the Mobile PWA and Native App can manage or suppress duplicate notifications.

## Alternatives considered

- **Persistent background WebSocket / foreground service:** Rejected due to battery drain, OS termination policies, and App Store rejection risk.
- **Rich lock-screen push with direct Approve/Deny actions:** Rejected because it violates lock-screen privacy defaults and risks acting on stale or unauthorized approval state without current server verification.

## Consequences

- Tapping a push always incurs one authenticated fetch before displaying live approval controls.
- Offline logout cannot recall an already-delivered push, reinforcing why generic lock-screen payloads and local token/notification cleanup are mandatory.

## Revisit triggers

Revisit iOS NSE rich previews only post-V1 if users explicitly opt in to unlocked rich previews **and** a non-refreshing, single-purpose push-decryption/preview design passes independent security review.
