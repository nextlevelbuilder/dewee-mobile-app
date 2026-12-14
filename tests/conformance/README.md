# Conformance fixtures

These fixtures for the Dewee client relay (`/api/client/v1`) are synthetic and written by hand.
They contain no customer data, no real tokens and no real hosts. Every identifier is invented and
every token carries the `SYNTHETIC` marker.

The relay has no published schema yet (dewee#4257). The shapes here follow the relay's
documentation and route code on `nextlevelbuilder/dewee` `dev` as read on 2026-12-15. Recorded,
digest-pinned fixtures replace them once the schema ships.

Both native clients load these same files in their unit tests (Android: JUnit, iOS: XCTest).

| File | Covers |
|---|---|
| `meta.json` | `GET /meta`, plus an unknown field that must be ignored |
| `workspaces.json` | `GET /workspaces`, with unknown fields on the list and on each workspace |
| `capabilities.json` | `GET /workspaces/{id}/capabilities`; an unknown `state` must read as not usable (fail closed) and an unknown group is ignored |
| `token-response.json` | Success body of `auth/exchange` and `auth/refresh` |
| `error-refresh-replay.json` | The 401 answer to a replayed refresh token, after which the whole sign-in is revoked |
| `chat-stream.sse` | A `chat/stream` event stream ending in `message.completed`, with an unknown event type that must be skipped |
| `pkce-rfc7636.json` | The RFC 7636 Appendix B PKCE S256 test vector |

Not yet confirmed against a recorded response: the JSON payload field names inside
`chat-stream.sse` frames (`run_id`, `session_key`, `delta`) and the workspace `status` values.
