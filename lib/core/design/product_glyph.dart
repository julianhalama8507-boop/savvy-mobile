/// The ONE place that decides which emoji glyph represents a product.
///
/// Resolution order (first hit wins, deterministic):
///  1. the glyph the backend stored for the canonical product, unless it is
///     the generic fallback (`📦`/`🛒`/empty) — the backend resolves this from
///     its product catalog, so it is the most canonical signal;
///  2. a common-basics keyword match on the product NAME (what the user sees
///     after confirming/correcting it — never a raw receipt label);
///  3. the leading emoji of the category ("🥛 Kühlregal"), or a category
///     keyword;
///  4. a neutral [fallback].
///
/// Screens must call [resolveProductGlyph] instead of keeping their own
/// name/category → emoji maps.
library;

const String kNeutralGlyph = '📦';

const Set<String> _genericGlyphs = {'', '📦', '🛒'};

/// Specific terms come before generic ones (`thunfisch` before `fisch`).
/// Plural/compound forms are covered by substring matching, like the
/// backend catalog's own product-key rule.
const List<(String, String)> _nameGlyphs = [
  ('thunfisch', '🐟'),
  ('joghurt', '🥣'),
  ('yoghurt', '🥣'),
  ('skyr', '🥣'),
  ('quark', '🥣'),
  ('frischkäse', '🧀'),
  ('käse', '🧀'),
  ('milch', '🥛'),
  ('hafer', '🥣'),
  ('müsli', '🥣'),
  ('butter', '🧈'),
  ('sahne', '🥛'),
  ('eier', '🥚'),
  ('ei', '🥚'),
  ('hähnchen', '🍗'),
  ('hühnchen', '🍗'),
  ('chicken', '🍗'),
  ('hack', '🥩'),
  ('fleisch', '🥩'),
  ('wurst', '🥓'),
  ('schinken', '🥓'),
  ('lachs', '🐟'),
  ('fisch', '🐟'),
  ('tofu', '🫘'),
  ('bohne', '🫘'),
  ('linse', '🫘'),
  ('kichererbse', '🫘'),
  ('banane', '🍌'),
  ('apfel', '🍎'),
  ('äpfel', '🍎'),
  ('tomate', '🍅'),
  ('kartoffel', '🥔'),
  ('zwiebel', '🧅'),
  ('knoblauch', '🧄'),
  ('karotte', '🥕'),
  ('möhre', '🥕'),
  ('gurke', '🥒'),
  ('paprika', '🫑'),
  ('salat', '🥗'),
  ('spinat', '🥬'),
  ('avocado', '🥑'),
  ('beere', '🫐'),
  ('traube', '🍇'),
  ('reis', '🍚'),
  ('nudel', '🍝'),
  ('pasta', '🍝'),
  ('spaghetti', '🍝'),
  ('brötchen', '🥐'),
  ('brot', '🍞'),
  ('toast', '🍞'),
  ('mehl', '🌾'),
  ('zucker', '🍬'),
  ('honig', '🍯'),
  ('schoko', '🍫'),
  ('kaffee', '☕'),
  ('tee', '🍵'),
  ('wasser', '💧'),
  ('saft', '🧃'),
  ('cola', '🥤'),
  ('bier', '🍺'),
  ('wein', '🍷'),
  ('olivenöl', '🫒'),
  ('rapsöl', '🫒'),
  ('sonnenblumenöl', '🫒'),
  ('öl', '🫒'),
  ('pizza', '🍕'),
  ('eiscreme', '🍦'),
  ('eis', '🍦'),
  ('mais', '🌽'),
];

/// Words where a short keyword above would match unrelated text (`ei` in
/// "Reis"/"Eis"); these are checked as whole words instead.
const Set<String> _wholeWordKeys = {'ei', 'eis', 'tee', 'öl', 'mais'};

const List<(String, String)> _categoryGlyphs = [
  ('obst', '🥦'),
  ('gemüse', '🥦'),
  ('fleisch', '🍖'),
  ('fisch', '🍖'),
  ('käse', '🧀'),
  ('milch', '🥛'),
  ('kühl', '🥛'),
  ('molker', '🧀'),
  ('back', '🥖'),
  ('brot', '🥖'),
  ('getränk', '🥤'),
  ('wasser', '🥤'),
  ('tiefkühl', '🧊'),
  ('frost', '🧊'),
  ('konserve', '🥫'),
];

final RegExp _leadingEmoji = RegExp(
  r'^\s*([\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B50}\u{2744}](?:\u{FE0F})?)',
  unicode: true,
);

bool _matches(String text, String key) {
  if (_wholeWordKeys.contains(key)) {
    return RegExp('(^|[^a-zäöüß])${RegExp.escape(key)}(\$|[^a-zäöüß])')
        .hasMatch(text);
  }
  return text.contains(key);
}

/// Returns the glyph for a product. [backendIcon] is whatever the item
/// already carries; [name] the human product name; [category] its category.
String resolveProductGlyph({
  String? name,
  String? backendIcon,
  String? category,
  String fallback = kNeutralGlyph,
}) {
  final stored = backendIcon?.trim();
  if (stored != null && !_genericGlyphs.contains(stored)) return stored;

  final lowerName = name?.toLowerCase().trim();
  if (lowerName != null && lowerName.isNotEmpty) {
    for (final (key, glyph) in _nameGlyphs) {
      if (_matches(lowerName, key)) return glyph;
    }
  }

  final rawCategory = category?.trim();
  if (rawCategory != null && rawCategory.isNotEmpty) {
    final lead = _leadingEmoji.firstMatch(rawCategory)?.group(1);
    if (lead != null && !_genericGlyphs.contains(lead)) return lead;
    final lowerCategory = rawCategory.toLowerCase();
    for (final (key, glyph) in _categoryGlyphs) {
      if (lowerCategory.contains(key)) return glyph;
    }
  }
  return fallback;
}
