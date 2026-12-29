# Golden conformance suite

The single set of relay fixtures for both apps. The iOS package tests read files by path through
`ConformanceFixtures`; the Android tests read `index.json` through `ConformanceSuite`. Neither
platform keeps its own copy: the tests read `tests/conformance/` in place.

**All fixtures are synthetic.** They are written by hand from the relay contract, or mirrored from the
synthetic golden files the Gateway publishes with it. None is a recorded production or customer
response, and every token value is a non-functional placeholder.

## Layout

| Path | Content |
|---|---|
| [`index.json`](index.json) | Every fixture with its route, schema, `expect` (`accept` or `reject`) and the case it covers |
| `fixtures/http/*.json` | Raw HTTP response bodies, grouped by route in the lists below |
| `fixtures/upstream/*.json` | Byte-identical mirrors of the upstream golden files for those routes: `{schema, valid, description, body}` |
| `vectors/*.json` | Byte-identical mirrors of upstream contract vectors: a list of `{schema, valid, body}` |
| `fixtures/sse/*.sse` | Raw `chat/stream` bodies: `event:` and `data:` lines, frames separated by a blank line |
| `schemas/*.schema.json` | Client checks: the fields the apps depend on, not contract authority (see [contracts/README.md](../../contracts/README.md)). An entry may point at one definition: `schemas/approvals.schema.json#/$defs/list` |
| `tools/validate_conformance.py` | Standard-library validator, run in CI by `.github/workflows/contracts-check.yml` |

## Lists in `index.json`

| List | Content | Rule for platform loaders |
|---|---|---|
| `fixtures` | Sign-in, workspaces, capabilities, chat | Every entry must have a decoder on both platforms |
| `relay_fixtures` | Approvals, interactions, tasks, teams, run timeline, account deletion, usage, search, devices, feature flags, agents, media upload, session status | A loader reads an entry once its app decodes that route |
| `upstream_fixtures` | The upstream mirrors of routes the apps decode | Decode `body` of the file, not the file itself. For `ChatStreamFrame`, `body` is `{event, data}` |
| `staged_fixtures` | Setup cards, the continuation turn and DevBoxes, hand-written and mirrored (`upstream_sha256`, read `body`) | No app has to decode them yet. A loader picks entries by `schema` once its app decodes that route |
| `vectors` | Room contract vectors | None yet: the apps cannot request the `collab` scope |

Entries share one shape: `file`, `route`, `schema`, `component` (the published OpenAPI component),
`expect`, `case`, and for a `reject` entry `expect_error`. `expect` is always what the **client** does.
Where the published schema gives another answer, `published` holds that answer and `divergence` says
why the client differs. The names of mirrored files follow upstream, so a file named `…-reject-…` can
have `expect: accept`. `upstream_sha256` pins each mirror; never edit one, mirror it again.

Upstream golden files for routes the apps do not call are left out, such as feature change requests.
Add them with the change that first calls those routes. The `*-request` mirrors of agent changes and of
the Google sheet picker pin what an app may send, so there is nothing for it to decode.

## What the platforms must do with each fixture

- **`accept`**: decode it, and keep every field the app uses. Unknown optional fields, unknown
  capability groups and unknown SSE event names are ignored (forward compatibility).
- **`reject`**: refuse it. For a security-relevant field this means failing closed: an unknown
  `token_type` is never used, and a `ui_action` with an unknown `kind`, `status`, `schema` or field is
  dropped rather than rendered. An SSE stream without a terminal frame (`message.completed`, `chat.error` or `chat.stopped`) is a failure.
- **Unknown values never grant anything.** An unknown capability `state` or `reason` decodes and
  reads as not usable; it never fails the whole answer. An unknown approval or interaction status
  keeps the list readable and offers no decision. An unknown `recovery_action`, or a `chat.error`
  without one, means no special action, and the frame stays terminal.
- **Cursors are opaque strings** of at most 512 characters, sent back unchanged.
- **Permission fields are required.** `actionable`, `approve_allowed`, `can_decide`, `effective` and
  the `blocked` of an account deletion are never assumed when they are missing.
- **Values that are not set** follow the relay: `command_execution` is `null` for every interaction that
  is not an approved exec case, `progress_step` and `completed_at` of a task are absent, and only a
  workflow approval (`workflow_node`, `workflow_publish`) has an empty `command_hash`. None of these
  may fail the list.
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

### Check against the published schema

The Gateway repository is private, so its OpenAPI document is not copied here and CI does not have it.
Someone with access exports the pinned revision and checks the fixtures locally. Export
`collab-v0.schema.json` from the same commit into the same directory, for the room vectors:

```sh
git -C <gateway checkout> show <upstream_commit>:<upstream_path> > <private path>/openapi.json
git -C <gateway checkout> show <upstream_commit>:apps/dewee-app/contracts/client-api/v1/collab-v0.schema.json > <private path>/collab-v0.schema.json
python3 tests/conformance/tools/validate_conformance.py --openapi <private path>/openapi.json
```

The commit and path are in [`contracts/manifest.json`](../../contracts/manifest.json). The file must
have the pinned digest and version. Every fixture is checked against its `component`, and its route
must publish that component with that status: `(HTTP 409)` after a route names the status, a route
without one means a success answer or the request body. The command prints each labelled divergence, and an unlabelled one fails. Run it
after every repin and after every fixture change, and keep the exported file out of this repository.
