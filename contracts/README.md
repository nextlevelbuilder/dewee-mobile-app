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
([dewee#4257](https://github.com/nextlevelbuilder/dewee/issues/4257)). Two sources are `pinned` to
contract version `2026-12-28`, both at `nextlevelbuilder/dewee` `dev` commit
`19b5be8e7aa6ca4001bc5ae52ac36e6cd06cbe3e`, under
`apps/dewee-app/contracts/client-api/v1/` (private repository):

| Source | File | Digest |
|---|---|---|
| `dewee-client-relay-v1` | [`openapi.json`](https://github.com/nextlevelbuilder/dewee/blob/19b5be8e7aa6ca4001bc5ae52ac36e6cd06cbe3e/apps/dewee-app/contracts/client-api/v1/openapi.json) | `sha256:3af79462b2b2a8359d1de03bae07adde6bc2ab7e00088a4364d8953819a68980` |
| `dewee-collab-rooms-v0` | [`collab-v0.schema.json`](https://github.com/nextlevelbuilder/dewee/blob/19b5be8e7aa6ca4001bc5ae52ac36e6cd06cbe3e/apps/dewee-app/contracts/client-api/v1/collab-v0.schema.json) | `sha256:2e1c885768159f9b7168f394fd90897b53b88b5a639a804270f193cd6da1b202` |

Both digests equal the entries of the upstream manifest. The room schema calls itself mutable until
interoperability testing completes, and the relay does not yet let the iOS or Android client hold its
`collab` scope: the apps must not request that scope.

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

To repin: update the commit, digest, version and URL of each source in `manifest.json`, mirror the
upstream golden files and room vectors again when they changed, run the check above with
`collab-v0.schema.json` exported beside the OpenAPI document, then write the fixture digest.

Still open: pin the generators (candidates: `swift-openapi-generator`, OpenAPI Generator for Kotlin
with `kotlinx.serialization`) with their versions and configs, and switch `status` to `published`.

## Updating the fixture digest

After a reviewed fixture or schema change:

```sh
python3 tests/conformance/tools/validate_conformance.py --write-digest
```

The command writes the digest only when every fixture still meets its `accept`/`reject` expectation.
