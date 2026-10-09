import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/design/product_glyph.dart';

void main() {
  group('common basics resolve from the human name', () {
    const basics = {
      'Vollmilch': '🥛',
      'Vly Joghurt': '🥣',
      'Gouda Käse': '🧀',
      'Eier': '🥚',
      'Ei': '🥚',
      'Reis': '🍚',
      'Spaghetti': '🍝',
      'Vollkornbrot': '🍞',
      'Bananen': '🍌',
      'Äpfel': '🍎',
      'Tomaten': '🍅',
      'Kartoffeln': '🥔',
      'Zwiebeln': '🧅',
      'Hähnchenbrust': '🍗',
      'Hackfleisch': '🥩',
      'Lachsfilet': '🐟',
      'Tofu': '🫘',
      'Kidneybohnen': '🫘',
      'Haferflocken': '🥣',
      'Kaffee': '☕',
      'Wasser': '💧',
      'Olivenöl': '🫒',
      'Weizenmehl': '🌾',
    };
    basics.forEach((name, glyph) {
      test(name, () => expect(resolveProductGlyph(name: name), glyph));
    });
  });

  test('short keywords do not fire inside unrelated words', () {
    expect(resolveProductGlyph(name: 'Reis'), '🍚'); // not the ice cream "eis"
    expect(resolveProductGlyph(name: 'Teebeutel'), kNeutralGlyph);
    expect(resolveProductGlyph(name: 'Eis'), '🍦');
  });

  test('a stored non-generic backend glyph wins; generic ones do not', () {
    expect(resolveProductGlyph(name: 'Milch', backendIcon: '🥣'), '🥣');
    expect(resolveProductGlyph(name: 'Milch', backendIcon: '📦'), '🥛');
    expect(resolveProductGlyph(name: 'Milch', backendIcon: ''), '🥛');
  });

  test('category is the fallback, then the neutral glyph', () {
    expect(resolveProductGlyph(name: 'Zaubertrank', category: '🥫 Konserven'), '🥫');
    expect(resolveProductGlyph(name: 'Zaubertrank', category: 'Obst & Gemüse'), '🥦');
    expect(resolveProductGlyph(name: 'Zaubertrank', category: '📦 Sonstiges'),
        kNeutralGlyph);
    expect(resolveProductGlyph(name: 'Zaubertrank'), kNeutralGlyph);
    expect(resolveProductGlyph(name: null, fallback: '🛒'), '🛒');
  });

  test('a raw receipt label does not become the icon truth; the corrected name does', () {
    expect(resolveProductGlyph(name: 'ERBSENPROTEIN'), kNeutralGlyph);
    expect(resolveProductGlyph(name: 'Vly Joghurt'), '🥣');
  });
}
