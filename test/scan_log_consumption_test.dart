import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/widgets/barcode_scanner_view.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/calories/models/food_search_models.dart';
import 'package:savvy/features/calories/state/calories_controller.dart';
import 'package:savvy/features/calories/widgets/scan_log_sheet.dart';
import 'package:savvy/features/capture/product_code.dart';
import 'package:savvy/features/integrations/data/integrations_repository.dart';
import 'package:savvy/features/integrations/models/integration_models.dart';
import 'package:savvy/features/kitchen/data/scan_inventory_repository.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';

import 'support/fake_session_controller.dart';

/// FPD-01 A / C / G on the Nutrition-context barcode consumption path
/// (`showScanLogSheet`): a scan logs a consumption and nothing else, a retry of
/// the same confirmation reuses its key, and a non-product code is never
/// looked up.

class _Integrations implements IntegrationsRepository {
  final List<String> lookups = [];

  @override
  Future<ProductLookupResult> lookupBarcode(String workspaceId, String barcode) async {
    lookups.add(barcode);
    return ProductLookupResult(
      found: true,
      barcode: barcode,
      productName: 'Kinder Riegel',
      brand: 'Ferrero',
      nutritionBasis: NutritionBasis.per100g,
      kcal: 534,
      proteinG: 7.9,
      carbsG: 55.5,
      fatG: 30.5,
      packageQuantity: 500,
      packageUnit: 'g',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Stock implements ScanInventoryRepository {
  _Stock(this.candidates);

  List<InventoryMatchCandidate> candidates;
  final List<({int id, double amount, String key})> consumed = [];
  int matches = 0;
  Object? failConsume;

  @override
  Future<List<InventoryMatchCandidate>> matchScannedProduct(
    String workspaceId, {
    String? barcode,
    String? name,
  }) async {
    matches++;
    return candidates;
  }

  @override
  Future<ConsumeResult> consumeConfirmed(
    String workspaceId,
    int itemId,
    double amount, {
    required String idempotencyKey,
  }) async {
    consumed.add((id: itemId, amount: amount, key: idempotencyKey));
    if (failConsume != null) throw failConsume!;
    throw UnimplementedError('result is not used by the flow');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

InventoryMatchCandidate _candidate({
  int id = 7,
  double amount = 400,
  String unit = 'g',
  bool strong = false,
}) => InventoryMatchCandidate(
  itemId: id,
  itemName: 'Kinder Riegel',
  amount: amount,
  unit: unit,
  reason: strong ? 'same_barcode_purchased' : 'same_product_key',
  strong: strong,
);

class _Ui extends CaloriesUiController {
  _Ui(this.requests, this.outcomes);

  final List<LogFromFoodRequest> requests;
  final List<bool> outcomes;

  @override
  Future<bool> submitFromFood(LogFromFoodRequest request) async {
    requests.add(request);
    return outcomes.isEmpty ? true : outcomes.removeAt(0);
  }
}

Future<(_Integrations, List<LogFromFoodRequest>)> _open(
  WidgetTester tester, {
  required List<String> payloads,
  List<bool> outcomes = const [],
  _Stock? stock,
}) async {
  final integrations = _Integrations();
  final requests = <LogFromFoodRequest>[];
  final queue = [...outcomes];
  final container = ProviderContainer(
      overrides: [
        sessionControllerProvider.overrideWith(FakeSessionController.new),
        integrationsRepositoryProvider.overrideWithValue(integrations),
        scanInventoryRepositoryProvider.overrideWithValue(stock ?? _Stock(const [])),
        caloriesUiControllerProvider.overrideWith(() => _Ui(requests, queue)),
        barcodeScannerBuilderProvider.overrideWithValue(
          (onDetect, onCancel) => Column(
            children: [
              for (var i = 0; i < payloads.length; i++)
                TextButton(
                  key: Key('scan-$i'),
                  onPressed: () => onDetect(payloads[i]),
                  child: Text('scan $i'),
                ),
            ],
          ),
        ),
      ],
  );
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              key: const Key('open'),
              onPressed: () => showScanLogSheet(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.tap(find.byKey(const Key('open')));
  await tester.pumpAndSettle();
  return (integrations, requests);
}

void main() {
  testWidgets('a non-product QR is never looked up and never logged', (tester) async {
    final (integrations, requests) = await _open(
      tester,
      payloads: ['https://example.org/wifi?pw=1'],
    );
    await tester.tap(find.byKey(const Key('scan-0')));
    await tester.pumpAndSettle();

    expect(integrations.lookups, isEmpty);
    expect(requests, isEmpty);
    expect(find.text(kNotAProductCodeMessage), findsOneWidget);
  });

  testWidgets('quarter / half / whole package fill the grams; the effect is stated', (tester) async {
    await _open(tester, payloads: ['4008400205852']);
    await tester.tap(find.byKey(const Key('scan-0')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('consumption-effect-notice')), findsOneWidget);
    expect(find.textContaining('Einkaufsliste, Vorrat und Ausgaben'), findsOneWidget);

    await tester.tap(find.byKey(const Key('portion-quarter')));
    await tester.pump();
    expect(find.widgetWithText(TextField, '125'), findsOneWidget);
    await tester.tap(find.byKey(const Key('portion-half')));
    await tester.pump();
    expect(find.widgetWithText(TextField, '250'), findsOneWidget);
    await tester.tap(find.byKey(const Key('portion-whole')));
    await tester.pump();
    expect(find.widgetWithText(TextField, '500'), findsOneWidget);
  });

  testWidgets('a retry of the SAME confirmation reuses its key; another amount gets a new one', (
    tester,
  ) async {
    final (_, requests) = await _open(
      tester,
      payloads: ['4008400205852'],
      outcomes: [false, false, true], // two failures, then success
    );
    await tester.tap(find.byKey(const Key('scan-0')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('portion-quarter')));
    await tester.pump();
    await tester.tap(find.text('Loggen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Loggen')); // retry, identical
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('portion-half'))); // a different amount
    await tester.pump();
    await tester.tap(find.text('Loggen'));
    await tester.pumpAndSettle();

    expect(requests, hasLength(3));
    expect(requests[0].clientKey, isNotNull);
    expect(requests[1].clientKey, requests[0].clientKey, reason: 'same food + amount');
    expect(requests[2].clientKey, isNot(requests[0].clientKey), reason: 'changed amount');
    expect(requests.map((r) => r.quantityValue), [125, 125, 250]);
    expect(requests.every((r) => r.provider == 'openfoodfacts'), isTrue);
  });

  test('the request carries client_key only when set (old contract unchanged)', () {
    const bare = LogFromFoodRequest(provider: 'usda', externalId: '1', quantityValue: 10);
    expect(bare.toJson().containsKey('client_key'), isFalse);
    const keyed = LogFromFoodRequest(
      provider: 'openfoodfacts',
      externalId: '4008400205852',
      quantityValue: 10,
      clientKey: 'k',
    );
    expect(keyed.toJson()['client_key'], 'k');
  });

  group('FPD-01 rule 2: "Ist das aus deinem Vorrat?" is optional and explicit', () {
    Future<void> confirmQuarter(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('scan-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('portion-quarter'))); // 125 g
      await tester.pump();
      await tester.tap(find.text('Loggen'));
      await tester.pumpAndSettle();
    }

    testWidgets('no plausible stock: no question, nothing deducted', (tester) async {
      final stock = _Stock(const []);
      final (_, requests) = await _open(tester, payloads: ['4008400205852'], stock: stock);
      await confirmQuarter(tester);

      expect(requests, hasLength(1));
      expect(stock.matches, 1);
      expect(find.byKey(const Key('inventory-offer')), findsNothing);
      expect(stock.consumed, isEmpty);
    });

    testWidgets('declining leaves the stock untouched', (tester) async {
      final stock = _Stock([_candidate()]);
      await _open(tester, payloads: ['4008400205852'], stock: stock);
      await confirmQuarter(tester);

      expect(find.byKey(const Key('inventory-offer')), findsOneWidget);
      expect(stock.consumed, isEmpty, reason: 'showing the question deducts nothing');
      await tester.tap(find.byKey(const Key('offer-decline')));
      await tester.pumpAndSettle();
      expect(stock.consumed, isEmpty);
    });

    testWidgets('picking a row deducts exactly the consumed grams, once, with a key', (tester) async {
      final stock = _Stock([_candidate(amount: 400)]);
      await _open(tester, payloads: ['4008400205852'], stock: stock);
      await confirmQuarter(tester);

      await tester.tap(find.byKey(const Key('offer-7')));
      await tester.pumpAndSettle();

      // the fake throws UnimplementedError (result unused) -> the dialog reports
      // a failure but the request itself is what we assert
      expect(stock.consumed, hasLength(1));
      expect(stock.consumed.single.id, 7);
      expect(stock.consumed.single.amount, 125);
      expect(stock.consumed.single.key, isNotEmpty);
    });

    testWidgets('stock in kg is converted, and a smaller stock is capped and said so', (tester) async {
      final stock = _Stock([_candidate(amount: 0.1, unit: 'kg')]); // 100 g < 125 g
      await _open(tester, payloads: ['4008400205852'], stock: stock);
      await confirmQuarter(tester);

      expect(find.textContaining('es werden nur 100 g abgezogen'), findsOneWidget);
      await tester.tap(find.byKey(const Key('offer-7')));
      await tester.pumpAndSettle();
      expect(stock.consumed.single.amount, closeTo(0.1, 1e-9));
    });

    testWidgets('a failed deduction keeps the logged consumption and the same key on retry', (tester) async {
      final stock = _Stock([_candidate()])..failConsume = StateError('x');
      final (_, requests) = await _open(tester, payloads: ['4008400205852'], stock: stock);
      await confirmQuarter(tester);

      await tester.tap(find.byKey(const Key('offer-7')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Ernährung bleibt bestehen'), findsOneWidget);
      await tester.tap(find.byKey(const Key('offer-7')));
      await tester.pumpAndSettle();

      expect(requests, hasLength(1), reason: 'the consumption was logged once');
      expect(stock.consumed.map((c) => c.key).toSet(), hasLength(1));
    });

    testWidgets('non-mass units (ml, pieces) are never offered', (tester) async {
      final stock = _Stock([_candidate(unit: 'ml'), _candidate(id: 8, unit: 'Stk')]);
      await _open(tester, payloads: ['4008400205852'], stock: stock);
      await confirmQuarter(tester);
      expect(find.byKey(const Key('inventory-offer')), findsNothing);
    });
  });
}
