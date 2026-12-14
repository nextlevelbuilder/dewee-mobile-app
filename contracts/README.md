# Contracts

Provenance for every wire contract the iOS and Android apps consume from the Dewee Gateway client
relay (`/api/client/v1`). The Gateway is authoritative; this directory never holds a hand-maintained
fork of an upstream schema. See [docs/CONTRACTS.md](../docs/CONTRACTS.md).

## Provenance rule

1. Every consumed schema has one entry in [`manifest.json`](manifest.json), validated against
   [`manifest.schema.json`](manifest.schema.json) in CI.
2. A **published** source pins the upstream repository, path, 40-character commit SHA, SHA-256
   schema digest and the generator name, version and config used for Swift and Kotlin codegen.
3. An **unpublished** source has no upstream schema to pin. It names the upstream issue that will
   publish one and the upstream commit and paths it was modelled from, and it may not claim a
   schema digest. The validator enforces both rules.
4. `golden_fixtures.digest` is the canonical SHA-256 of [`tests/conformance/`](../tests/conformance/)
   (JSON is hashed after parsing with sorted keys, SSE after normalising line endings, so a CRLF
   checkout hashes the same). Changing any fixture or schema without updating it fails CI.

## Current state

The relay has no published OpenAPI or JSON Schema yet
([dewee#4257](https://github.com/nextlevelbuilder/dewee/issues/4257)), so `dewee-client-relay-v1` is
`unpublished` and has no generator. The schemas under `tests/conformance/schemas/` are provisional
fixture checks modelled from upstream commit `da9126b`. They are not contract authority. When
dewee#4257 lands:

1. Record the upstream path, commit and digest, and switch `status` to `published`.
2. Pin the generators (candidates: `swift-openapi-generator`, OpenAPI Generator for Kotlin with
   `kotlinx.serialization`) with their versions and configs.
3. Replace the provisional schemas with the published ones and keep the golden fixtures passing.

## Updating the fixture digest

After a reviewed fixture or schema change:

```sh
python3 tests/conformance/tools/validate_conformance.py --write-digest
```

The command writes the digest only when every fixture still meets its `accept`/`reject` expectation.
