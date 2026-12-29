"""Unit tests for validate_conformance (stdlib unittest; run with `python3 -m unittest discover`)."""
from __future__ import annotations

import hashlib
import json
import shutil
import tempfile
import unittest
from pathlib import Path

import validate_conformance as vc


class SchemaSubsetTests(unittest.TestCase):
    def test_unsupported_keyword_is_refused(self) -> None:
        schema = {"type": "object", "oneOf": [{"type": "string"}]}
        with self.assertRaises(vc.SchemaError):
            vc.check_schema(schema, schema)

    def test_nested_unsupported_keyword_is_refused(self) -> None:
        schema = {"properties": {"a": {"if": {"type": "string"}}}}
        with self.assertRaises(vc.SchemaError):
            vc.check_schema(schema, schema)

    def test_unresolvable_ref_is_refused(self) -> None:
        schema = {"$ref": "#/$defs/missing"}
        with self.assertRaises(vc.SchemaError):
            vc.check_schema(schema, schema)

    def test_remote_ref_is_refused(self) -> None:
        schema = {"$ref": "https://example.invalid/schema.json"}
        with self.assertRaises(vc.SchemaError):
            vc.check_schema(schema, schema)

    def test_keywords(self) -> None:
        schema = {
            "type": "object",
            "required": ["a"],
            "additionalProperties": False,
            "properties": {
                "a": {"type": "integer", "minimum": 1, "maximum": 3},
                "b": {"enum": ["x"]},
                "c": {"const": "Bearer"},
                "d": {"type": "string", "pattern": "^z", "minLength": 2},
                "e": {"type": "array", "minItems": 1, "items": {"type": "boolean"}},
            },
        }
        self.assertEqual(vc.validate(schema, {"a": 2, "b": "x", "c": "Bearer", "d": "zz", "e": [True]}, schema), [])
        bad = {"a": 9, "b": "y", "c": "MAC", "d": "a", "e": [1], "f": 1}
        errors = " ".join(vc.validate(schema, bad, schema))
        for needle in ("maximum", "not one of", "const", "match", "shorter", "expected type", "no value"):
            self.assertIn(needle, errors)
        self.assertIn("missing required", " ".join(vc.validate(schema, {}, schema)))

    def test_boolean_is_not_integer(self) -> None:
        schema = {"type": "integer"}
        self.assertNotEqual(vc.validate(schema, True, schema), [])

    def test_nullable_pattern_allows_null(self) -> None:
        schema = {"type": ["string", "null"], "pattern": "^https://"}
        self.assertEqual(vc.validate(schema, None, schema), [])
        self.assertNotEqual(vc.validate(schema, "http://x", schema), [])


class SseTests(unittest.TestCase):
    SCHEMA = {
        "$defs": {
            "message.delta": {"type": "object", "required": ["delta"]},
            "chat.stopped": {"type": "object"},
            "helper": {"type": "string"},
        }
    }

    def test_parse_handles_crlf_comments_and_multiline_data(self) -> None:
        frames = vc.parse_sse(': keepalive\r\nevent: a\r\ndata: 1\r\ndata: 2\r\n\r\nevent: b\r\ndata: {}\r\n')
        self.assertEqual(frames, [vc.Frame("a", "1\n2"), vc.Frame("b", "{}")])

    def test_unknown_event_is_skipped(self) -> None:
        text = 'event: future.thing\ndata: not json\n\nevent: chat.stopped\ndata: {}\n\n'
        self.assertEqual(vc.validate_stream(self.SCHEMA, text), [])

    def test_helper_defs_are_not_events(self) -> None:
        text = 'event: helper\ndata: not json\n\nevent: chat.stopped\ndata: {}\n\n'
        self.assertEqual(vc.validate_stream(self.SCHEMA, text), [])

    def test_missing_terminal_frame_fails(self) -> None:
        text = 'event: message.delta\ndata: {"delta":"x"}\n\n'
        self.assertIn("does not end", " ".join(vc.validate_stream(self.SCHEMA, text)))

    def test_malformed_known_frame_fails(self) -> None:
        text = 'event: message.delta\ndata: {"delta":\n\nevent: chat.stopped\ndata: {}\n\n'
        self.assertIn("not JSON", " ".join(vc.validate_stream(self.SCHEMA, text)))


class ManifestStatusTests(unittest.TestCase):
    PIN = {
        "upstream_path": "apps/x/openapi.json",
        "upstream_commit": "0" * 40,
        "schema_digest": "sha256:" + "0" * 64,
        "contract_version": "2026-12-16",
        "schema_url": "https://example.invalid/openapi.json",
    }
    GENERATOR = {"name": "gen", "version": "1.0.0", "config": "gen.yaml"}

    def test_pinned_needs_every_pin_field_and_no_generator(self) -> None:
        self.assertEqual(vc.source_problems({"status": "pinned", **self.PIN, "generator": None}), [])
        missing_url = vc.source_problems({"status": "pinned", **self.PIN, "schema_url": None, "generator": None})
        self.assertIn("schema_url", " ".join(missing_url))
        self.assertTrue(vc.source_problems({"status": "pinned", **self.PIN, "generator": self.GENERATOR}))

    def test_published_needs_a_generator(self) -> None:
        self.assertEqual(vc.source_problems({"status": "published", **self.PIN, "generator": self.GENERATOR}), [])
        self.assertTrue(vc.source_problems({"status": "published", **self.PIN, "generator": None}))

    def test_unpublished_cannot_claim_a_pin(self) -> None:
        empty = {k: None for k in self.PIN}
        self.assertEqual(vc.source_problems({"status": "unpublished", **empty, "generator": None}), [])
        self.assertTrue(vc.source_problems({"status": "unpublished", **empty, "schema_digest": self.PIN["schema_digest"]}))
        for field, value in self.PIN.items():
            with self.subTest(field=field):
                problems = vc.source_problems({"status": "unpublished", **empty, field: value, "generator": None})
                self.assertIn(field, " ".join(problems))
        self.assertTrue(vc.source_problems({"status": "unpublished", **empty, "generator": self.GENERATOR}))


class SuiteTests(unittest.TestCase):
    def test_repository_suite_passes(self) -> None:
        self.assertEqual(vc.check_suite(), [])
        self.assertEqual(vc.check_manifest(vc.suite_digest()), [])

    def _copy_suite(self) -> Path:
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp)
        suite = tmp / "conformance"
        shutil.copytree(vc.SUITE_DIR, suite, ignore=shutil.ignore_patterns("tools", "__pycache__"))
        return suite

    def test_unlisted_fixture_fails(self) -> None:
        suite = self._copy_suite()
        (suite / "fixtures" / "http" / "stray.json").write_text("{}", encoding="utf-8")
        self.assertTrue(any("not listed" in p for p in vc.check_suite(suite)))

    def test_reject_fixture_that_validates_fails(self) -> None:
        suite = self._copy_suite()
        target = suite / "fixtures" / "http" / "chat-abort-reject-missing-aborted.json"
        target.write_text(json.dumps({"aborted": True}), encoding="utf-8")
        self.assertTrue(any("expected reject" in p for p in vc.check_suite(suite)))

    def test_reject_fixture_failing_for_wrong_reason_fails(self) -> None:
        suite = self._copy_suite()
        target = suite / "fixtures" / "http" / "meta-reject-console-origin-with-path.json"
        target.write_text(json.dumps({"contract_version": 20261203, "sign_in": {"authorize_path": "/oauth/client/authorize"},
                                      "console_origin": "https://console.synthetic.example"}), encoding="utf-8")
        self.assertTrue(any("wrong reason" in p for p in vc.check_suite(suite)))

    def test_reject_entry_without_expect_error_fails(self) -> None:
        suite = self._copy_suite()
        index = json.loads((suite / "index.json").read_text(encoding="utf-8"))
        for entry in index["fixtures"]:
            entry.pop("expect_error", None)
        (suite / "index.json").write_text(json.dumps(index), encoding="utf-8")
        self.assertTrue(any("needs an expect_error" in p for p in vc.check_suite(suite)))

    def test_loopback_http_console_origin_is_refused(self) -> None:
        schema = json.loads((vc.SUITE_DIR / "schemas" / "meta.schema.json").read_text(encoding="utf-8"))
        prop = schema["properties"]["console_origin"]
        for origin in ("http://localhost", "http://127.0.0.1:8080"):
            self.assertTrue(vc.validate(prop, origin, schema), origin)
        self.assertEqual(vc.validate(prop, "https://console.synthetic.example", schema), [])

    def test_digest_ignores_line_endings_and_formatting(self) -> None:
        suite = self._copy_suite()
        before = vc.suite_digest(suite)
        target = suite / "fixtures" / "http" / "meta-ok.json"
        target.write_bytes(json.dumps(json.loads(target.read_text(encoding="utf-8"))).encode().replace(b",", b",\r\n"))
        sse = suite / "fixtures" / "sse" / "stream-text-ok.sse"
        sse.write_bytes(sse.read_bytes().replace(b"\n", b"\r\n"))
        self.assertEqual(vc.suite_digest(suite), before)

    def test_digest_changes_with_content(self) -> None:
        suite = self._copy_suite()
        before = vc.suite_digest(suite)
        (suite / "fixtures" / "http" / "workspaces-empty.json").write_text('{"workspaces": [1]}', encoding="utf-8")
        self.assertNotEqual(vc.suite_digest(suite), before)

    def _edit_entry(self, suite: Path, name: str, **changes: object) -> None:
        index = json.loads((suite / "index.json").read_text(encoding="utf-8"))
        entry = next(e for e in vc.all_entries(index) if e["file"].endswith("/" + name))
        for key, value in changes.items():
            entry.pop(key, None)
            if value is not None:
                entry[key] = value
        (suite / "index.json").write_text(json.dumps(index), encoding="utf-8")

    def test_every_list_is_checked(self) -> None:
        for name in ("approvals-ok.json", "error-client-unavailable.json"):
            with self.subTest(name=name):
                suite = self._copy_suite()
                self._edit_entry(suite, name, expect="reject", expect_error="$: anything", published="accept",
                                 divergence="test")
                self.assertTrue(any("expected reject" in p for p in vc.check_suite(suite)))

    def test_edited_upstream_mirror_fails(self) -> None:
        suite = self._copy_suite()
        target = suite / "fixtures" / "upstream" / "session-status-idle.json"
        target.write_bytes(target.read_bytes().replace(b"No run.", b"No run!"))
        self.assertTrue(any("differs from the pinned upstream file" in p for p in vc.check_suite(suite)))

    def test_upstream_mirror_survives_crlf_checkout(self) -> None:
        suite = self._copy_suite()
        target = suite / "fixtures" / "upstream" / "session-status-idle.json"
        target.write_bytes(target.read_bytes().replace(b"\n", b"\r\n"))
        self.assertEqual(vc.check_suite(suite), [])

    def test_upstream_validity_cannot_be_relabelled(self) -> None:
        suite = self._copy_suite()
        self._edit_entry(suite, "auth-reject-extra-field.json", published=None, divergence=None)
        self.assertTrue(any("labels its validity differently" in p for p in vc.check_suite(suite)))

    def test_divergence_needs_a_reason_and_a_difference(self) -> None:
        suite = self._copy_suite()
        self._edit_entry(suite, "approvals-unknown-status.json", divergence=None)
        self._edit_entry(suite, "approvals-ok.json", divergence="none")
        problems = " ".join(vc.check_suite(suite))
        self.assertIn("approvals-unknown-status.json: the published schema disagrees", problems)
        self.assertIn("approvals-ok.json: divergence is set", problems)

    def test_unknown_approval_status_cannot_hide_a_missing_permission_field(self) -> None:
        suite = self._copy_suite()
        target = suite / "fixtures" / "http" / "approvals-unknown-status.json"
        body = json.loads(target.read_text(encoding="utf-8"))
        del body["approvals"][0]["actionable"]
        target.write_text(json.dumps(body), encoding="utf-8")
        self.assertTrue(any("missing required 'actionable'" in p for p in vc.check_suite(suite)))


class RelayShapeTests(unittest.TestCase):
    """Shapes the Gateway really sends that a stricter client check would refuse, and the reverse."""

    def _errors(self, schema: str, definition: str, body: object) -> str:
        root = json.loads((vc.SUITE_DIR / "schemas" / schema).read_text(encoding="utf-8"))
        return " ".join(vc.validate(root["$defs"][definition], body, root))

    def _body(self, name: str) -> dict:
        return json.loads((vc.SUITE_DIR / "fixtures" / "http" / name).read_text(encoding="utf-8"))

    def test_command_execution_is_null_or_complete_but_never_missing(self) -> None:
        body = self._body("interactions-ok.json")
        self.assertIsNone(body["cases"][0]["command_execution"])
        self.assertEqual(self._errors("interactions.schema.json", "list", body), "")
        body["cases"][0]["command_execution"] = {"executed_at": ""}
        self.assertIn("missing required 'outcome'", self._errors("interactions.schema.json", "list", body))
        del body["cases"][0]["command_execution"]
        self.assertIn("missing required 'command_execution'", self._errors("interactions.schema.json", "list", body))

    def test_detail_checks_the_fields_of_a_listed_case_too(self) -> None:
        body = self._body("interaction-resolve-ok.json")
        del body["case"]["can_decide"]
        self.assertIn("$.case: missing required 'can_decide'", self._errors("interactions.schema.json", "envelope", body))

    def test_task_in_a_refused_review_is_checked(self) -> None:
        body = self._body("team-task-conflict-closed.json")
        del body["error"]["details"]["task"]["status"]
        self.assertIn("missing required 'status'", self._errors("tasks.schema.json", "team-task-conflict", body))


class OpenApiTests(unittest.TestCase):
    """The published document is private, so these tests use a small one with the same keywords."""

    DOC = {
        "openapi": "3.1.0",
        "info": {"version": "2026-12-16"},
        "servers": [{"url": "/api"}],
        "paths": {
            "/items/{itemId}": {"get": {"responses": {
                "200": {"content": {"application/json": {"schema": {"$ref": "#/components/schemas/Item"}}}},
                "404": {"$ref": "#/components/responses/NotFound"}}}},
            "/stream": {"post": {
                "requestBody": {"content": {"application/json": {"schema": {"$ref": "#/components/schemas/Ask"}}}},
                "responses": {"200": {"content": {"text/event-stream": {"schema": {"type": "string"}}}}}}},
        },
        "components": {"responses": {
            "NotFound": {"content": {"application/json": {"schema": {"$ref": "#/components/schemas/Failure"}}}},
        }, "schemas": {
            "Ask": {"type": "object"},
            "Failure": {"type": "object"},
            "Item": {"type": "object", "required": ["id", "note"], "properties": {
                "id": {"type": "string", "format": "uuid"},
                "note": {"anyOf": [{"type": "string"}, {"type": "null"}]},
                "tags": {"type": "array", "maxItems": 1}}},
            "Frame": {"oneOf": [{"$ref": "#/components/schemas/Done"}], "discriminator": {"propertyName": "event"}},
            "Done": {"type": "object", "properties": {"event": {"const": "a.done"}, "data": {"type": "object"}}},
        }},
    }
    ITEM = {"id": "00000000-0000-4000-8000-000000000001", "note": None}

    def _check(self, entry: dict, body: str, doc: dict | None = None, pin: str | None = None) -> list[str]:
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp)
        raw = json.dumps(doc or self.DOC).encode()
        (tmp / "openapi.json").write_bytes(raw)
        source = {"name": "dewee-client-relay-v1", "contract_version": "2026-12-16",
                  "schema_digest": pin or "sha256:" + hashlib.sha256(raw).hexdigest()}
        (tmp / "manifest.json").write_text(json.dumps({"sources": [source]}), encoding="utf-8")
        (tmp / entry["file"]).write_text(body, encoding="utf-8")
        (tmp / "index.json").write_text(json.dumps({"fixtures": [entry]}), encoding="utf-8")
        return vc.check_openapi(tmp / "openapi.json", tmp, tmp / "manifest.json")[0]

    def _item(self, **changes: object) -> dict:
        return {"file": "item.json", "route": "GET /api/items/{id}", "component": "Item", "expect": "accept", **changes}

    def test_matching_fixture_passes(self) -> None:
        self.assertEqual(self._check(self._item(), json.dumps(self.ITEM)), [])

    def test_published_keywords_are_enforced(self) -> None:
        for change, needle in (({"id": "x"}, "is not a uuid"), ({"note": 1}, "anyOf"), ({"tags": [1, 2]}, "more than 1")):
            with self.subTest(change=change):
                problems = self._check(self._item(), json.dumps({**self.ITEM, **change}))
                self.assertIn(needle, " ".join(problems))

    def test_unlabelled_client_rule_fails(self) -> None:
        entry = self._item(expect="reject", expect_error="$")
        self.assertIn("label the entry", " ".join(self._check(entry, json.dumps(self.ITEM))))
        self.assertEqual(self._check({**entry, "published": "accept", "divergence": "r"}, json.dumps(self.ITEM)), [])

    def test_other_revision_is_refused(self) -> None:
        problems = self._check(self._item(), json.dumps(self.ITEM), pin="sha256:" + "0" * 64)
        self.assertIn("pins", " ".join(problems))

    def test_unknown_route_component_and_keyword_fail(self) -> None:
        body = json.dumps(self.ITEM)
        self.assertIn("not published", " ".join(self._check(self._item(route="GET /api/gone"), body)))
        self.assertIn("no OpenAPI component", " ".join(self._check(self._item(component="Gone"), body)))
        self.assertIn("names no OpenAPI", " ".join(self._check(self._item(component=None), body)))
        doc = json.loads(json.dumps(self.DOC))
        doc["components"]["schemas"]["Item"]["not"] = {}
        self.assertIn("unsupported keyword(s) ['not']", " ".join(self._check(self._item(), body, doc)))

    def test_component_must_belong_to_the_route_and_status(self) -> None:
        for route, component, ok in (
            ("GET /api/items/{id} (HTTP 404)", "Failure", True),
            ("any relay route (HTTP 429)", "Failure", True),
            ("POST /api/stream", "Ask", True),
            ("GET /api/items/{id}", "Failure", False),
            ("GET /api/items/{id} (HTTP 404)", "Item", False),
            ("GET /api/items/{id} (HTTP 409)", "Failure", False),
            ("POST /api/stream", "Item", False),
            ("any relay route", "Item", False),
        ):
            with self.subTest(route=route, component=component):
                problems = " ".join(self._check(self._item(route=route, component=component), json.dumps(self.ITEM)))
                self.assertEqual("does not publish" not in problems and "not a shared" not in problems, ok, problems)

    def test_stream_frames_are_checked_one_by_one(self) -> None:
        entry = {"file": "s.sse", "route": "POST /api/stream", "component": "Frame", "expect": "accept"}
        self.assertEqual(self._check(entry, "event: b.new\ndata: x\n\nevent: a.done\ndata: {}\n\n"), [])
        self.assertNotEqual(self._check(entry, "event: a.done\ndata: 1\n\n"), [])


class VectorTests(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.suite = Path(tmp.name)
        (self.suite / "vectors").mkdir()
        self.file = self.suite / "vectors" / "v.json"
        self.file.write_text('[{"schema": "A", "valid": true, "body": {}}]', encoding="utf-8")
        self.entry = {"file": "vectors/v.json", "upstream_sha256": hashlib.sha256(self.file.read_bytes()).hexdigest()}

    def test_pinned_mirror_passes(self) -> None:
        self.assertEqual(vc.vector_problems(self.suite, {"vectors": [self.entry]}), [])

    def test_edited_or_unlisted_mirror_fails(self) -> None:
        self.assertIn("not listed", " ".join(vc.vector_problems(self.suite, {})))
        self.file.write_text("[]", encoding="utf-8")
        problems = " ".join(vc.vector_problems(self.suite, {"vectors": [self.entry]}))
        self.assertIn("differs from the pinned", problems)
        self.assertIn("not a list", problems)


if __name__ == "__main__":
    unittest.main()
