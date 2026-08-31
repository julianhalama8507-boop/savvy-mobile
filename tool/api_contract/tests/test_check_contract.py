"""Unit tests for tool/api_contract/check_contract.py.

Pure stdlib `unittest` — no pytest/Flutter test runner dependency, matching
the "small and dependency-light" tooling requirement. Run with:

    python -m unittest discover -s tool/api_contract/tests -v

Fixtures here are small, synthetic OpenAPI/manifest fragments — never the
real 264KB backend document — so each test isolates exactly one
compatibility rule or scanner behavior.
"""
from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from check_contract import (  # noqa: E402
    ScannerError,
    UnsupportedSchemaConstruct,
    check_coverage,
    check_operation,
    discover_callsites,
    normalize_template,
    resolve_schema,
)


def _openapi(paths: dict, schemas: dict | None = None) -> dict:
    return {"paths": paths, "components": {"schemas": schemas or {}}}


class ResolveSchemaTests(unittest.TestCase):
    def test_plain_object(self):
        resolved = resolve_schema(
            {"type": "object", "properties": {"a": {"type": "string"}}, "required": ["a"]},
            {},
        )
        self.assertEqual(resolved.kind, "object")
        self.assertIn("a", resolved.required)
        self.assertFalse(resolved.nullable)

    def test_local_ref_resolves(self):
        components = {"Foo": {"type": "object", "properties": {}, "required": []}}
        resolved = resolve_schema({"$ref": "#/components/schemas/Foo"}, components)
        self.assertEqual(resolved.kind, "object")

    def test_ref_cycle_raises(self):
        components = {
            "A": {"$ref": "#/components/schemas/B"},
            "B": {"$ref": "#/components/schemas/A"},
        }
        with self.assertRaises(UnsupportedSchemaConstruct):
            resolve_schema({"$ref": "#/components/schemas/A"}, components)

    def test_pydantic_v2_optional_pattern_is_nullable(self):
        resolved = resolve_schema({"anyOf": [{"type": "string"}, {"type": "null"}]}, {})
        self.assertEqual(resolved.kind, "string")
        self.assertTrue(resolved.nullable)

    def test_non_optional_multi_variant_anyof_is_unsupported(self):
        with self.assertRaises(UnsupportedSchemaConstruct):
            resolve_schema({"anyOf": [{"type": "string"}, {"type": "integer"}]}, {})

    def test_all_of_merges_properties_and_required(self):
        components = {
            "Base": {"type": "object", "properties": {"a": {"type": "string"}}, "required": ["a"]},
        }
        resolved = resolve_schema(
            {"allOf": [{"$ref": "#/components/schemas/Base"}, {"type": "object", "properties": {"b": {"type": "integer"}}, "required": ["b"]}]},
            components,
        )
        self.assertEqual(set(resolved.properties), {"a", "b"})
        self.assertEqual(resolved.required, {"a", "b"})

    def test_unsupported_construct_fails_closed(self):
        with self.assertRaises(UnsupportedSchemaConstruct):
            resolve_schema({"not": {"type": "string"}}, {})


def _op(**overrides) -> dict:
    base = {
        "id": "test_op",
        "source_file": "lib/x.dart",
        "source_method": "doThing",
        "method": "GET",
        "path": "/things/{id}",
        "path_params": ["id"],
        "query_params": {},
        "headers": {},
        "request": None,
        "response": {"status": 200, "shape": "object", "required": {}},
    }
    base.update(overrides)
    return base


class CheckOperationPassTests(unittest.TestCase):
    def test_exact_compatible_route(self):
        openapi = _openapi({
            "/things/{id}": {"get": {
                "parameters": [{"name": "id", "in": "path", "required": True}],
                "responses": {"200": {"content": {"application/json": {"schema": {"type": "object", "properties": {}, "required": []}}}}},
            }}
        })
        self.assertEqual(check_operation(_op(), openapi), [])

    def test_backend_extra_response_field_is_safe(self):
        openapi = _openapi({
            "/things/{id}": {"get": {
                "parameters": [{"name": "id", "in": "path", "required": True}],
                "responses": {"200": {"content": {"application/json": {"schema": {
                    "type": "object",
                    "properties": {"name": {"type": "string"}, "extra_new_field": {"type": "string"}},
                    "required": ["name", "extra_new_field"],
                }}}}},
            }}
        })
        op = _op(response={"status": 200, "shape": "object", "required": {"name": {"type": "string", "nullable": False}}})
        self.assertEqual(check_operation(op, openapi), [])

    def test_backend_integer_compatible_with_number_expectation(self):
        openapi = _openapi({
            "/things/{id}": {"get": {
                "parameters": [{"name": "id", "in": "path", "required": True}],
                "responses": {"200": {"content": {"application/json": {"schema": {
                    "type": "object", "properties": {"amount": {"type": "integer"}}, "required": ["amount"],
                }}}}},
            }}
        })
        op = _op(response={"status": 200, "shape": "object", "required": {"amount": {"type": "number", "nullable": False}}})
        self.assertEqual(check_operation(op, openapi), [])

    def test_compatible_nullable_consumer_field(self):
        openapi = _openapi({
            "/things/{id}": {"get": {
                "parameters": [{"name": "id", "in": "path", "required": True}],
                "responses": {"200": {"content": {"application/json": {"schema": {
                    "type": "object",
                    "properties": {"note": {"anyOf": [{"type": "string"}, {"type": "null"}]}},
                    "required": ["note"],
                }}}}},
            }}
        })
        op = _op(response={"status": 200, "shape": "object", "required": {"note": {"type": "string", "nullable": True}}})
        self.assertEqual(check_operation(op, openapi), [])

    def test_conditional_optional_request_field_is_safe(self):
        openapi = _openapi({
            "/things": {"post": {
                "requestBody": {"content": {"application/json": {"schema": {
                    "type": "object",
                    "properties": {"name": {"type": "string"}, "category": {"type": "string"}},
                    "required": ["name"],
                    "additionalProperties": False,
                }}}},
                "responses": {"201": {"content": {"application/json": {"schema": {"type": "object", "properties": {}, "required": []}}}}},
            }}
        })
        op = _op(
            method="POST", path="/things", path_params=[],
            request={"always_sent": {"name": {"type": "string", "nullable": False}}, "conditionally_sent": {"category": {"type": "string", "nullable": False}}},
            response={"status": 201, "shape": "object", "required": {}},
        )
        self.assertEqual(check_operation(op, openapi), [])


class CheckOperationFailTests(unittest.TestCase):
    def test_route_missing(self):
        openapi = _openapi({})
        mismatches = check_operation(_op(), openapi)
        self.assertTrue(any(m.category == "route_missing" for m in mismatches))

    def test_method_mismatch(self):
        openapi = _openapi({"/things/{id}": {"post": {"responses": {"200": {}}}}})
        mismatches = check_operation(_op(), openapi)
        self.assertTrue(any(m.category == "method_missing" for m in mismatches))

    def test_backend_newly_required_request_field_mobile_may_omit(self):
        openapi = _openapi({
            "/things": {"post": {
                "requestBody": {"content": {"application/json": {"schema": {
                    "type": "object",
                    "properties": {"name": {"type": "string"}, "category": {"type": "string"}},
                    "required": ["name", "category"],
                }}}},
                "responses": {"201": {"content": {"application/json": {"schema": {"type": "object", "properties": {}, "required": []}}}}},
            }}
        })
        op = _op(
            method="POST", path="/things", path_params=[],
            request={"always_sent": {"name": {"type": "string", "nullable": False}}, "conditionally_sent": {"category": {"type": "string", "nullable": False}}},
            response={"status": 201, "shape": "object", "required": {}},
        )
        mismatches = check_operation(op, openapi)
        self.assertTrue(any(m.category == "backend_requires_request_field_mobile_may_omit" for m in mismatches))

    def test_request_field_type_mismatch(self):
        openapi = _openapi({
            "/things": {"post": {
                "requestBody": {"content": {"application/json": {"schema": {
                    "type": "object", "properties": {"amount": {"type": "string"}}, "required": ["amount"],
                }}}},
                "responses": {"201": {"content": {"application/json": {"schema": {"type": "object", "properties": {}, "required": []}}}}},
            }}
        })
        op = _op(
            method="POST", path="/things", path_params=[],
            request={"always_sent": {"amount": {"type": "number", "nullable": False}}, "conditionally_sent": {}},
            response={"status": 201, "shape": "object", "required": {}},
        )
        mismatches = check_operation(op, openapi)
        self.assertTrue(any(m.category == "request_type_mismatch" for m in mismatches))

    def test_response_required_field_missing(self):
        openapi = _openapi({
            "/things/{id}": {"get": {
                "parameters": [{"name": "id", "in": "path", "required": True}],
                "responses": {"200": {"content": {"application/json": {"schema": {"type": "object", "properties": {}, "required": []}}}}},
            }}
        })
        op = _op(response={"status": 200, "shape": "object", "required": {"name": {"type": "string", "nullable": False}}})
        mismatches = check_operation(op, openapi)
        self.assertTrue(any(m.category == "response_field_missing" for m in mismatches))

    def test_backend_response_becomes_nullable_while_mobile_is_strict(self):
        openapi = _openapi({
            "/things/{id}": {"get": {
                "parameters": [{"name": "id", "in": "path", "required": True}],
                "responses": {"200": {"content": {"application/json": {"schema": {
                    "type": "object",
                    "properties": {"name": {"anyOf": [{"type": "string"}, {"type": "null"}]}},
                    "required": ["name"],
                }}}}},
            }}
        })
        op = _op(response={"status": 200, "shape": "object", "required": {"name": {"type": "string", "nullable": False}}})
        mismatches = check_operation(op, openapi)
        self.assertTrue(any(m.category == "response_nullability_mismatch" for m in mismatches))

    def test_list_object_mismatch(self):
        openapi = _openapi({
            "/things/{id}": {"get": {
                "parameters": [{"name": "id", "in": "path", "required": True}],
                "responses": {"200": {"content": {"application/json": {"schema": {"type": "object", "properties": {}, "required": []}}}}},
            }}
        })
        op = _op(response={"status": 200, "shape": "list", "required": {}})
        mismatches = check_operation(op, openapi)
        self.assertTrue(any(m.category == "response_shape_mismatch" for m in mismatches))

    def test_enum_incompatibility(self):
        openapi = _openapi({
            "/things/{id}": {"get": {
                "parameters": [{"name": "id", "in": "path", "required": True}],
                "responses": {"200": {"content": {"application/json": {"schema": {
                    "type": "object",
                    "properties": {"status": {"type": "string", "enum": ["active", "archived"]}},
                    "required": ["status"],
                }}}}},
            }}
        })
        op = _op(response={"status": 200, "shape": "object", "required": {"status": {"type": "string", "nullable": False, "enum": ["active"]}}})
        mismatches = check_operation(op, openapi)
        self.assertTrue(any(m.category == "enum_incompatible" for m in mismatches))

    def test_unsupported_active_schema_construct_fails_closed(self):
        openapi = _openapi({
            "/things/{id}": {"get": {
                "parameters": [{"name": "id", "in": "path", "required": True}],
                "responses": {"200": {"content": {"application/json": {"schema": {"not": {"type": "string"}}}}}},
            }}
        })
        mismatches = check_operation(_op(), openapi)
        self.assertTrue(any(m.category == "unsupported_construct" for m in mismatches))

    def test_mobile_sends_field_backend_forbids(self):
        openapi = _openapi({
            "/things": {"post": {
                "requestBody": {"content": {"application/json": {"schema": {
                    "type": "object", "properties": {"name": {"type": "string"}}, "required": ["name"],
                    "additionalProperties": False,
                }}}},
                "responses": {"201": {"content": {"application/json": {"schema": {"type": "object", "properties": {}, "required": []}}}}},
            }}
        })
        op = _op(
            method="POST", path="/things", path_params=[],
            request={"always_sent": {"name": {"type": "string", "nullable": False}, "unexpected_field": {"type": "string", "nullable": False}}, "conditionally_sent": {}},
            response={"status": 201, "shape": "object", "required": {}},
        )
        mismatches = check_operation(op, openapi)
        self.assertTrue(any(m.category == "mobile_sends_forbidden_field" for m in mismatches))


class HeaderValidationTests(unittest.TestCase):
    """P1-D Final Correction: endpoint-specific headers (e.g.
    ``Idempotency-Key``) declared in the manifest's ``headers`` map must be
    validated against the backend OpenAPI operation's own ``in: "header"``
    parameters — not merely documented. Generic auth infrastructure
    (``Authorization``) is classified out of this check, but that exclusion
    must never suppress validation of a genuinely endpoint-specific header
    on the same operation."""

    def _openapi_with_header(self, header_param: dict | None) -> dict:
        params = [{"name": "id", "in": "path", "required": True}]
        if header_param is not None:
            params.append(header_param)
        return _openapi({
            "/things/{id}": {"get": {
                "parameters": params,
                "responses": {"200": {"content": {"application/json": {"schema": {"type": "object", "properties": {}, "required": []}}}}},
            }}
        })

    # --- PASS -------------------------------------------------------------
    #
    # Directional request compatibility: Mobile's possible header values
    # must be a SUBSET of what the backend accepts — presence (omitted vs.
    # sent) and value-nullability (sent-but-null vs. always-a-real-value)
    # are two independent axes, never conflated. A Mobile header that is
    # "conditional, non-null" can genuinely only ever be (a) absent or
    # (b) a real string — it can never arrive as an explicit null, so it
    # is compatible with a backend that accepts optional+nullable OR
    # optional+non-null.

    def test_conditional_non_null_mobile_header_against_backend_optional_nullable_is_compatible(self):
        # Mobile: conditional, string, non-null. Backend: optional, string|null.
        openapi = self._openapi_with_header(
            {"name": "Idempotency-Key", "in": "header", "required": False, "schema": {"anyOf": [{"type": "string"}, {"type": "null"}]}}
        )
        op = _op(headers={"Idempotency-Key": {"presence": "conditional", "type": "string", "nullable": False}})
        self.assertEqual(check_operation(op, openapi), [])

    def test_conditional_non_null_mobile_header_against_backend_optional_non_null_is_compatible(self):
        # Mobile: conditional, string, non-null. Backend: optional, string (never null).
        openapi = self._openapi_with_header(
            {"name": "Idempotency-Key", "in": "header", "required": False, "schema": {"type": "string"}}
        )
        op = _op(headers={"Idempotency-Key": {"presence": "conditional", "type": "string", "nullable": False}})
        self.assertEqual(check_operation(op, openapi), [])

    def test_header_name_comparison_is_case_insensitive(self):
        openapi = self._openapi_with_header(
            {"name": "idempotency-key", "in": "header", "required": False, "schema": {"type": "string"}}
        )
        op = _op(headers={"Idempotency-Key": {"presence": "conditional", "type": "string"}})
        self.assertEqual(check_operation(op, openapi), [])

    def test_compatible_string_header_schema(self):
        openapi = self._openapi_with_header(
            {"name": "X-Trace-Id", "in": "header", "required": True, "schema": {"type": "string"}}
        )
        op = _op(headers={"X-Trace-Id": {"presence": "always", "type": "string"}})
        self.assertEqual(check_operation(op, openapi), [])

    # --- FAIL ---------------------------------------------------------------

    def test_manifest_header_missing_from_backend_operation_fails(self):
        openapi = self._openapi_with_header(None)
        op = _op(headers={"Idempotency-Key": {"presence": "conditional", "type": "string"}})
        mismatches = check_operation(op, openapi)
        self.assertTrue(any(m.category == "header_missing_on_backend" for m in mismatches))

    def test_backend_renamed_header_fails(self):
        openapi = self._openapi_with_header(
            {"name": "Idempotency-Token", "in": "header", "required": False, "schema": {"type": "string"}}
        )
        op = _op(headers={"Idempotency-Key": {"presence": "conditional", "type": "string"}})
        mismatches = check_operation(op, openapi)
        self.assertTrue(any(m.category == "header_missing_on_backend" for m in mismatches))

    def test_backend_makes_header_required_while_mobile_sends_conditionally_fails(self):
        openapi = self._openapi_with_header(
            {"name": "Idempotency-Key", "in": "header", "required": True, "schema": {"type": "string"}}
        )
        op = _op(headers={"Idempotency-Key": {"presence": "conditional", "type": "string"}})
        mismatches = check_operation(op, openapi)
        self.assertTrue(any(m.category == "backend_requires_header_mobile_may_omit" for m in mismatches))

    def test_incompatible_header_type_fails(self):
        openapi = self._openapi_with_header(
            {"name": "Idempotency-Key", "in": "header", "required": False, "schema": {"type": "integer"}}
        )
        op = _op(headers={"Idempotency-Key": {"presence": "conditional", "type": "string"}})
        mismatches = check_operation(op, openapi)
        self.assertTrue(any(m.category == "header_type_mismatch" for m in mismatches))

    def test_mobile_explicit_nullable_header_against_backend_non_null_fails(self):
        # Mobile claims it may send an explicit null for this header (a
        # DIFFERENT claim than "may be omitted"), but the backend schema is
        # a plain non-null string — the diagnostic must say "send null",
        # never the presence-vs-nullability-conflating "omit/null".
        openapi = self._openapi_with_header(
            {"name": "Idempotency-Key", "in": "header", "required": False, "schema": {"type": "string"}}
        )
        op = _op(headers={"Idempotency-Key": {"presence": "conditional", "type": "string", "nullable": True}})
        mismatches = check_operation(op, openapi)
        self.assertTrue(any(m.category == "header_nullability_mismatch" for m in mismatches))
        detail = next(m.detail for m in mismatches if m.category == "header_nullability_mismatch")
        self.assertIn("send an explicit null", detail)
        self.assertNotIn("omit/null", detail)

    def test_unsupported_header_schema_construct_fails_closed(self):
        openapi = self._openapi_with_header(
            {"name": "Idempotency-Key", "in": "header", "required": False, "schema": {"not": {"type": "string"}}}
        )
        op = _op(headers={"Idempotency-Key": {"presence": "conditional", "type": "string"}})
        mismatches = check_operation(op, openapi)
        self.assertTrue(any(m.category == "unsupported_construct" for m in mismatches))

    # --- generic-auth exclusion must not suppress other header validation --

    def test_generic_authorization_exclusion_does_not_suppress_other_header_validation(self):
        openapi = self._openapi_with_header(None)
        op = _op(headers={
            "Authorization": {"presence": "always", "type": "string"},
            "Idempotency-Key": {"presence": "conditional", "type": "string"},
        })
        mismatches = check_operation(op, openapi)
        self.assertFalse(any("Authorization" in m.detail for m in mismatches))
        self.assertTrue(any(
            m.category == "header_missing_on_backend" and "Idempotency-Key" in m.detail
            for m in mismatches
        ))


class CallsiteCoverageTests(unittest.TestCase):
    def _manifest(self, active=None, inactive=None):
        return {"active_operations": active or [], "inactive_callsite_allowlist": inactive or []}

    def test_exact_inactive_allowlist_entry_is_accepted(self):
        manifest = self._manifest(
            inactive=[{"source_file": "lib/x.dart", "method": "chat", "http_method": "POST", "path": "/ai/{workspace_id}/chat"}]
        )
        callsites = [type("C", (), {"source_file": "lib/x.dart", "source_method": "chat", "http_method": "POST", "normalized_path": "/ai/{}/chat"})()]
        problems = check_coverage(callsites, manifest)
        self.assertEqual(problems, [])

    def test_discovered_call_absent_from_manifest_fails(self):
        manifest = self._manifest()
        callsites = [type("C", (), {"source_file": "lib/x.dart", "source_method": "newCall", "http_method": "GET", "normalized_path": "/new/{}"})()]
        problems = check_coverage(callsites, manifest)
        self.assertTrue(any("UNREGISTERED CALLSITE" in p for p in problems))

    def test_unmatched_dead_allowlist_entry_fails(self):
        manifest = self._manifest(
            inactive=[{"source_file": "lib/x.dart", "method": "chat", "http_method": "POST", "path": "/ai/{workspace_id}/chat"}]
        )
        problems = check_coverage([], manifest)
        self.assertTrue(any("STALE MANIFEST ENTRY (inactive)" in p for p in problems))

    def test_allowlist_matching_is_exact_never_glob(self):
        # An allowlist entry for one exact route must NOT silently cover a
        # different, unrelated route — proving there is no glob/prefix
        # matching hiding in check_coverage.
        manifest = self._manifest(
            inactive=[{"source_file": "lib/x.dart", "method": "chat", "http_method": "POST", "path": "/ai/{workspace_id}/chat"}]
        )
        callsites = [type("C", (), {"source_file": "lib/x.dart", "source_method": "chat", "http_method": "POST", "normalized_path": "/ai/{}/chat/extra-segment"})()]
        problems = check_coverage(callsites, manifest)
        self.assertTrue(any("UNREGISTERED CALLSITE" in p for p in problems))
        self.assertTrue(any("STALE MANIFEST ENTRY (inactive)" in p for p in problems))


class NormalizeTemplateTests(unittest.TestCase):
    def test_collapses_named_params_to_a_blind_marker(self):
        self.assertEqual(normalize_template("/inventory/{workspace_id}/{item_id}"), "/inventory/{}/{}")

    def test_static_path_is_unchanged(self):
        self.assertEqual(normalize_template("/household/invitations/preview"), "/household/invitations/preview")


class DiscoverCallsitesTests(unittest.TestCase):
    def _write(self, tmp: Path, relative: str, content: str) -> None:
        path = tmp / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def test_direct_literal_call_is_discovered(self):
        with tempfile.TemporaryDirectory() as tmp_str:
            tmp = Path(tmp_str)
            self._write(tmp, "lib/features/x/data/x_repository.dart", """
class XRepository {
  Future<Map<String, dynamic>> fetchThing(String workspaceId) async {
    final json = await _client.getObject('/things/$workspaceId');
    return json;
  }
}
""")
            callsites = discover_callsites(tmp / "lib")
            self.assertEqual(len(callsites), 1)
            self.assertEqual(callsites[0].http_method, "GET")
            self.assertEqual(callsites[0].normalized_path, "/things/{}")
            self.assertEqual(callsites[0].source_method, "fetchThing")

    def test_switch_expression_fan_out_produces_multiple_callsites(self):
        with tempfile.TemporaryDirectory() as tmp_str:
            tmp = Path(tmp_str)
            self._write(tmp, "lib/features/x/data/x_repository.dart", """
class XRepository {
  Future<Map<String, dynamic>> getDetail(String ws, String provider, String id) async {
    final path = switch (provider) {
      'bls' => '/products/$ws/foods/bls/$id',
      'usda' => '/products/$ws/foods/usda/$id',
      _ => throw ArgumentError('bad provider'),
    };
    final json = await _client.getObject(path);
    return json;
  }
}
""")
            callsites = discover_callsites(tmp / "lib")
            paths = {c.normalized_path for c in callsites}
            self.assertEqual(paths, {"/products/{}/foods/bls/{}", "/products/{}/foods/usda/{}"})

    def test_direct_dio_usage_outside_api_client_fails_closed(self):
        with tempfile.TemporaryDirectory() as tmp_str:
            tmp = Path(tmp_str)
            self._write(tmp, "lib/features/x/data/x_repository.dart", """
class XRepository {
  Future<void> doThing() async {
    final dio = Dio();
    await dio.get('/things');
  }
}
""")
            with self.assertRaises(ScannerError):
                discover_callsites(tmp / "lib")

    def test_unparseable_call_expression_fails_closed(self):
        with tempfile.TemporaryDirectory() as tmp_str:
            tmp = Path(tmp_str)
            self._write(tmp, "lib/features/x/data/x_repository.dart", """
class XRepository {
  Future<void> doThing(String computedPath) async {
    await _client.getObject(computedPath);
  }
}
""")
            with self.assertRaises(ScannerError):
                discover_callsites(tmp / "lib")


if __name__ == "__main__":
    unittest.main()
