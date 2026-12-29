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
  * "relay_fixtures" (routes the platform loaders adopt one by one), "upstream_fixtures"
    (verbatim Gateway golden files, pinned by SHA-256) and "staged_fixtures" (routes no app
    decodes yet) follow the same rules;
  * every file under vectors/ is listed in "vectors", is the pinned mirror and is made of
    {schema, valid, body} cases; with --openapi each case is checked against the schema of its
    source, read from the file of that name beside the OpenAPI document;
  * SSE fixtures parse into frames, known events validate against
    $defs/<event>, unknown events are skipped, and the stream ends with a
    terminal frame;
  * contracts/manifest.json matches contracts/manifest.schema.json, every source meets
    the rules of its status, and its fixture digest matches the canonical digest of the suite;
  * with --openapi PATH, the file is the pinned revision (SHA-256 and version) and every fixture
    that names an OpenAPI component gets the answer its entry records. An entry whose client
    expectation differs from the published schema must say why in "divergence".

Usage:
  python3 tests/conformance/tools/validate_conformance.py           # check
  python3 tests/conformance/tools/validate_conformance.py --openapi PATH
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
    "pattern", "minLength", "maxLength", "minimum", "maximum", "minItems", "maxItems", "$ref", "$defs",
}
SUPPORTED_KEYWORDS = ANNOTATIONS | ASSERTIONS
# Only the published OpenAPI document may use these; the suite's own schemas stay simpler.
# discriminator only names which oneOf branch applies, so it asserts nothing by itself.
OPENAPI_KEYWORDS = SUPPORTED_KEYWORDS | {"oneOf", "anyOf", "format", "discriminator"}
FORMATS = {
    "uuid": re.compile(r"[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}"),
    "date-time": re.compile(r"\d{4}-\d{2}-\d{2}[Tt]\d{2}:\d{2}:\d{2}(\.\d+)?([Zz]|[+-]\d{2}:\d{2})"),
    "email": re.compile(r"[^@\s]+@[^@\s]+"),
    "uri": re.compile(r"[A-Za-z][A-Za-z0-9+.-]*:\S+"),
    "binary": re.compile(r".*", re.DOTALL),
}
FIXTURE_LISTS = ("fixtures", "relay_fixtures", "upstream_fixtures", "staged_fixtures")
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


def check_schema(schema: Any, root: dict, where: str = "#", allowed: set[str] = SUPPORTED_KEYWORDS) -> None:
    """Raise SchemaError when a schema uses keywords or refs this validator cannot enforce."""
    if isinstance(schema, bool):
        return
    if not isinstance(schema, dict):
        raise SchemaError(f"{where}: schema must be an object or boolean")
    unknown = set(schema) - allowed
    if unknown:
        raise SchemaError(f"{where}: unsupported keyword(s) {sorted(unknown)}")
    if "$ref" in schema:
        _resolve(schema["$ref"], root)
    if "pattern" in schema:
        re.compile(schema["pattern"])
    if "format" in schema and schema["format"] not in FORMATS:
        raise SchemaError(f"{where}: unsupported format {schema['format']!r}")
    for key in ("properties", "$defs"):
        for name, sub in schema.get(key, {}).items():
            check_schema(sub, root, f"{where}/{key}/{name}", allowed)
    for key in ("oneOf", "anyOf"):
        for i, sub in enumerate(schema.get(key, [])):
            check_schema(sub, root, f"{where}/{key}/{i}", allowed)
    for key in ("additionalProperties", "items"):
        if key in schema:
            check_schema(schema[key], root, f"{where}/{key}", allowed)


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
    for key in ("oneOf", "anyOf"):
        if key in schema:
            matched = sum(not validate(sub, value, root, path) for sub in schema[key])
            if matched == 0 or (key == "oneOf" and matched > 1):
                errors.append(f"{path}: matches {matched} of the {len(schema[key])} {key} schemas")
    if isinstance(value, str):
        if "format" in schema and not FORMATS[schema["format"]].fullmatch(value):
            errors.append(f"{path}: is not a {schema['format']}")
        if "minLength" in schema and len(value) < schema["minLength"]:
            errors.append(f"{path}: shorter than {schema['minLength']}")
        if "maxLength" in schema and len(value) > schema["maxLength"]:
            errors.append(f"{path}: longer than {schema['maxLength']}")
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
        if "maxItems" in schema and len(value) > schema["maxItems"]:
            errors.append(f"{path}: more than {schema['maxItems']} items")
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


def validate_frame(schema: dict, event: str, payload: Any) -> list[str]:
    """Validate one parsed frame, as a published fixture carries it; unknown events are skipped."""
    defs = schema.get("$defs", {})
    if event not in defs or "." not in event:
        return []
    return validate(defs[event], payload, schema, f"frame ({event})")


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
    entries = all_entries(index)
    listed = [entry["file"] for entry in entries]
    on_disk = sorted(p.relative_to(suite).as_posix() for p in (suite / "fixtures").rglob("*") if p.is_file())
    for rel in sorted(set(on_disk) - set(listed)):
        problems.append(f"{rel}: fixture is not listed in index.json")
    for rel in sorted({r for r in listed if listed.count(r) > 1}):
        problems.append(f"{rel}: listed more than once in index.json")

    for entry in entries:
        rel, expect = entry["file"], entry.get("expect")
        if expect not in {"accept", "reject"}:
            problems.append(f"{rel}: expect must be accept or reject")
            continue
        if not entry.get("case"):
            problems.append(f"{rel}: missing case description")
        problems += [f"{rel}: {p}" for p in divergence_problems(entry)]
        name, _, fragment = entry.get("schema", "").partition("#")
        root = schemas.get(name)
        path = suite / rel
        if root is None:
            problems.append(f"{rel}: unknown or invalid schema {entry.get('schema')!r}")
            continue
        if not path.is_file():
            problems.append(f"{rel}: listed but missing")
            continue
        try:
            schema = _resolve("#" + fragment, root) if fragment else root
            if path.suffix == ".sse":
                errors = validate_stream(root, path.read_text(encoding="utf-8"))
            else:
                body = load_json(path)
                if "upstream_sha256" in entry:
                    problems += [f"{rel}: {p}" for p in upstream_problems(entry, path, body)]
                    body = body["body"]
                if entry.get("component") == "ChatStreamFrame":
                    errors = validate_frame(root, body["event"], body["data"])
                else:
                    errors = validate(schema, body, root)
        except json.JSONDecodeError as exc:
            errors = [f"not JSON ({exc.msg})"]
        except (SchemaError, KeyError, TypeError) as exc:
            problems.append(f"{rel}: cannot be checked: {exc}")
            continue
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
    return problems + vector_problems(suite, index)


def vector_problems(suite: Path, index: dict) -> list[str]:
    """Mirrored contract vectors: listed once, unchanged, and made of {schema, valid, body} cases."""
    problems: list[str] = []
    listed = [entry["file"] for entry in index.get("vectors", [])]
    on_disk = [p.relative_to(suite).as_posix() for p in (suite / "vectors").rglob("*") if p.is_file()]
    for rel in sorted(set(on_disk) - set(listed)):
        problems.append(f"{rel}: vector file is not listed in index.json")
    for entry in index.get("vectors", []):
        path = suite / entry["file"]
        if not path.is_file():
            problems.append(f"{entry['file']}: listed but missing")
            continue
        if entry.get("upstream_sha256") != hashlib.sha256(path.read_bytes().replace(b"\r\n", b"\n")).hexdigest():
            problems.append(f"{entry['file']}: differs from the pinned upstream file")
        cases = load_json(path)
        if not (isinstance(cases, list) and cases and all(
                isinstance(c, dict) and {"schema", "valid", "body"} <= set(c) for c in cases)):
            problems.append(f"{entry['file']}: not a list of {{schema, valid, body}} cases")
    return problems


def check_vectors(beside: Path, suite: Path = SUITE_DIR, manifest: Path = MANIFEST) -> tuple[list[str], int]:
    """Check each vector against its pinned schema file in `beside`. Returns (problems, cases checked)."""
    sources = {s["name"]: s for s in load_json(manifest)["sources"]}
    problems: list[str] = []
    checked = 0
    for entry in load_json(suite / "index.json").get("vectors", []):
        source = sources[entry["source"]]
        path = beside / Path(source["upstream_path"]).name
        if not path.is_file():
            problems.append(f"{entry['file']}: export {path.name} beside the OpenAPI document")
            continue
        if "sha256:" + hashlib.sha256(path.read_bytes()).hexdigest() != source["schema_digest"]:
            problems.append(f"{path.name}: digest is not the one contracts/manifest.json pins")
            continue
        doc = load_json(path)
        for index, case in enumerate(load_json(suite / entry["file"])):
            where = f"{entry['file']}[{index}] {case['schema']}"
            schema = doc["$defs"].get(case["schema"])
            if schema is None:
                problems.append(f"{where}: no such definition")
                continue
            checked += 1
            try:
                check_schema(schema, doc, f"#/$defs/{case['schema']}", OPENAPI_KEYWORDS)
                errors = validate(schema, case["body"], doc)
            except SchemaError as exc:
                problems.append(f"{where}: {exc}")
                continue
            if case["valid"] and errors:
                problems.append(f"{where}: the schema refuses a valid case: " + "; ".join(errors))
            if not case["valid"] and not errors:
                problems.append(f"{where}: the schema accepts an invalid case")
    return problems, checked


def all_entries(index: dict) -> list[dict]:
    return [entry for name in FIXTURE_LISTS for entry in index.get(name, [])]


def published_expect(entry: dict) -> str:
    """What the published schema says about the fixture: `published`, or the client expectation."""
    return entry.get("published", entry["expect"])


def divergence_problems(entry: dict) -> list[str]:
    """A client expectation that differs from the published schema is labelled with its reason."""
    differs = published_expect(entry) != entry["expect"]
    if differs and not entry.get("divergence"):
        return ["the published schema disagrees, so the entry needs a divergence reason"]
    if not differs and "divergence" in entry:
        return ["divergence is set, but the published schema agrees"]
    if "published" in entry and not entry.get("component"):
        return ["published needs the OpenAPI component it speaks for"]
    return []


def upstream_problems(entry: dict, path: Path, wrapper: Any) -> list[str]:
    """A mirrored Gateway fixture is byte-identical to upstream and indexed as upstream labels it."""
    digest = hashlib.sha256(path.read_bytes().replace(b"\r\n", b"\n")).hexdigest()
    problems = []
    if entry["upstream_sha256"] != digest:
        problems.append("differs from the pinned upstream file")
    if wrapper.get("schema") != entry.get("component"):
        problems.append(f"upstream names component {wrapper.get('schema')!r}")
    if wrapper.get("valid") is not (published_expect(entry) == "accept"):
        problems.append("upstream labels its validity differently")
    return problems


def route_key(route: str) -> str:
    return re.sub(r"\{[^}]*\}", "{}", route)


def served_components(operation: dict, status: int | None, doc: dict) -> set[str]:
    """Components an operation sends with a status. Without one: its success answers and its request body."""
    bodies = [r for code, r in operation.get("responses", {}).items()
              if (code == str(status) if status else code.startswith("2"))]
    if status is None:
        bodies.append(operation.get("requestBody", {}))
    names: set[str] = set()
    for body in bodies:
        body = _resolve(body["$ref"], doc) if "$ref" in body else body
        for media, content in body.get("content", {}).items():
            if media == "text/event-stream":
                # A stream is published as text; its frame component is the one told apart by event name.
                names |= {name for name, schema in doc["components"]["schemas"].items()
                          if schema.get("discriminator", {}).get("propertyName") == "event"}
            elif "$ref" in content.get("schema", {}):
                names.add(content["schema"]["$ref"].rsplit("/", 1)[-1])
    return names


def route_problems(route: str, component: str, operations: dict[str, dict], doc: dict) -> list[str]:
    """The route is published and answers (or takes) this component with this status."""
    match = re.fullmatch(r"(.*?)(?: \(HTTP (\d+)\))?", route)
    name, status = match[1], int(match[2]) if match[2] else None
    if not re.match(r"[A-Z]+ /", name):
        # Any relay route: only the shared error answers can be meant.
        answers = doc["components"].get("responses", {}).values()
        shared = {n for body in answers for n in served_components({"responses": {"200": body}}, None, doc)}
        return [] if component in shared else [f"{component} is not a shared answer of the relay"]
    operation = operations.get(route_key(name))
    if operation is None:
        return [f"route {name!r} is not published"]
    if component not in served_components(operation, status, doc):
        return [f"route {route!r} does not publish {component}"]
    return []


def check_openapi(path: Path, suite: Path = SUITE_DIR, manifest: Path = MANIFEST) -> tuple[list[str], int]:
    """Check fixtures against the pinned OpenAPI document. Returns (problems, fixtures checked)."""
    source = next(s for s in load_json(manifest)["sources"] if s["name"] == "dewee-client-relay-v1")
    digest = "sha256:" + hashlib.sha256(path.read_bytes()).hexdigest()
    if digest != source["schema_digest"]:
        return [f"{path.name}: digest is {digest}, contracts/manifest.json pins {source['schema_digest']}"], 0
    doc = load_json(path)
    problems: list[str] = []
    if doc["info"]["version"] != source["contract_version"]:
        problems.append(f"{path.name}: version {doc['info']['version']} is not {source['contract_version']}")
    components = doc["components"]["schemas"]
    base = doc["servers"][0]["url"]
    operations = {
        route_key(f"{method.upper()} {base}{url}"): operation
        for url, item in doc["paths"].items() for method, operation in item.items() if isinstance(operation, dict)
    }
    checked = 0
    for entry in all_entries(load_json(suite / "index.json")):
        rel, name = entry["file"], entry.get("component")
        if name is None:
            problems.append(f"{rel}: names no OpenAPI component")
            continue
        if name not in components:
            problems.append(f"{rel}: no OpenAPI component {name!r}")
            continue
        problems += [f"{rel}: {p}" for p in route_problems(entry["route"], name, operations, doc)]
        checked += 1
        try:
            check_schema(components[name], doc, f"#/components/schemas/{name}", OPENAPI_KEYWORDS)
            errors = openapi_errors(components[name], name, suite / rel, doc, "upstream_sha256" in entry)
        except SchemaError as exc:
            problems.append(f"{rel}: {name}: {exc}")
            continue
        expected = published_expect(entry)
        if expected == "accept" and errors:
            problems.append(f"{rel}: the published {name} refuses it: " + "; ".join(errors))
        if expected == "reject" and not errors:
            problems.append(f"{rel}: the published {name} accepts it; label the entry")
    return problems, checked


def openapi_errors(schema: dict, name: str, path: Path, doc: dict, wrapped: bool) -> list[str]:
    if path.suffix != ".sse":
        body = load_json(path)
        return validate(schema, body["body"] if wrapped else body, doc)
    # One component describes one frame; whether a stream ends properly is a client rule.
    events = {_resolve(b["$ref"], doc)["properties"]["event"]["const"] for b in schema["oneOf"]}
    errors: list[str] = []
    for index, frame in enumerate(parse_sse(path.read_text(encoding="utf-8"))):
        if frame.event not in events:
            continue
        try:
            data = json.loads(frame.data) if frame.data else {}
        except json.JSONDecodeError as exc:
            errors.append(f"frame {index} ({frame.event}): data is not JSON ({exc.msg})")
            continue
        errors += validate(schema, {"event": frame.event, "data": data}, doc, f"frame {index}")
    return errors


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
    parser.add_argument("--openapi", type=Path, metavar="PATH",
                        help="also check the fixtures against a local copy of the pinned OpenAPI document")
    args = parser.parse_args(argv)

    problems = check_suite()
    checked = 0
    if args.openapi:
        found, checked = check_openapi(args.openapi)
        problems += found
        found, cases = check_vectors(args.openapi.parent)
        problems += found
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
    entries = all_entries(load_json(SUITE_DIR / "index.json"))
    print(f"OK {len(entries)} fixtures, digest {digest}")
    if args.openapi:
        print(f"OK {cases} contract vectors against their schema")
        diverging = [entry for entry in entries if "divergence" in entry]
        print(f"OK {checked} fixtures against the published schema, {len(diverging)} labelled divergences:")
        for entry in diverging:
            print(f"  {entry['file']}: client {entry['expect']}, published {published_expect(entry)}: {entry['divergence']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
