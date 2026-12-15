"""Unit tests for validate_conformance (stdlib unittest; run with `python3 -m unittest discover`)."""
from __future__ import annotations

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
        "contract_version": "2026-12-15",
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
        target = suite / "fixtures" / "http" / "capabilities-reject-unknown-state.json"
        target.write_text(json.dumps({"contract_version": "2026-12-03", "features": {"chat": {"state": "on"}}}), encoding="utf-8")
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


if __name__ == "__main__":
    unittest.main()
