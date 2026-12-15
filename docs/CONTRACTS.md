# Shared contracts

Requirements and compatibility rules, not claims about shipped route names. Upstream contract availability is an explicit dependency and must be re-scouted before each integration slice.

## Schema authority & reproducible codegen

1. **Language-neutral source of truth:** Approved API and event schemas live in `nextlevelbuilder/dewee` (OpenAPI 3.1 for HTTP endpoints; JSON Schema for SSE/WebSocket/event envelopes and capability descriptors). Never manually fork wire types or redefine security semantics in client code.
2. **Pinned provenance:** `contracts/manifest.json` records for every consumed schema revision:
   - Canonical upstream schema path/URL,
   - Upstream commit SHA and SHA-256 schema digest,
   - Generator name, pinned version, and config (candidates: `swift-openapi-generator` / Swift `Codable` and Kotlin `OpenAPI Generator` / `kotlinx.serialization`, Apache-2.0 compatible),
   - Golden fixture revision (`tests/conformance/`).

   A source whose upstream schema is pinned but whose generator is not chosen yet has the status
   `pinned`; see [contracts/README.md](../contracts/README.md). Upstream schemas are pinned by
   digest and URL and are not copied into this repository.
3. **Golden conformance suite:** Both iOS (`XCTest`) and Android (`JUnit`) decode, round-trip, and semantically validate the same pinned JSON fixtures in CI, including:
   - **Forward compatibility:** Unknown optional presentation fields degrade safely.
   - **Fail-closed security:** Unknown security/scope/approval/action kinds or invalid capability fields are rejected.

## Client relay schema (`/api/client/v1`)

The Gateway publishes the client relay as OpenAPI 3.1, contract version `2026-12-15`
(`apps/dewee-app/contracts/client-api/v1/openapi.json` at `nextlevelbuilder/dewee@b018bb2`).
`contracts/manifest.json` pins its path, commit, SHA-256 digest and URL. Compatibility within v1 is
additive: clients ignore unknown response fields, skip unknown chat stream events, and read an
unknown capability `state` or `reason` as not usable.

- **Shapes the apps rely on:** `GET /meta` always sends `supports` with `session_run_status`,
  `runs_continue_after_disconnect`, `chat_attachments` and `chat_files`. Capabilities always send the
  seven groups (`chat`, `work`, `usage`, `knowledge`, `activity`, `connectors`, `devices`) and
  `computer_use`. Token responses are a closed set; access tokens are `dfa_…`, refresh tokens `dfr_…`.
- **Mobile sign-in is not advertised in `/meta`.** The server decides at the authorize step and at
  the token exchange (see [AUTH-SYNC.md](AUTH-SYNC.md)). The earlier proposal of a
  `sign_in.mobile_clients` field was not adopted and is retired.
- **Client rules that differ from the schema** are deliberate and listed in
  [#46](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/46): the decimal cursor rule
  below, the closed `recovery_action` check in the shared stream schema, the closed `ui_action`
  check (the schema asks clients to validate it again before rendering), and two tolerance
  fixtures for older or partial answers.

## Capability negotiation & store-delay compatibility

Mobile app updates lag server releases due to App Store and Google Play review queues and user update behavior. Therefore:

- **Bootstrap handshake (`ClientBootstrap`):** Returns `server_version`, `api_version`, `min_supported_client_version`, `recommended_client_version`, `server_mode` (`hosted | self_hosted`), `policy_version`, authorized workspaces, and a typed `CapabilityMap` (`on | off | scope_required | forbidden | unsupported`) as returned by the client relay `GET /api/client/v1/workspaces/{id}/capabilities`: `on` is usable; `off` means turned off or unavailable for this client on this server (see `reason`); `scope_required` means the user must grant a missing scope; `forbidden` means the user's role cannot use it; `unsupported` means this server does not offer it. Each non-`on` entry carries a closed `reason` (`unsupported | client_unavailable | scope_required | forbidden`), and per-feature `children` (for example `chat.attachments`) use the same states. Unknown `state` or `reason` values, including in children, fail closed and are never read as `on`; unknown capability groups are ignored. Golden fixtures live in `tests/conformance/` (added with PR #39).
- **Chat history and sessions:** iOS and Android decode `sessions` and `chat/history` exactly as their schemas say: every documented field is required, cursors are one to nine decimal digits, and a history message whose `role` is not `user`, `assistant` or `tool` refuses the whole page (the chat shows its "history unavailable" state with retry) rather than being dropped on one platform and refused on the other. A new role is therefore an additive change that needs a client release and a schema update first. The reject fixtures in `tests/conformance/` hold both platforms to this.
- **Version gates:**
  - Below `min_supported_client_version`: fail closed with a clear native update prompt (never silently call incompatible routes).
  - Below `recommended_client_version`: show a non-blocking update banner while keeping supported features working.
- **Additive evolution:** Within a major contract version, changes are additive; incompatible changes require reviewed migration, epoch negotiation, and explicit capability gating.

## Progressive transport alignment (avoiding upstream deadlocks)

Dewee Gateway currently operates WebSocket RPC v3 and HTTP/SSE surfaces while native collaboration (`/v1/collab`) and shared push delivery are tracked upstream. To avoid stalling Mobile after M0 while keeping one clean contract boundary:

- **M1–M2a (Early real value):** Consume upstream mobile session (`#3228`) + existing authorized Gateway Super Agent / session chat contracts behind a typed `TransportAdapter`.
- **M2b–M3 (Full collaboration & work center):** Adopt canonical native rooms/sync (`#3230`), Work Center tasks/approvals (`#3231`, `#3328`, `#1440`), and shared push delivery (`#3345`) via the same `SyncEngine` and `CapabilityMap` without rewriting Presentation UI.
- **Deferred capabilities:** Features whose upstream contracts are not `on` render honestly with their state (`off`, `scope_required`, `forbidden`, `unsupported`), each with a one-sentence reason and next step (or stay hidden per [SCREEN-MAP.md](SCREEN-MAP.md)).

## Upstream domain ownership

Preserve existing upstream ownership rather than duplicating specs:

| Domain | Upstream tracking | Mobile gate |
|---|---|---|
| Cross-client contract coordination | [#3227](https://github.com/nextlevelbuilder/dewee/issues/3227) | M0+ |
| Native mobile OIDC session & bootstrap | [#3228](https://github.com/nextlevelbuilder/dewee/issues/3228) | M1 |
| Mobile OAuth clients `dewee-ios`, `dewee-android` (landed in `dev`, `3629c47`) | [#4256](https://github.com/nextlevelbuilder/dewee/issues/4256) | M1 |
| Published client relay schema (landed in `dev`, `b018bb2`) | [#4257](https://github.com/nextlevelbuilder/dewee/issues/4257) | M0+ |
| Super Agent / existing sessions chat | Gateway existing + `#3228` | M2a |
| Native rooms, DM, durable event sync | [#3230](https://github.com/nextlevelbuilder/dewee/issues/3230) | M2b |
| Scoped private attachments & scan gate | [#3234](https://github.com/nextlevelbuilder/dewee/issues/3234) | M2c (optional) |
| Agent tasks, inbox, approvals (reuse `#3328`, `#1440`, `#3255`) | [#3231](https://github.com/nextlevelbuilder/dewee/issues/3231) | M3 |
| Shared push registration & delivery outbox | [#3345](https://github.com/nextlevelbuilder/dewee/issues/3345) | M3 |
| MCP Forms/Apps & portable plugin packages | [#3232](https://github.com/nextlevelbuilder/dewee/issues/3232), [#3233](https://github.com/nextlevelbuilder/dewee/issues/3233) | M4 (optional) |
| Workspace provisioning & Setup Concierge | [#3229](https://github.com/nextlevelbuilder/dewee/issues/3229) | M6 (V2) |
| Remote DevBox, Device Protocol, Computer Use | [#3235](https://github.com/nextlevelbuilder/dewee/issues/3235), `#3258`, `#3259` | M7 (V3) |
| Cross-workspace federation | [#3236](https://github.com/nextlevelbuilder/dewee/issues/3236) | M7 (V3) |

## Delivery semantics, parity & negative tests

- Verified principal, workspace, and current ACL enforced server-side on every request, retry, replay, attach, and approval.
- Typed scoped requests carry stable IDs / idempotency keys (`client_message_id`, `action_id`), deadlines, and durable server ACK after commit.
- Separate states explicitly: `accepted`, `pending`, `denied`, `failed`, `cancelled`, `unknown`. Reconcile unknown effects via opaque cursor or receipt query; never blind-replay uncertain side effects.
- Every client integration records parity across Gateway API/RPC, CLI/MCP, CCP/RGD/ACP, and Gateway Traces (or explicit N/A rationale).
- Required negative contract tests: wrong tenant/workspace, removed member, expired ticket/session, stale or already-resolved approval, lost ACK, duplicate delivery, private outcome leak, and cross-client resume.

## Adaptive Intelligence contract consumption

[Design](ADAPTIVE-INTELLIGENCE.md) uses Gateway-owned scoped candidate/revision/TTL, capability, policy/receipt and effective target contracts; version pins and conformance fixtures, no handwritten competing schema. Deterministic authorization never client-side or model-derived. New wire shapes remain proposals.
