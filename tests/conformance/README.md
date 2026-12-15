# Golden conformance suite

The single set of relay fixtures intended for the future iOS (`XCTest`, #11) and Android (`JUnit`,
#12) test suites. Today only the Python validator below exercises them; loading `index.json` from
both platform test targets is acceptance on #2. Neither platform will keep its own copy. Platform tests read these files from the repository path
`tests/conformance/` (for example through a test resource link or a build step that copies the
directory). They do not duplicate them.

**All fixtures are synthetic.** They are written by hand from the modelled contract. None is a
recorded production or customer response, and every token value is a non-functional placeholder.

## Layout

| Path | Content |
|---|---|
| [`index.json`](index.json) | Every fixture with its route, schema, `expect` (`accept` or `reject`) and the case it covers |
| `fixtures/http/*.json` | Raw HTTP response bodies (`/meta`, `/workspaces`, capabilities, own chat sessions, chat history, chat abort, auth exchange and refresh, error envelopes) |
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
- Every `reject` entry names an `expect_error` prefix: the validator error that proves the specific
  guard. A fixture rejected for any other reason fails the suite, so a broken guard cannot hide behind
  an unrelated error. Platform tests should assert the same field (or stream frame) is the cause.
- `console_origin` follows the release profile: `https` only. Plain `http`, loopback included, is
  refused. A debug build that talks to a local Gateway relaxes this in its own debug-only code, never
  by loosening the shared schema.
- `error-refresh-replay-revoked.json` is the answer to a replayed refresh token. The whole sign-in is
  revoked, so the app clears its tokens and returns to sign-in. Refresh must be single-flight so that
  a legitimate concurrent refresh never triggers it.

## SSE frame rules

The iOS and Android stream parsers must match these rules exactly:

- A frame is a **known event** only when its `event:` name contains a dot (for example
  `message.delta`) and the schema has a `$defs` entry of that name. Dot-less `$defs` entries are shared
  helper definitions, not events.
- A frame without an `event:` line gets the SSE default name `message`. It has no dot, so it is
  skipped, like any other unknown or dot-less name. Skipped frames are never parsed as JSON.
- A known event whose data is not JSON, or does not match its definition, fails the stream.
- The terminal check looks only at known events: the last known event must be `message.completed`,
  `chat.error` or `chat.stopped`. Unknown frames after the terminal frame are ignored, and they never
  turn a stream without a terminal frame into a success.

## Run locally

```sh
python3 tests/conformance/tools/validate_conformance.py
(cd tests/conformance/tools && python3 -m unittest -v)
```

The validator implements only the JSON Schema keywords these schemas use. It fails on any other
keyword, so a schema can never pass because a keyword was silently ignored.
