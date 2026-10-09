import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/widgets/barcode_scanner_view.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/capture/product_code.dart';
import 'package:savvy/features/integrations/data/integrations_repository.dart';
import 'package:savvy/features/integrations/models/integration_models.dart';
import 'package:savvy/features/purchases/state/purchase_draft_controller.dart';
import 'package:savvy/features/purchases/widgets/barcode_capture_flow.dart';

import 'support/fake_session_controller.dart';

class _Integrations implements IntegrationsRepository {
  final List<String> lookups = [];
  ProductLookupResult? Function(String code)? onLookup;
  Object? failWith;

  @override
  Future<ProductLookupResult> lookupBarcode(
    String workspaceId,
    String barcode,
  ) async {
    lookups.add(barcode);
    final failure = failWith;
    if (failure != null) throw failure;
    return onLookup?.call(barcode) ??
        ProductLookupResult(
          found: true,
          barcode: barcode,
          productName: 'Hafermilch',
          brand: 'Oatly',
          packageQuantity: 1,
          packageUnit: 'l',
        );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Camera-free stand-in for the ONE scanner engine: emits decoded strings.
Widget _fakeScanner(
  ValueChanged<String> onDetect,
  VoidCallback onCancel,
  List<String> payloads,
) => Column(
  children: [
    for (var i = 0; i < payloads.length; i++)
      TextButton(
        key: Key('scan-$i'),
        onPressed: () => onDetect(payloads[i]),
        child: Text('scan ${payloads[i]}'),
      ),
  ],
);

Future<(ProviderContainer, _Integrations)> _open(
  WidgetTester tester,
  List<String> payloads,
) async {
  final integrations = _Integrations();
  final container = ProviderContainer(
    overrides: [
      fakeSessionOverride,
      integrationsRepositoryProvider.overrideWithValue(integrations),
      barcodeScannerBuilderProvider.overrideWithValue(
        (onDetect, onCancel) => _fakeScanner(onDetect, onCancel, payloads),
      ),
    ],
  );
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.future);
  container.listen(purchaseDraftControllerProvider, (_, _) {});
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Builder(
          builder:
              (context) => Scaffold(
                body: TextButton(
                  key: const Key('open'),
                  onPressed: () => startBarcodeCaptureFlow(context),
                  child: const Text('open'),
                ),
              ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const Key('open')));
  await tester.pumpAndSettle();
  return (container, integrations);
}

void main() {
  group('parseProductCode (barcode AND QR payloads)', () {
    test('plain EAN / UPC / GTIN digits are product codes', () {
      expect(parseProductCode('4001234567890'), '4001234567890'); // EAN-13
      expect(parseProductCode('012345678905'), '012345678905'); // UPC-A
      expect(parseProductCode('40123455'), '40123455'); // EAN-8
      expect(parseProductCode('  4001234567890\n'), '4001234567890');
    });

    test('a QR with a GS1 Digital Link carries the same GTIN', () {
      expect(
        parseProductCode('https://id.gs1.org/01/04001234567890/10/LOT1'),
        '4001234567890',
        reason: 'the zero-padded GTIN-14 resolves under its canonical EAN-13',
      );
      expect(
        parseProductCode('https://brand.example/p/01/09506000134352?x=1'),
        '9506000134352',
      );
    });

    test('a QR with a GS1 element string carries the GTIN', () {
      expect(parseProductCode('(01)04001234567890(17)261231'), '4001234567890');
      expect(parseProductCode('(01)04001234567890'), '4001234567890');
    });

    test('anything that is not a product is rejected (no guessing)', () {
      for (final junk in [
        '',
        '   ',
        'https://example.org/promo',
        'WIFI:S:home;T:WPA;P:secret;;',
        'BEGIN:VCARD',
        'Hafermilch',
        '1234567', // too short
        '123456789012345', // too long
        '4001234567890x',
        'https://example.org/01/123', // not a 14-digit GTIN
        'x' * 600,
      ]) {
        expect(parseProductCode(junk), isNull, reason: junk);
      }
    });
  });

  group('scanned barcode / QR enters the ONE product-resolution path', () {
    testWidgets('barcode -> lookup -> reviewable draft line', (tester) async {
      final (container, integrations) = await _open(tester, ['4001234567890']);

      await tester.tap(find.byKey(const Key('scan-0')));
      await tester.pumpAndSettle();

      expect(integrations.lookups, ['4001234567890']);
      expect(find.text('Produkt gefunden — bitte prüfen'), findsOneWidget);
      expect(find.text('Hafermilch'), findsOneWidget);
      expect(
        container.read(purchaseDraftControllerProvider).draft.lines,
        isEmpty,
        reason: 'nothing is added before the explicit confirmation',
      );

      await tester.tap(find.text('Zum Kauf hinzufügen'));
      await tester.pumpAndSettle();
      final lines = container.read(purchaseDraftControllerProvider).draft.lines;
      expect(lines, hasLength(1));
      expect(lines.single.barcode, '4001234567890');
    });

    testWidgets('QR (GS1 Digital Link) -> the SAME lookup with the GTIN', (
      tester,
    ) async {
      final (_, integrations) = await _open(tester, [
        'https://id.gs1.org/01/04001234567890/10/LOT1',
      ]);

      await tester.tap(find.byKey(const Key('scan-0')));
      await tester.pumpAndSettle();

      expect(integrations.lookups, ['4001234567890']);
      expect(find.text('Produkt gefunden — bitte prüfen'), findsOneWidget);
    });

    testWidgets('a non-product QR makes NO lookup and NO mutation', (
      tester,
    ) async {
      final (container, integrations) = await _open(tester, [
        'https://example.org/promo?code=SAVE10',
      ]);

      await tester.tap(find.byKey(const Key('scan-0')));
      await tester.pumpAndSettle();

      expect(integrations.lookups, isEmpty);
      expect(find.text(kNotAProductCodeMessage), findsOneWidget);
      expect(find.text('Erneut scannen'), findsOneWidget);
      expect(
        container.read(purchaseDraftControllerProvider).draft.lines,
        isEmpty,
      );

      // Recoverable: back to the scanner.
      await tester.tap(find.text('Erneut scannen'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('scan-0')), findsOneWidget);
    });

    testWidgets(
      'an unknown product is offered for manual completion, never faked',
      (tester) async {
        final (container, integrations) = await _open(tester, [
          '4001234567890',
        ]);
        integrations.onLookup =
            (code) => ProductLookupResult(found: false, barcode: code);

        await tester.tap(find.byKey(const Key('scan-0')));
        await tester.pumpAndSettle();

        expect(find.text('Produkt unbekannt — bitte ergänzen'), findsOneWidget);
        expect(
          container.read(purchaseDraftControllerProvider).draft.lines,
          isEmpty,
        );
      },
    );

    testWidgets('a lookup failure is explained without raw exceptions', (
      tester,
    ) async {
      final (_, integrations) = await _open(tester, ['4001234567890']);
      integrations.failWith = StateError('socket exploded');

      await tester.tap(find.byKey(const Key('scan-0')));
      await tester.pumpAndSettle();

      expect(
        find.text('Produkt konnte nicht nachgeschlagen werden.'),
        findsOneWidget,
      );
      expect(find.textContaining('socket exploded'), findsNothing);
      expect(find.text('Erneut scannen'), findsOneWidget);
    });

    testWidgets(
      'LEARNING LOOP: a corrected name replaces the stale cached mapping and the next scan uses it without a network trip',
      (tester) async {
        final (_, integrations) = await _open(tester, ['4001234567890']);
        integrations.onLookup =
            (code) => ProductLookupResult(
              found: true,
              barcode: code,
              productName: 'Falscher Name',
              packageQuantity: 1,
              packageUnit: 'l',
            );

        await tester.tap(find.byKey(const Key('scan-0')));
        await tester.pumpAndSettle();
        expect(find.text('Falscher Name'), findsOneWidget);

        // The user corrects the interpretation and confirms.
        await tester.enterText(
          find.byType(TextField).first,
          'Hafermilch Barista',
        );
        await tester.tap(find.text('Zum Kauf hinzufügen'));
        await tester.pumpAndSettle();

        // Same product again (same session): resolves from the corrected cache.
        await tester.tap(find.byKey(const Key('open')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('scan-0')));
        await tester.pumpAndSettle();

        expect(
          integrations.lookups,
          hasLength(1),
          reason: 'no second network trip',
        );
        expect(find.text('Hafermilch Barista'), findsOneWidget);
        expect(find.text('Falscher Name'), findsNothing);
      },
    );

    testWidgets('a repeated scan of the same code resolves from the cache', (
      tester,
    ) async {
      final (_, integrations) = await _open(tester, ['4001234567890']);

      await tester.tap(find.byKey(const Key('scan-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Weiteren Barcode scannen'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('scan-0')));
      await tester.pumpAndSettle();

      expect(integrations.lookups, hasLength(1));
    });
  });
}
