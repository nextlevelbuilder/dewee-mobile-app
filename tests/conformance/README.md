# Golden conformance suite

The single set of relay fixtures that the iOS (`XCTest`) and Android (`JUnit`) test suites both load.
Neither platform keeps its own copy. Platform tests read these files from the repository path
`tests/conformance/` (for example through a test resource link or a build step that copies the
directory). They do not duplicate them.

**All fixtures are synthetic.** They are written by hand from the modelled contract. None is a
recorded production or customer response, and every token value is a non-functional placeholder.

## Layout

| Path | Content |
|---|---|
| [`index.json`](index.json) | Every fixture with its route, schema, `expect` (`accept` or `reject`) and the case it covers |
| `fixtures/http/*.json` | Raw HTTP response bodies (`/meta`, `/workspaces`, capabilities, auth exchange and refresh, error envelopes) |
| `fixtures/sse/*.sse` | Raw `chat/stream` bodies: `event:` and `data:` lines, frames separated by a blank line |
| `schemas/*.schema.json` | Provisional JSON Schemas (see [contracts/README.md](../../contracts/README.md)) |
| `tools/validate_conformance.py` | Standard-library validator, run in CI by `.github/workflows/contracts-check.yml` |

## What the platforms must do with each fixture

- **`accept`**: decode it, and keep every field the app uses. Unknown optional fields, unknown
  capability groups and unknown SSE event names are ignored (forward compatibility).
- **`reject`**: refuse it. For a security-relevant field this means failing closed: an unknown
  capability `state` is never read as `on`, an unknown `token_type` is never used, and a `ui_action`
  with an unknown `kind`, `status`, `schema` or field is dropped rather than rendered. An SSE stream
  without a terminal frame (`message.completed`, `chat.error` or `chat.stopped`) is a failure.
- `error-refresh-replay-revoked.json` is the answer to a replayed refresh token. The whole sign-in is
  revoked, so the app clears its tokens and returns to sign-in. Refresh must be single-flight so that
  a legitimate concurrent refresh never triggers it.

## Run locally

```sh
python3 tests/conformance/tools/validate_conformance.py
(cd tests/conformance/tools && python3 -m unittest -v)
```

The validator implements only the JSON Schema keywords these schemas use. It fails on any other
keyword, so a schema can never pass because a keyword was silently ignored.
