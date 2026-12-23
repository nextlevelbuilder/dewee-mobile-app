# Contracts

Provenance for every wire contract the iOS and Android apps consume from the Dewee Gateway client
relay (`/api/client/v1`). The Gateway is authoritative; this directory never holds a hand-maintained
fork of an upstream schema. See [docs/CONTRACTS.md](../docs/CONTRACTS.md).

## Provenance rule

1. Every consumed schema has one entry in [`manifest.json`](manifest.json), validated against
   [`manifest.schema.json`](manifest.schema.json) in CI.
2. A **published** source pins the upstream repository, path, 40-character commit SHA, SHA-256
   schema digest, contract version and URL, and the generator name, version and config used for
   Swift and Kotlin codegen.
3. A **pinned** source pins the same upstream fields but has no generator yet: the apps still use
   hand-written models checked against the shared fixtures. Adding a generator makes it published.
4. An **unpublished** source has no upstream schema to pin. It names the upstream issue that will
   publish one and the upstream commit and paths it was modelled from, and it may not claim a
   schema digest, contract version or URL. The validator enforces all three rules.
5. Upstream schemas are pinned by digest and URL, not copied here. This repository holds no copy
   of an upstream schema file.
6. `golden_fixtures.digest` is the canonical SHA-256 of [`tests/conformance/`](../tests/conformance/)
   (JSON is hashed after parsing with sorted keys, SSE after normalising line endings, so a CRLF
   checkout hashes the same). Changing any fixture or schema without updating it fails CI.

## Current state

The Gateway publishes the client relay as OpenAPI 3.1
([dewee#4257](https://github.com/nextlevelbuilder/dewee/issues/4257)). `dewee-client-relay-v1` is
`pinned` to contract version `2026-12-16`:

| Field | Value |
|---|---|
| Path | `apps/dewee-app/contracts/client-api/v1/openapi.json` (with its upstream `manifest.json`) |
| Commit | `807df9f881d4fe76dcc203e340bf85bb08dc987f` (`nextlevelbuilder/dewee` `dev`) |
| Digest | `sha256:76493d25d0ce22efe63b2e4b62f9e3ecdd83def6af07020d5781ff3282f2b72e`, equal to the upstream manifest entry |
| URL | [openapi.json at 807df9f](https://github.com/nextlevelbuilder/dewee/blob/807df9f881d4fe76dcc203e340bf85bb08dc987f/apps/dewee-app/contracts/client-api/v1/openapi.json) (private repository) |

To check a new upstream revision, export the file from that commit and compare its SHA-256 with
`schema_digest` (`git show <commit>:<path> | sha256sum`).

Every fixture in `tests/conformance/` names its component of this schema. The Gateway repository is
private, so CI checks the fixtures only against the client checks in `tests/conformance/schemas/`,
which are not contract authority. The check against the published document is an optional argument of
the validator, run locally by someone with access:

```sh
python3 tests/conformance/tools/validate_conformance.py --openapi <path to the exported openapi.json>
```

It refuses a file whose digest is not the pinned one. Where a client rule is deliberately stricter or
more tolerant than the schema, the entry in `tests/conformance/index.json` says so in `divergence`,
and an unlabelled difference fails. See
[tests/conformance/README.md](../tests/conformance/README.md#check-against-the-published-schema).

To repin: update the commit, digest, version and URL in `manifest.json`, mirror the upstream golden
files again when they changed, run the check above, then write the fixture digest.

Still open: pin the generators (candidates: `swift-openapi-generator`, OpenAPI Generator for Kotlin
with `kotlinx.serialization`) with their versions and configs, and switch `status` to `published`.

## Updating the fixture digest

After a reviewed fixture or schema change:

```sh
python3 tests/conformance/tools/validate_conformance.py --write-digest
```

The command writes the digest only when every fixture still meets its `accept`/`reject` expectation.
