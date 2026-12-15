#!/usr/bin/env python3
"""Validate the golden conformance fixtures against their JSON Schemas.

Standard library only. Implements the subset of JSON Schema 2020-12 the schemas in
tests/conformance/schemas use, and refuses any keyword outside that subset, so an
unsupported keyword fails loudly instead of being skipped (which would let every
fixture pass).

Checks:
  * every schema uses only supported keywords and resolvable local $refs;
  * every fixture under fixtures/ is listed exactly once in index.json, and back;
  * "accept" fixtures validate and "reject" fixtures fail (fail-closed cases);
  * SSE fixtures parse into frames, known events validate against
    $defs/<event>, unknown events are skipped, and the stream ends with a
    terminal frame;
  * contracts/manifest.json matches contracts/manifest.schema.json, every source meets
    the rules of its status, and its fixture digest matches the canonical digest of the suite.

Usage:
  python3 tests/conformance/tools/validate_conformance.py           # check
  python3 tests/conformance/tools/validate_conformance.py --write-digest
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any

SUITE_DIR = Path(__file__).resolve().parent.parent
REPO_ROOT = SUITE_DIR.parent.parent
MANIFEST = REPO_ROOT / "contracts" / "manifest.json"
MANIFEST_SCHEMA = REPO_ROOT / "contracts" / "manifest.schema.json"

ANNOTATIONS = {"$schema", "$id", "title", "description", "$comment", "examples"}
ASSERTIONS = {
    "type", "properties", "required", "additionalProperties", "items", "enum", "const",
    "pattern", "minLength", "minimum", "maximum", "minItems", "$ref", "$defs",
}
SUPPORTED_KEYWORDS = ANNOTATIONS | ASSERTIONS
TERMINAL_EVENTS = {"message.completed", "chat.error", "chat.stopped"}


class SchemaError(Exception):
    """The schema itself is invalid or uses an unsupported keyword."""


def _type_matches(expected: str, value: Any) -> bool:
    if expected == "object":
        return isinstance(value, dict)
    if expected == "array":
        return isinstance(value, list)
    if expected == "string":
        return isinstance(value, str)
    if expected == "boolean":
        return isinstance(value, bool)
    if expected == "null":
        return value is None
    if expected == "integer":
        return isinstance(value, int) and not isinstance(value, bool)
    if expected == "number":
        return isinstance(value, (int, float)) and not isinstance(value, bool)
    raise SchemaError(f"unknown type {expected!r}")


def _resolve(ref: str, root: dict) -> dict:
    if not ref.startswith("#/"):
        raise SchemaError(f"only local $ref is supported: {ref!r}")
    node: Any = root
    for part in ref[2:].split("/"):
        if not isinstance(node, dict) or part not in node:
            raise SchemaError(f"unresolvable $ref {ref!r}")
        node = node[part]
    if not isinstance(node, dict):
        raise SchemaError(f"$ref {ref!r} is not a schema object")
    return node


def check_schema(schema: Any, root: dict, where: str = "#") -> None:
    """Raise SchemaError when a schema uses keywords or refs this validator cannot enforce."""
    if isinstance(schema, bool):
        return
    if not isinstance(schema, dict):
        raise SchemaError(f"{where}: schema must be an object or boolean")
    unknown = set(schema) - SUPPORTED_KEYWORDS
    if unknown:
        raise SchemaError(f"{where}: unsupported keyword(s) {sorted(unknown)}")
    if "$ref" in schema:
        _resolve(schema["$ref"], root)
    if "pattern" in schema:
        re.compile(schema["pattern"])
    for key in ("properties", "$defs"):
        for name, sub in schema.get(key, {}).items():
            check_schema(sub, root, f"{where}/{key}/{name}")
    for key in ("additionalProperties", "items"):
        if key in schema:
            check_schema(schema[key], root, f"{where}/{key}")


def validate(schema: Any, value: Any, root: dict, path: str = "$") -> list[str]:
    """Return a list of violations (empty when valid)."""
    if schema is True:
        return []
    if schema is False:
        return [f"{path}: no value is allowed here"]
    errors: list[str] = []
    if "$ref" in schema:
        errors += validate(_resolve(schema["$ref"], root), value, root, path)
    if "type" in schema:
        types = schema["type"] if isinstance(schema["type"], list) else [schema["type"]]
        if not any(_type_matches(t, value) for t in types):
            return errors + [f"{path}: expected type {types}, got {type(value).__name__}"]
    if "const" in schema and value != schema["const"]:
        errors.append(f"{path}: expected const {schema['const']!r}")
    if "enum" in schema and value not in schema["enum"]:
        errors.append(f"{path}: {value!r} is not one of {schema['enum']}")
    if isinstance(value, str):
        if "minLength" in schema and len(value) < schema["minLength"]:
            errors.append(f"{path}: shorter than {schema['minLength']}")
        if "pattern" in schema and not re.search(schema["pattern"], value):
            errors.append(f"{path}: does not match {schema['pattern']!r}")
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        if "minimum" in schema and value < schema["minimum"]:
            errors.append(f"{path}: below minimum {schema['minimum']}")
        if "maximum" in schema and value > schema["maximum"]:
            errors.append(f"{path}: above maximum {schema['maximum']}")
    if isinstance(value, list):
        if "minItems" in schema and len(value) < schema["minItems"]:
            errors.append(f"{path}: fewer than {schema['minItems']} items")
        if "items" in schema:
            for i, item in enumerate(value):
                errors += validate(schema["items"], item, root, f"{path}[{i}]")
    if isinstance(value, dict):
        for name in schema.get("required", []):
            if name not in value:
                errors.append(f"{path}: missing required {name!r}")
        props = schema.get("properties", {})
        for name, item in value.items():
            if name in props:
                errors += validate(props[name], item, root, f"{path}.{name}")
            elif "additionalProperties" in schema:
                errors += validate(schema["additionalProperties"], item, root, f"{path}.{name}")
    return errors


@dataclass(frozen=True)
class Frame:
    event: str
    data: str


def parse_sse(text: str) -> list[Frame]:
    """Parse an SSE body into frames (event defaults to "message"; comments ignored)."""
    frames: list[Frame] = []
    event, data, seen = "message", [], False
    for line in text.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
        if line == "":
            if seen:
                frames.append(Frame(event, "\n".join(data)))
            event, data, seen = "message", [], False
            continue
        if line.startswith(":"):
            continue
        field, _, raw = line.partition(":")
        raw = raw[1:] if raw.startswith(" ") else raw
        if field == "event":
            event, seen = raw, True
        elif field == "data":
            data.append(raw)
            seen = True
    if seen:
        frames.append(Frame(event, "\n".join(data)))
    return frames


def validate_stream(schema: dict, text: str) -> list[str]:
    """Validate an SSE chat stream: known frames against $defs/<event>, terminal frame required."""
    defs = schema.get("$defs", {})
    errors: list[str] = []
    frames = parse_sse(text)
    known = [f for f in frames if f.event in defs and "." in f.event]
    for index, frame in enumerate(frames):
        if frame.event not in defs or "." not in frame.event:
            continue  # unknown event names are skipped for forward compatibility
        try:
            payload = json.loads(frame.data) if frame.data else {}
        except json.JSONDecodeError as exc:
            errors.append(f"frame {index} ({frame.event}): data is not JSON ({exc.msg})")
            continue
        errors += validate(defs[frame.event], payload, schema, f"frame {index} ({frame.event})")
    if not known or known[-1].event not in TERMINAL_EVENTS:
        errors.append("stream does not end with message.completed, chat.error or chat.stopped")
    return errors


def load_json(path: Path) -> Any:
    with path.open(encoding="utf-8") as handle:
        return json.load(handle)


def canonical_bytes(path: Path) -> bytes:
    """Line-ending and formatting independent bytes, so CRLF checkouts hash the same."""
    if path.suffix == ".json":
        return json.dumps(load_json(path), sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()
    return path.read_text(encoding="utf-8").replace("\r\n", "\n").encode()


def suite_digest(suite: Path = SUITE_DIR) -> str:
    files = sorted(
        p for p in suite.rglob("*")
        if p.is_file() and p.suffix in {".json", ".sse"} and "tools" not in p.relative_to(suite).parts
    )
    digest = hashlib.sha256()
    for path in files:
        digest.update(path.relative_to(suite).as_posix().encode() + b"\0")
        digest.update(canonical_bytes(path) + b"\0")
    return "sha256:" + digest.hexdigest()


def check_suite(suite: Path = SUITE_DIR) -> list[str]:
    problems: list[str] = []
    schemas: dict[str, dict] = {}
    for path in sorted((suite / "schemas").glob("*.json")):
        rel = path.relative_to(suite).as_posix()
        try:
            schema = load_json(path)
            check_schema(schema, schema)
            schemas[rel] = schema
        except (SchemaError, json.JSONDecodeError, re.error) as exc:
            problems.append(f"{rel}: invalid schema: {exc}")

    index = load_json(suite / "index.json")
    if index.get("synthetic") is not True:
        problems.append("index.json: fixtures must be declared synthetic")
    listed = [entry["file"] for entry in index.get("fixtures", [])]
    on_disk = sorted(p.relative_to(suite).as_posix() for p in (suite / "fixtures").rglob("*") if p.is_file())
    for rel in sorted(set(on_disk) - set(listed)):
        problems.append(f"{rel}: fixture is not listed in index.json")
    for rel in sorted({r for r in listed if listed.count(r) > 1}):
        problems.append(f"{rel}: listed more than once in index.json")

    for entry in index.get("fixtures", []):
        rel, expect = entry["file"], entry.get("expect")
        if expect not in {"accept", "reject"}:
            problems.append(f"{rel}: expect must be accept or reject")
            continue
        if not entry.get("case"):
            problems.append(f"{rel}: missing case description")
        schema = schemas.get(entry.get("schema", ""))
        path = suite / rel
        if schema is None:
            problems.append(f"{rel}: unknown or invalid schema {entry.get('schema')!r}")
            continue
        if not path.is_file():
            problems.append(f"{rel}: listed but missing")
            continue
        if path.suffix == ".sse":
            errors = validate_stream(schema, path.read_text(encoding="utf-8"))
        else:
            try:
                errors = validate(schema, load_json(path), schema)
            except json.JSONDecodeError as exc:
                errors = [f"not JSON ({exc.msg})"]
        if expect == "accept" and errors:
            problems.append(f"{rel}: expected accept, got: " + "; ".join(errors))
        if expect == "reject":
            locator = entry.get("expect_error")
            if not isinstance(locator, str) or not locator:
                problems.append(f"{rel}: reject entry needs an expect_error prefix naming the guard it covers")
            elif not errors:
                problems.append(f"{rel}: expected reject, but it validated")
            elif not any(error.startswith(locator) for error in errors):
                problems.append(f"{rel}: rejected for the wrong reason; expected {locator!r}, got: " + "; ".join(errors))
    return problems


PIN_FIELDS = ("upstream_path", "upstream_commit", "schema_digest", "contract_version", "schema_url")


def source_problems(source: dict) -> list[str]:
    """Status rules the manifest schema cannot express.

    published:   the upstream schema is pinned and so is the generator that turns it into code.
    pinned:      the upstream schema is pinned (path, commit, digest, version, URL); no generator yet.
    unpublished: no upstream schema exists, so nothing may claim to pin one.
    """
    status = source.get("status")
    missing = [k for k in PIN_FIELDS if source.get(k) is None]
    problems: list[str] = []
    if status == "published" and (missing or source.get("generator") is None):
        problems.append("published source needs path, commit, digest, contract version, URL and generator")
    if status == "pinned":
        if missing:
            problems.append("pinned source needs " + ", ".join(missing))
        if source.get("generator") is not None:
            problems.append("pinned source with a generator is published")
    if status == "unpublished":
        claimed = [k for k in PIN_FIELDS if source.get(k) is not None]
        if claimed or source.get("generator") is not None:
            problems.append("unpublished source cannot pin " + ", ".join(claimed or ["a generator"]))
    return problems


def check_manifest(digest: str) -> list[str]:
    schema = load_json(MANIFEST_SCHEMA)
    try:
        check_schema(schema, schema)
    except SchemaError as exc:
        return [f"contracts/manifest.schema.json: {exc}"]
    manifest = load_json(MANIFEST)
    problems = [f"contracts/manifest.json: {e}" for e in validate(schema, manifest, schema)]
    for source in manifest.get("sources", []):
        problems += [f"contracts/manifest.json: {source.get('name')}: {p}" for p in source_problems(source)]
    recorded = manifest.get("golden_fixtures", {}).get("digest")
    if recorded != digest:
        problems.append(
            f"contracts/manifest.json: golden_fixtures.digest is {recorded!r}, suite is {digest!r}; "
            "run with --write-digest after reviewing the fixture change"
        )
    return problems


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--write-digest", action="store_true", help="record the current suite digest in contracts/manifest.json")
    args = parser.parse_args(argv)

    problems = check_suite()
    digest = suite_digest()
    if args.write_digest and not problems:
        manifest = load_json(MANIFEST)
        manifest["golden_fixtures"]["digest"] = digest
        MANIFEST.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8", newline="\n")
    problems += check_manifest(digest)
    for problem in problems:
        print(f"FAIL {problem}")
    if problems:
        return 1
    count = len(load_json(SUITE_DIR / "index.json")["fixtures"])
    print(f"OK {count} fixtures, digest {digest}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
