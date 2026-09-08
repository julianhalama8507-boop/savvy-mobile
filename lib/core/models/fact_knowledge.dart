/// SPEC-022A.3 — the shared Mobile representation of the backend's
/// `X_known: bool | null` epistemic-truth wire contract (see
/// `savvy/domain/inventory/models.py` on the backend for the full
/// rationale: a value and knowledge about that value are separate facts).
///
/// Three states, never collapsed into each other:
///  * [known]   — the value is explicitly confirmed factual.
///  * [unknown] — the backend explicitly knows the real value is unknown;
///    any concrete number/flag carried alongside it is a compatibility
///    placeholder only, never a fact.
///  * [legacy]  — the system cannot prove whether the stored compatibility
///    value was ever explicitly confirmed or merely inherited/defaulted
///    (a row that predates these markers). Never mass-converted to
///    [known] or [unknown] — only an explicit user confirmation of that
///    specific field may promote a [legacy] row to [known].
library;

enum FactKnowledge {
  known,
  unknown,
  legacy;

  /// Strict parse of the backend's `X_known` field: `true` -> [known],
  /// `false` -> [unknown], `null` or a missing key (both surface as Dart
  /// `null` from a JSON map lookup) -> [legacy].
  ///
  /// Any other JSON type is malformed data, not legitimate legacy state —
  /// this fails closed (throws) rather than silently treating it as
  /// [legacy], so a backend contract break is caught immediately instead
  /// of quietly corrupting truth semantics on the client.
  static FactKnowledge fromApi(dynamic value) {
    if (value == null) return FactKnowledge.legacy;
    if (value is bool) return value ? FactKnowledge.known : FactKnowledge.unknown;
    throw FormatException(
      'FactKnowledge.fromApi: expected a bool or null, got '
      '${value.runtimeType} ($value).',
    );
  }

  bool get isConfirmed => this == FactKnowledge.known;
}
