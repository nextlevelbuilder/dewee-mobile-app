# Conformance fixtures

Synthetic, hand-written fixtures for the Dewee client relay (`/api/client/v1`). They contain no
customer data, real identifiers or credentials; every token-like value is an obvious placeholder
and every host uses the reserved `.invalid` top-level domain.

The relay has no published schema yet (dewee#4257), so these shapes are transcribed from the relay
documentation (`docs/dewee-client-oauth-and-bff.md` in `nextlevelbuilder/dewee`) and its route
source. When the schema is published, `contracts/manifest.json` pins it and the joint conformance
lane (#2) regenerates or replaces these files under the same names.

| File | Source of the shape | Notes |
|---|---|---|
| `relay/meta.json` | `GET /meta` doc section | A current server: no mobile sign-in advertised |
| `relay/meta-unknown-fields.json` | same | Unknown extra fields and no `supports` (older server) |
| `relay/meta-mobile-sign-in.proposed.json` | **Proposed, not shipped** | One way a server could advertise mobile sign-in once dewee#4256 lands |
| `relay/workspaces.json` | `GET /workspaces` | Field names unconfirmed until dewee#4257 |
| `relay/capabilities.json` | `GET /workspaces/{id}/capabilities` doc table | Includes an unknown state that must fail closed |
| `relay/error-envelope.json` | Relay error envelope | |
| `relay/token-response.json` | `ClientTokenResponse` in the relay source | Placeholder token values |
| `relay/chat-stream.sse` | `chat-stream-protocol.ts` event names, snake_case runtime frames | Comment, multi-line data, Vietnamese text, unknown event |

Consumers: `ios/Packages/*/Tests` load these files by path relative to the repository root.
