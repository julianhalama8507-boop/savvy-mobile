"""Cross-repository Backend <-> Mobile API contract compatibility checker.

Compares:
  MOBILE CONSUMER EXPECTATIONS  (tool/api_contract/mobile_api_contract.json —
    "what the current Flutter client actually depends on", built by manual
    audit of lib/**)
against:
  CURRENT BACKEND OPENAPI  (a JSON document produced by the backend's own
    ``tools/export_openapi.py`` — "what the server actually contractually
    guarantees today")

Two independent gates run here:

1. **Callsite coverage** — a deterministic scanner over ``lib/**`` proves
   every actual production HTTP callsite is either registered in the
   manifest's ``active_operations`` or explicitly, exactly accounted for in
   ``inactive_callsite_allowlist``. A new callsite nobody registered fails
   the gate (UNKNOWN > FALSE PASS) rather than passing silently.

2. **Compatibility** — every ``active_operations`` entry is checked against
   the current OpenAPI document's routes, parameters, request body, response
   schemas, AND endpoint-specific headers (e.g. ``Idempotency-Key``) declared
   in the manifest's ``headers`` map. A Backend ADDITION (an extra response
   field Mobile doesn't read, a newly-optional request field or header) is
   safe and never fails. A Backend REMOVAL or narrowing that an ACTIVE Mobile
   expectation depends on fails the gate. Generic auth infrastructure (the
   ``Authorization`` bearer attached centrally per-call) is documented
   per-operation under ``auth_override`` instead of ``headers`` — the current
   backend represents it via an OpenAPI security scheme, not an ``in: header``
   parameter, so it is intentionally out of scope for per-header validation;
   this does not weaken validation of any other, genuinely endpoint-specific
   header on the same operation.

Usage (Windows PowerShell, from the Mobile repo root)::

    python tool\\api_contract\\check_contract.py --openapi ..\\savvy-backend\\openapi\\savvy.openapi.json

No absolute machine path is hard-coded anywhere in this file — both the
OpenAPI path and the manifest/lib paths are CLI arguments (with repo-relative
defaults for local convenience only).
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

_TOOL_DIR = Path(__file__).resolve().parent
_MOBILE_ROOT = _TOOL_DIR.parent.parent


# ---------------------------------------------------------------------------
# OpenAPI schema resolution
# ---------------------------------------------------------------------------


class UnsupportedSchemaConstruct(Exception):
    """An OpenAPI/JSON-Schema construct this resolver does not (yet) handle.

    Raised — never silently swallowed — whenever an ACTIVE Mobile contract
    touches a schema shape outside what current Savvy actually uses
    (local $ref, allOf-merge, the Pydantic v2 Optional anyOf-null pattern,
    plain object/array/primitive/enum). Per UNKNOWN > FALSE PASS, the
    caller must turn this into a checker FAILURE, never a pass.
    """


@dataclass
class ResolvedSchema:
    kind: str  # "object" | "array" | "string" | "number" | "integer" | "boolean"
    nullable: bool = False
    properties: dict = field(default_factory=dict)
    required: frozenset = field(default_factory=frozenset)
    items: dict | None = None
    enum: list | None = None
    additional_properties: object = None


def _resolve_ref(ref: str, components: dict) -> dict:
    if not ref.startswith("#/components/schemas/"):
        raise UnsupportedSchemaConstruct(f"unsupported $ref target: {ref!r}")
    name = ref.split("/")[-1]
    if name not in components:
        raise UnsupportedSchemaConstruct(f"$ref to an unknown schema: {ref!r}")
    return components[name]


def resolve_schema(
    schema: dict, components: dict, _seen: frozenset = frozenset()
) -> ResolvedSchema:
    """Normalizes one OpenAPI/JSON-Schema fragment sufficiently for the
    constructs CURRENT Savvy schemas actually use: local ``$ref`` (cycle-safe),
    ``allOf`` merge, the Pydantic v2 ``anyOf: [T, null]`` optional pattern,
    plain object/array/string/number/integer/boolean, and ``enum``.

    Anything else raises :class:`UnsupportedSchemaConstruct` rather than
    guessing — an unsupported construct on an ACTIVE contract must fail the
    gate, not pass silently.
    """
    if not isinstance(schema, dict):
        raise UnsupportedSchemaConstruct(f"expected an object schema fragment, got {type(schema)}")

    if "$ref" in schema:
        ref = schema["$ref"]
        if ref in _seen:
            raise UnsupportedSchemaConstruct(f"cyclic $ref detected: {ref!r}")
        return resolve_schema(_resolve_ref(ref, components), components, _seen | {ref})

    if "allOf" in schema:
        merged_props: dict = {}
        merged_required: set = set()
        for sub in schema["allOf"]:
            resolved = resolve_schema(sub, components, _seen)
            merged_props.update(resolved.properties)
            merged_required |= set(resolved.required)
        return ResolvedSchema(kind="object", properties=merged_props, required=frozenset(merged_required))

    if "anyOf" in schema or "oneOf" in schema:
        variants = schema.get("anyOf") or schema.get("oneOf")
        nullable = False
        non_null_variants = []
        for variant in variants:
            if isinstance(variant, dict) and variant.get("type") == "null":
                nullable = True
            else:
                non_null_variants.append(variant)
        if len(non_null_variants) != 1:
            raise UnsupportedSchemaConstruct(
                f"anyOf/oneOf with {len(non_null_variants)} non-null variants — only "
                "the Pydantic v2 Optional[T] pattern (exactly one real type plus null) "
                "is supported"
            )
        resolved = resolve_schema(non_null_variants[0], components, _seen)
        resolved.nullable = resolved.nullable or nullable
        return resolved

    raw_type = schema.get("type")
    nullable = False
    if isinstance(raw_type, list):
        non_null_types = [t for t in raw_type if t != "null"]
        nullable = "null" in raw_type
        if len(non_null_types) != 1:
            raise UnsupportedSchemaConstruct(f"unsupported multi-type schema: {raw_type!r}")
        raw_type = non_null_types[0]

    if raw_type == "object" or ("properties" in schema and raw_type is None):
        return ResolvedSchema(
            kind="object",
            nullable=nullable,
            properties=schema.get("properties", {}),
            required=frozenset(schema.get("required", [])),
            additional_properties=schema.get("additionalProperties"),
        )
    if raw_type == "array":
        return ResolvedSchema(kind="array", nullable=nullable, items=schema.get("items"))
    if raw_type in ("string", "integer", "number", "boolean"):
        return ResolvedSchema(kind=raw_type, nullable=nullable, enum=schema.get("enum"))

    raise UnsupportedSchemaConstruct(f"unsupported schema construct: {schema!r}")


def _types_compatible(mobile_type: str | None, backend_kind: str) -> bool:
    """OpenAPI integer is compatible with a Mobile expectation of "number"
    (Dart's `(x as num).toDouble()` pattern verified during the manifest
    audit — see dart_parser_truth). No other coercion is assumed."""
    if mobile_type is None:
        return True
    if mobile_type == backend_kind:
        return True
    if mobile_type == "number" and backend_kind in ("number", "integer"):
        return True
    return False


# Generic auth infrastructure (the bearer token ``ApiClient`` attaches to
# nearly every call, occasionally overridden explicitly during session
# bootstrap) is documented per-operation under the manifest's
# ``auth_override`` key, not ``headers`` — see the module docstring. This set
# exists purely as a defense-in-depth classification, in case a header entry
# named this way ever ends up under ``headers`` by mistake: it is skipped
# for per-header OpenAPI validation (the backend represents auth via an
# OpenAPI security scheme, not an ``in: header`` parameter), but skipping it
# must never suppress validation of any OTHER header on the same operation —
# each header in the map is checked independently.
_GENERIC_AUTH_HEADERS = {"authorization"}


def _check_headers(op: dict, operation: dict, components: dict) -> list["Mismatch"]:
    """Validates every ENDPOINT-SPECIFIC header the manifest says Mobile
    sends (``op["headers"]``) against the backend OpenAPI operation's own
    ``in: "header"`` parameters. Header names are compared case-insensitively.
    An unknown, renamed, removed, or incompatible header FAILS CLOSED — it is
    never silently accepted just because header validation is new."""
    op_id = op["id"]
    mismatches: list[Mismatch] = []

    backend_header_params = {
        p["name"].lower(): p
        for p in operation.get("parameters", [])
        if p.get("in") == "header" and "name" in p
    }

    for header_name, header_meta in op.get("headers", {}).items():
        if header_name.lower() in _GENERIC_AUTH_HEADERS:
            continue

        backend_param = backend_header_params.get(header_name.lower())
        if backend_param is None:
            mismatches.append(
                Mismatch(op_id, "header_missing_on_backend",
                          f"Mobile sends header '{header_name}', but the backend operation "
                          "documents no such header parameter (removed or renamed)")
            )
            continue

        backend_required = backend_param.get("required", False)
        presence = header_meta.get("presence", "always")
        if presence == "conditional" and backend_required:
            mismatches.append(
                Mismatch(op_id, "backend_requires_header_mobile_may_omit",
                          f"backend requires header '{header_name}', but Mobile only "
                          "conditionally sends it")
            )

        try:
            backend_schema = resolve_schema(backend_param.get("schema", {}), components)
        except UnsupportedSchemaConstruct as exc:
            mismatches.append(Mismatch(op_id, "unsupported_construct", f"header '{header_name}' schema: {exc}"))
            continue

        if not _types_compatible(header_meta.get("type"), backend_schema.kind):
            mismatches.append(
                Mismatch(op_id, "header_type_mismatch",
                          f"'{header_name}': Mobile sends {header_meta.get('type')}, "
                          f"backend expects {backend_schema.kind}")
            )
        if header_meta.get("nullable") and not backend_schema.nullable:
            mismatches.append(
                Mismatch(op_id, "header_nullability_mismatch",
                          f"Mobile may send an explicit null value for '{header_name}' "
                          "when present, but the backend schema does not represent it "
                          "as nullable")
            )
        if header_meta.get("enum") and backend_schema.enum:
            unknown = set(backend_schema.enum) - set(header_meta["enum"])
            if unknown:
                mismatches.append(
                    Mismatch(op_id, "header_enum_incompatible",
                              f"'{header_name}': backend enum may return {sorted(unknown)}, "
                              "which Mobile's parser does not handle")
                )

    return mismatches


# ---------------------------------------------------------------------------
# Compatibility checking
# ---------------------------------------------------------------------------


@dataclass
class Mismatch:
    operation_id: str
    category: str
    detail: str

    def __str__(self) -> str:  # pragma: no cover - trivial
        return f"[{self.operation_id}] {self.category}: {self.detail}"


def check_operation(op: dict, openapi: dict) -> list[Mismatch]:
    components = openapi.get("components", {}).get("schemas", {})
    op_id = op["id"]
    path = op["path"]
    method = op["method"].lower()

    path_item = openapi.get("paths", {}).get(path)
    if path_item is None:
        return [Mismatch(op_id, "route_missing", f"{op['method']} {path} does not exist in the current backend OpenAPI")]

    operation = path_item.get(method)
    if operation is None:
        return [Mismatch(op_id, "method_missing", f"{method.upper()} {path} exists, but that HTTP method is not defined")]

    mismatches: list[Mismatch] = []

    # --- path / query params -------------------------------------------------
    backend_params = {p["name"]: p for p in operation.get("parameters", []) if "name" in p}
    for name in op.get("path_params", []):
        p = backend_params.get(name)
        if p is None or p.get("in") != "path":
            mismatches.append(Mismatch(op_id, "path_param_missing", f"backend does not declare path param '{name}'"))

    mobile_query = op.get("query_params", {})
    for name, p in backend_params.items():
        if p.get("in") == "query" and p.get("required") and name not in mobile_query:
            mismatches.append(
                Mismatch(op_id, "backend_requires_query_param_mobile_omits",
                          f"backend requires query param '{name}' that Mobile never sends")
            )
    for name, meta in mobile_query.items():
        p = backend_params.get(name)
        if meta.get("required") and p is not None and not p.get("required", False):
            continue  # Mobile always sending an optional param is fine.

    # --- endpoint-specific headers ---------------------------------------------
    mismatches.extend(_check_headers(op, operation, components))

    # --- request body ----------------------------------------------------------
    request_body = operation.get("requestBody")
    mobile_request = op.get("request")
    if request_body:
        schema_fragment = request_body.get("content", {}).get("application/json", {}).get("schema")
        if schema_fragment is not None:
            try:
                resolved = resolve_schema(schema_fragment, components)
            except UnsupportedSchemaConstruct as exc:
                mismatches.append(Mismatch(op_id, "unsupported_construct", f"request schema: {exc}"))
                resolved = None

            if resolved is not None and resolved.kind == "object":
                always = (mobile_request or {}).get("always_sent", {})
                conditional = (mobile_request or {}).get("conditionally_sent", {})
                all_fields = {**always, **conditional}
                wildcard = "*" in all_fields  # PATCH-style arbitrary changes map

                if not wildcard:
                    for required_name in resolved.required:
                        if required_name not in always:
                            mismatches.append(
                                Mismatch(op_id, "backend_requires_request_field_mobile_may_omit",
                                          f"backend requires '{required_name}' in the request body; "
                                          "Mobile does not always send it")
                            )
                    if resolved.additional_properties is False:
                        for field_name in all_fields:
                            if field_name not in resolved.properties:
                                mismatches.append(
                                    Mismatch(op_id, "mobile_sends_forbidden_field",
                                              f"Mobile sends '{field_name}' but the backend schema "
                                              "forbids unknown properties")
                                )
                    for field_name, mobile_meta in all_fields.items():
                        backend_prop = resolved.properties.get(field_name)
                        if backend_prop is None:
                            continue
                        try:
                            backend_field = resolve_schema(backend_prop, components)
                        except UnsupportedSchemaConstruct as exc:
                            mismatches.append(Mismatch(op_id, "unsupported_construct", f"request field '{field_name}': {exc}"))
                            continue
                        if not _types_compatible(mobile_meta.get("type"), backend_field.kind):
                            mismatches.append(
                                Mismatch(op_id, "request_type_mismatch",
                                          f"'{field_name}': Mobile sends {mobile_meta.get('type')}, "
                                          f"backend expects {backend_field.kind}")
                            )
                        if mobile_meta.get("nullable") and not backend_field.nullable and field_name in resolved.required:
                            mismatches.append(
                                Mismatch(op_id, "request_nullability_mismatch",
                                          f"Mobile may send null for '{field_name}' but the backend forbids null")
                            )

    # --- response ----------------------------------------------------------------
    response_spec = op["response"]
    expected_status = str(response_spec["status"])
    response_def = operation.get("responses", {}).get(expected_status)
    if response_def is None:
        mismatches.append(
            Mismatch(op_id, "response_status_missing",
                      f"backend does not document {expected_status} for {method.upper()} {path}")
        )
        return mismatches

    shape = response_spec["shape"]
    if shape == "empty":
        return mismatches

    schema_fragment = response_def.get("content", {}).get("application/json", {}).get("schema")
    if schema_fragment is None:
        mismatches.append(
            Mismatch(op_id, "response_shape_mismatch",
                      f"backend documents no JSON body for {expected_status}, Mobile expects a {shape}")
        )
        return mismatches

    try:
        resolved = resolve_schema(schema_fragment, components)
    except UnsupportedSchemaConstruct as exc:
        mismatches.append(Mismatch(op_id, "unsupported_construct", f"response schema: {exc}"))
        return mismatches

    if shape == "list" and resolved.kind != "array":
        mismatches.append(Mismatch(op_id, "response_shape_mismatch", f"Mobile expects a list, backend returns {resolved.kind}"))
        return mismatches
    if shape == "object" and resolved.kind != "object":
        mismatches.append(Mismatch(op_id, "response_shape_mismatch", f"Mobile expects an object, backend returns {resolved.kind}"))
        return mismatches

    def _check_required_fields(target: ResolvedSchema, required_fields: dict, label: str) -> None:
        for field_name, meta in required_fields.items():
            backend_prop = target.properties.get(field_name)
            if backend_prop is None:
                mismatches.append(
                    Mismatch(op_id, "response_field_missing",
                              f"{label}: backend never returns '{field_name}', which Mobile requires")
                )
                continue
            try:
                backend_field = resolve_schema(backend_prop, components)
            except UnsupportedSchemaConstruct as exc:
                mismatches.append(Mismatch(op_id, "unsupported_construct", f"{label} field '{field_name}': {exc}"))
                continue
            if field_name not in target.required:
                mismatches.append(
                    Mismatch(op_id, "response_field_missing",
                              f"{label}: '{field_name}' is optional on the backend, but Mobile "
                              "requires it to always be present")
                )
            if backend_field.nullable and not meta.get("nullable", False):
                mismatches.append(
                    Mismatch(op_id, "response_nullability_mismatch",
                              f"{label}: backend may return null for '{field_name}', but Mobile "
                              "parses it as strictly non-null")
                )
            if not _types_compatible(meta.get("type"), backend_field.kind):
                mismatches.append(
                    Mismatch(op_id, "response_type_mismatch",
                              f"{label}: '{field_name}' — Mobile expects {meta.get('type')}, "
                              f"backend returns {backend_field.kind}")
                )
            if meta.get("enum") and backend_field.enum:
                unknown = set(backend_field.enum) - set(meta["enum"])
                if unknown:
                    mismatches.append(
                        Mismatch(op_id, "enum_incompatible",
                                  f"{label}: backend enum '{field_name}' may return {sorted(unknown)}, "
                                  "which Mobile's parser does not handle")
                    )

    required_fields = response_spec.get("required") or {}
    if required_fields and resolved.kind == "object":
        _check_required_fields(resolved, required_fields, "response")

    item_required = response_spec.get("item_required")
    if item_required and resolved.kind == "array" and resolved.items:
        try:
            item_resolved = resolve_schema(resolved.items, components)
        except UnsupportedSchemaConstruct as exc:
            mismatches.append(Mismatch(op_id, "unsupported_construct", f"response array item schema: {exc}"))
        else:
            if item_resolved.kind == "object":
                _check_required_fields(item_resolved, item_required["fields"], "response item")

    return mismatches


def check_manifest(manifest: dict, openapi: dict) -> list[Mismatch]:
    mismatches: list[Mismatch] = []
    for op in manifest["active_operations"]:
        mismatches.extend(check_operation(op, openapi))
    return mismatches


# ---------------------------------------------------------------------------
# Callsite scanner
# ---------------------------------------------------------------------------

_SUPPORTED_METHODS = {
    "getObject": "GET",
    "getList": "GET",
    "postObject": "POST",
    # SPEC-024: the receipt-photo upload's multipart/form-data POST — same
    # path-literal call shape as postObject, just a different ApiClient
    # method name (see api_client.dart::postMultipartFile). The request
    # body itself is out of scope for this checker's application/json-only
    # request validation (see check_operation's requestBody section, which
    # no-ops when no application/json content is documented) — only the
    # path/response are checked, exactly as for every other method here.
    "postMultipartFile": "POST",
    "patchObject": "PATCH",
    "putObject": "PUT",
    "delete": "DELETE",
}

_CALL_PATTERN = re.compile(
    # `\s*` between `_client` and the dot: the codebase sometimes wraps a
    # call as `_client\n    .postObject(...)`, splitting the receiver and
    # the method call across lines.
    r"_client\s*\.\s*(" + "|".join(re.escape(m) for m in _SUPPORTED_METHODS) + r")\s*\("
)
_ENCLOSING_METHOD_PATTERN = re.compile(
    # Greedy `.+` (not `[^>]*`) so nested generics like `Future<List<X>>`
    # resolve correctly: greedy matching backtracks from the end of the
    # line to find the LAST `>` before the method name, rather than
    # stopping at the first inner `>`.
    r"^\s*(?:Future(?:<.+>)?|void)\s+(\w+)\s*\(",
    re.MULTILINE,
)
_STRING_LITERAL_PATTERN = re.compile(r"'((?:[^'\\]|\\.)*)'|\"((?:[^\"\\]|\\.)*)\"")
_INTERPOLATION_PATTERN = re.compile(r"\$\{[^}]*\}|\$[A-Za-z_][A-Za-z0-9_]*")
_DIRECT_DIO_PATTERN = re.compile(r"\bDio\s*\(|\b_dio\.(get|post|patch|put|delete)\b")


class ScannerError(Exception):
    """A production HTTP call expression this scanner cannot confidently
    normalize. Per UNKNOWN > FALSE PASS this must fail the gate, never be
    silently skipped."""


@dataclass(frozen=True)
class Callsite:
    source_file: str
    source_method: str
    http_method: str
    normalized_path: str


def normalize_template(path: str) -> str:
    """Collapses every `{...}` path-parameter segment to a single blind
    marker so a manifest path (real backend param names) and a scanned
    path (Dart interpolation, arbitrary variable names) can be compared
    positionally without the scanner having to guess backend names."""
    return re.sub(r"\{[^}/]*\}", "{}", path)


def _dart_string_to_template(literal: str) -> str:
    return normalize_template(_INTERPOLATION_PATTERN.sub("{}", literal))


_BARE_IDENTIFIER_ARG_PATTERN = re.compile(r"^\s*(\w+)\s*[,)]")


def _local_literal_assignments(text: str, window_start: int, window_end: int, identifier: str) -> list[str]:
    """Supported pattern #2: a bare local variable assigned from one or more
    string literals before being passed to `_client.<method>(...)`. Covers
    two shapes actually used in the current codebase:

      (a) a direct assignment — `final path = '/x/$id';`
      (b) a `switch` EXPRESSION assigned to the variable, with each arm's
          VALUE (the literal after `=>`) being a real path —
          ``final path = switch (provider) {
              'bls' => '/products/$ws/foods/bls/$id',
              'usda' => '/products/$ws/foods/usda/$id',
              _ => throw ArgumentError('...'),
            };``
          Only arms whose value is a bare string literal are collected — an
          arm like the `_ => throw ArgumentError(...)` default above is not
          a literal immediately after `=>` and is correctly skipped.

    Returns every distinct literal found for `identifier` within the given
    text window (the enclosing method's body up to the call site — Dart
    requires the assignment to precede the use).
    """
    direct_pattern = re.compile(
        r"\b" + re.escape(identifier) + r"\b\s*=\s*"
        r"(?:'((?:[^'\\]|\\.)*)'|\"((?:[^\"\\]|\\.)*)\")"
    )
    literals = [
        m.group(1) if m.group(1) is not None else m.group(2)
        for m in direct_pattern.finditer(text, window_start, window_end)
    ]
    if literals:
        return literals

    switch_pattern = re.compile(r"\b" + re.escape(identifier) + r"\s*=\s*switch\s*\(")
    switch_match = switch_pattern.search(text, window_start, window_end)
    if switch_match is None:
        return []
    brace_open = text.find("{", switch_match.end(), window_end)
    if brace_open == -1:
        return []
    depth = 0
    i = brace_open
    while i < window_end:
        if text[i] == "{":
            depth += 1
        elif text[i] == "}":
            depth -= 1
            if depth == 0:
                break
        i += 1
    body = text[brace_open : i + 1]
    return [
        m.group(1) if m.group(1) is not None else m.group(2)
        for m in re.finditer(r"=>\s*(?:'((?:[^'\\]|\\.)*)'|\"((?:[^\"\\]|\\.)*)\")", body)
    ]


def discover_callsites(lib_dir: Path) -> list[Callsite]:
    callsites: list[Callsite] = []
    for dart_file in sorted(lib_dir.rglob("*.dart")):
        text = dart_file.read_text(encoding="utf-8")
        rel_path = dart_file.relative_to(lib_dir.parent).as_posix()

        if rel_path != "lib/core/network/api_client.dart":
            for dio_match in _DIRECT_DIO_PATTERN.finditer(text):
                raise ScannerError(
                    f"{rel_path}: direct Dio usage outside core/network/api_client.dart "
                    f"at offset {dio_match.start()} — this scanner only supports the "
                    "getObject/getList/postObject/patchObject/putObject/delete ApiClient "
                    "patterns; register a normalization rule before adding a direct Dio call."
                )

        method_starts = [
            (m.start(), m.group(1)) for m in _ENCLOSING_METHOD_PATTERN.finditer(text)
        ]

        def _enclosing_method(offset: int) -> tuple[int, str] | None:
            result = None
            for start, name in method_starts:
                if start <= offset:
                    result = (start, name)
                else:
                    break
            return result

        for call_match in _CALL_PATTERN.finditer(text):
            dart_method = call_match.group(1)
            http_method = _SUPPORTED_METHODS[dart_method]

            enclosing = _enclosing_method(call_match.start())
            if enclosing is None:
                raise ScannerError(
                    f"{rel_path}: could not determine the enclosing Dart method for "
                    f"a `_client.{dart_method}(` call at offset {call_match.start()} "
                    "— this scanner only supports one HTTP call per top-level "
                    "repository method, matching the current codebase convention."
                )
            enclosing_start, enclosing_name = enclosing

            window = text[call_match.end() : call_match.end() + 400]
            literal_match = _STRING_LITERAL_PATTERN.search(window)

            normalized_paths: list[str]
            if literal_match is not None:
                literal = literal_match.group(1) if literal_match.group(1) is not None else literal_match.group(2)
                normalized_paths = [_dart_string_to_template(literal)]
            else:
                # Supported pattern #2 — a bare local-variable argument
                # (e.g. `_client.getObject(path)`), resolved backward to
                # every literal assigned to it within this same method
                # (see `_local_literal_assignments`).
                arg_match = _BARE_IDENTIFIER_ARG_PATTERN.match(window)
                literals: list[str] = []
                if arg_match is not None:
                    literals = _local_literal_assignments(
                        text, enclosing_start, call_match.start(), arg_match.group(1)
                    )
                if not literals:
                    raise ScannerError(
                        f"{rel_path}: could not find a string-literal path argument "
                        f"(directly, or via a local variable assigned before the call) "
                        f"within 400 chars of a `_client.{dart_method}(` call at offset "
                        f"{call_match.start()} — cannot normalize this call site."
                    )
                normalized_paths = [_dart_string_to_template(lit) for lit in literals]

            for normalized_path in normalized_paths:
                callsites.append(Callsite(rel_path, enclosing_name, http_method, normalized_path))

    return callsites


def check_coverage(callsites: list[Callsite], manifest: dict) -> list[str]:
    problems: list[str] = []

    active_keys = {
        (op["source_file"], op["source_method"], op["method"], normalize_template(op["path"]))
        for op in manifest["active_operations"]
    }
    inactive_keys = {
        (e["source_file"], e["method"], e["http_method"], normalize_template(e["path"]))
        for e in manifest["inactive_callsite_allowlist"]
    }

    discovered_active_keys = set()
    discovered_inactive_keys = set()

    for c in callsites:
        key = (c.source_file, c.source_method, c.http_method, c.normalized_path)
        if key in active_keys:
            discovered_active_keys.add(key)
        elif key in inactive_keys:
            discovered_inactive_keys.add(key)
        else:
            problems.append(
                f"UNREGISTERED CALLSITE: {c.source_file}:{c.source_method} "
                f"({c.http_method} {c.normalized_path}) is not present in "
                "active_operations or inactive_callsite_allowlist. Register it "
                "in tool/api_contract/mobile_api_contract.json before this can pass."
            )

    for key in active_keys - discovered_active_keys:
        problems.append(
            f"STALE MANIFEST ENTRY (active): {key[0]}:{key[1]} ({key[2]} {key[3]}) is "
            "registered as active but the scanner found no matching production "
            "callsite — the manifest no longer reflects reality."
        )
    for key in inactive_keys - discovered_inactive_keys:
        problems.append(
            f"STALE MANIFEST ENTRY (inactive): {key[0]}:{key[1]} ({key[2]} {key[3]}) is "
            "allowlisted as dead but the scanner found no matching callsite at all — "
            "remove the stale allowlist entry."
        )

    return problems


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------


def load_json(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--openapi", required=True, help="Path to the backend's generated openapi/savvy.openapi.json")
    parser.add_argument(
        "--manifest",
        default=str(_TOOL_DIR / "mobile_api_contract.json"),
        help="Path to the Mobile consumer manifest (default: tool/api_contract/mobile_api_contract.json)",
    )
    parser.add_argument(
        "--lib",
        default=str(_MOBILE_ROOT / "lib"),
        help="Path to the Mobile lib/ directory to scan (default: lib/)",
    )
    args = parser.parse_args(argv)

    openapi = load_json(Path(args.openapi))
    manifest = load_json(Path(args.manifest))

    try:
        callsites = discover_callsites(Path(args.lib))
    except ScannerError as exc:
        print(f"CALLSITE SCANNER FAILED CLOSED: {exc}", file=sys.stderr)
        return 2

    coverage_problems = check_coverage(callsites, manifest)
    mismatches = check_manifest(manifest, openapi)

    if coverage_problems:
        print("=== CALLSITE COVERAGE: FAIL ===")
        for p in coverage_problems:
            print(f"  - {p}")
    else:
        print(f"=== CALLSITE COVERAGE: PASS ({len(callsites)} callsites, "
              f"{len(manifest['active_operations'])} active + "
              f"{len(manifest['inactive_callsite_allowlist'])} dead accounted for) ===")

    if mismatches:
        print("=== COMPATIBILITY: FAIL ===")
        for m in mismatches:
            print(f"  - {m}")
    else:
        print(f"=== COMPATIBILITY: PASS ({len(manifest['active_operations'])} active operations checked) ===")

    return 1 if (coverage_problems or mismatches) else 0


if __name__ == "__main__":
    raise SystemExit(main())
