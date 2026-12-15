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
`pinned` to contract version `2026-12-15`:

| Field | Value |
|---|---|
| Path | `apps/dewee-app/contracts/client-api/v1/openapi.json` (with its upstream `manifest.json`) |
| Commit | `b018bb2cb07f7de2c801ba748c0c2c951e9eac47` (`nextlevelbuilder/dewee` `dev`) |
| Digest | `sha256:edb75c1c46dacb40a88b1cf5490d72e5af1f099769d199e7db5f7d95fc5d025c`, equal to the upstream manifest entry |
| URL | [openapi.json at b018bb2](https://github.com/nextlevelbuilder/dewee/blob/b018bb2cb07f7de2c801ba748c0c2c951e9eac47/apps/dewee-app/contracts/client-api/v1/openapi.json) |

To check a new upstream revision, export the file from that commit and compare its SHA-256 with
`schema_digest` (`git show <commit>:<path> | sha256sum`).

Every fixture in `tests/conformance/` was checked against the matching component of this schema.
The fixtures that drifted were brought in line. The remaining differences are client rules
stricter or more tolerant than the schema, tracked in
[#46](https://github.com/nextlevelbuilder/dewee-mobile-app/issues/46). The schemas under
`tests/conformance/schemas/` are still the provisional fixture checks modelled from upstream
commit `da9126b`; they are not contract authority. Still open:

1. Pin the generators (candidates: `swift-openapi-generator`, OpenAPI Generator for Kotlin with
   `kotlinx.serialization`) with their versions and configs, and switch `status` to `published`.
2. Replace the provisional schemas with the published ones, or validate the fixtures against the
   pinned schema in CI, and keep the golden fixtures passing.

## Updating the fixture digest

After a reviewed fixture or schema change:

```sh
python3 tests/conformance/tools/validate_conformance.py --write-digest
```

The command writes the digest only when every fixture still meets its `accept`/`reject` expectation.
