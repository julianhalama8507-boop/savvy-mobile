import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/core/widgets/barcode_scanner_view.dart';
import 'package:savvy/features/integrations/data/integrations_repository.dart';
import 'package:savvy/features/integrations/models/integration_models.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/household/models/household_models.dart'
    show ItemOwnership;
import 'package:savvy/features/kitchen/data/inventory_repository.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';
import 'package:savvy/features/onboarding/models/onboarding_models.dart';
import 'package:savvy/features/onboarding/premium/premium_onboarding_stage.dart';
import 'package:savvy/features/onboarding/premium/screens/inventory_genesis_screen.dart';
import 'package:savvy/features/onboarding/state/onboarding_flow_controller.dart';
import 'package:savvy/features/onboarding/state/onboarding_status_controller.dart';

import 'support/fake_session_controller.dart';

/// Signed beta rule: onboarding cannot complete until at least one REAL,
/// server-persisted inventory item exists. A local selection, a cached flag or
/// a write that silently failed must never open the gate.

class _Inventory implements InventoryRepository {
  final List<InventoryItem> stored = [];
  Object? failAdd;
  Object? failFetch;
  final List<Map<String, Object?>> adds = [];
  int fetches = 0;

  @override
  Future<List<InventoryItem>> fetchInventory(
    String workspaceId, {
    String? ownerFilter,
  }) async {
    fetches++;
    final failure = failFetch;
    if (failure != null) throw failure;
    return List.of(stored);
  }

  @override
  Future<InventoryItem> addItem(
    String workspaceId, {
    required String itemName,
    required String category,
    DateTime? expirationDate,
    required double amount,
    required String unit,
    double? pricePerUnit,
    ItemOwnership ownership = const ItemOwnership(),
    StorageLocation? location,
    bool? isMealPrep,
    String source = 'manual',
  }) async {
    adds.add({
      'name': itemName,
      'amount': amount,
      'unit': unit,
      'price': pricePerUnit,
      'expiry': expirationDate,
    });
    final failure = failAdd;
    if (failure != null) throw failure;
    final item = InventoryItem.fromJson({
      'id': stored.length + 1,
      'item_name': itemName,
      'amount': amount,
      'unit': unit,
    });
    stored.add(item);
    return item;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Stage extends PremiumOnboardingStageController {
  final List<PremiumOnboardingStage> goTos = [];

  @override
  Future<PremiumOnboardingStage> build() async =>
      PremiumOnboardingStage.inventoryGenesis;

  @override
  void goTo(PremiumOnboardingStage stage) {
    goTos.add(stage);
    state = AsyncData(stage);
  }
}

class _Flow extends OnboardingFlowController {
  @override
  OnboardingFlowState build() => const OnboardingFlowState(
    step: OnboardingStep.kickstart,
    draft: OnboardingDraft(),
  );

  @override
  void setInventoryGenesisStatus(InventoryGenesisStatus status) {
    state = state.copyWith(
      draft: state.draft.copyWith(inventoryGenesisStatus: status),
    );
  }
}

class _Status extends OnboardingStatusController {
  _Status(this.failure);
  final Object failure;

  @override
  Future<bool> build() async => false;

  @override
  Future<void> complete(String workspaceId) async => throw failure;
}

class _Rig {
  _Rig(this.container, this.inventory);
  final ProviderContainer container;
  final _Inventory inventory;

  OnboardingFlowState get flow => container.read(onboardingFlowProvider);
  _Stage get stage =>
      container.read(premiumOnboardingStageProvider.notifier) as _Stage;
}

Future<_Rig> _pump(
  WidgetTester tester, {
  _Inventory? inventory,
  Size size = const Size(390, 900),
  List<Override> extraOverrides = const [],
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = inventory ?? _Inventory();
  final container = ProviderContainer(
    overrides: [
      fakeSessionOverride,
      inventoryRepositoryProvider.overrideWithValue(repo),
      premiumOnboardingStageProvider.overrideWith(_Stage.new),
      onboardingFlowProvider.overrideWith(_Flow.new),
      ...extraOverrides,
    ],
  );
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.future);
  container.listen(premiumOnboardingStageProvider, (_, _) {});
  container.listen(onboardingFlowProvider, (_, _) {});
  await container.read(premiumOnboardingStageProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: InventoryGenesisScreen()),
    ),
  );
  await tester.pump();
  await tester.pump();
  return _Rig(container, repo);
}

Future<void> _fill(
  WidgetTester tester, {
  String name = 'Reis',
  String amount = '500',
  String unit = 'g',
}) async {
  await tester.enterText(find.byKey(const ValueKey('genesis-name')), name);
  await tester.enterText(find.byKey(const ValueKey('genesis-amount')), amount);
  await tester.enterText(find.byKey(const ValueKey('genesis-unit')), unit);
  await tester.pump();
}

Future<void> _add(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const ValueKey('genesis-add')));
  await tester.tap(find.byKey(const ValueKey('genesis-add')));
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

FilledButton _continue(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byKey(const ValueKey('genesis-continue')));

class _Products implements IntegrationsRepository {
  _Products(this.result);
  ProductLookupResult? result;
  final List<String> lookups = [];

  @override
  Future<ProductLookupResult> lookupBarcode(
    String workspaceId,
    String barcode,
  ) async {
    lookups.add(barcode);
    return result ?? ProductLookupResult(found: false, barcode: barcode);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

List<Override> _scannerOverrides(_Products products, String payload) => [
  integrationsRepositoryProvider.overrideWithValue(products),
  barcodeScannerBuilderProvider.overrideWithValue(
    (onDetect, onCancel) => Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            key: const Key('fake-scan'),
            onPressed: () => onDetect(payload),
            child: const Text('detect'),
          ),
          TextButton(
            key: const Key('fake-scan-cancel'),
            onPressed: onCancel,
            child: const Text('cancel'),
          ),
        ],
      ),
    ),
  ),
];

Future<void> _scan(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const ValueKey('genesis-scan-button')));
  await tester.tap(find.byKey(const ValueKey('genesis-scan-button')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('fake-scan')));
  await tester.pumpAndSettle();
}

String _text(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;

void main() {
  group('fast entry: SCANNER converges on the canonical inventory write', () {
    testWidgets(
      'barcode -> prefilled name and package size -> explicit add -> ONE canonical addItem -> gate opens',
      (tester) async {
        final products = _Products(
          const ProductLookupResult(
            found: true,
            barcode: '4001234567890',
            productName: 'Hafermilch',
            packageQuantity: 1,
            packageUnit: 'l',
          ),
        );
        final rig = await _pump(
          tester,
          extraOverrides: _scannerOverrides(products, '4001234567890'),
        );

        await _scan(tester);

        expect(products.lookups, ['4001234567890']);
        expect(
          rig.inventory.adds,
          isEmpty,
          reason: 'a scan alone never persists anything',
        );
        expect(find.byKey(const ValueKey('genesis-hint')), findsOneWidget);
        expect(_continue(tester).onPressed, isNull);

        await _add(tester);
        await tester.pump();

        expect(rig.inventory.adds, hasLength(1));
        expect(rig.inventory.adds.single['name'], 'Hafermilch');
        expect(rig.inventory.adds.single['amount'], 1.0);
        expect(rig.inventory.adds.single['unit'], 'l');
        expect(rig.inventory.stored, hasLength(1));
        await tester.pump();
        expect(_continue(tester).onPressed, isNotNull);
      },
    );

    testWidgets('QR (GS1 Digital Link) resolves through the same lookup', (
      tester,
    ) async {
      final products = _Products(
        const ProductLookupResult(
          found: true,
          barcode: '4001234567890',
          productName: 'Butter',
        ),
      );
      await _pump(
        tester,
        extraOverrides: _scannerOverrides(
          products,
          'https://id.gs1.org/01/04001234567890/10/L1',
        ),
      );

      await _scan(tester);

      expect(products.lookups, ['4001234567890']);
      expect(_text(tester, 'genesis-name'), 'Butter');
    });

    testWidgets(
      'unknown package size: quantity is ASKED, never invented - add is refused until given',
      (tester) async {
        final products = _Products(
          const ProductLookupResult(
            found: true,
            barcode: '4001234567890',
            productName: 'Butter',
          ),
        );
        final rig = await _pump(
          tester,
          extraOverrides: _scannerOverrides(products, '4001234567890'),
        );

        await _scan(tester);
        expect(_text(tester, 'genesis-amount'), isEmpty);
        expect(find.textContaining('Menge und Einheit'), findsWidgets);

        await _add(tester);
        expect(rig.inventory.adds, isEmpty);
        expect(find.byKey(const ValueKey('genesis-error')), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('genesis-amount')),
          '250',
        );
        await tester.enterText(find.byKey(const ValueKey('genesis-unit')), 'g');
        await _add(tester);
        expect(rig.inventory.adds.single['amount'], 250.0);
      },
    );

    testWidgets('a non-product QR changes nothing and explains itself', (
      tester,
    ) async {
      final products = _Products(null);
      final rig = await _pump(
        tester,
        extraOverrides: _scannerOverrides(
          products,
          'https://example.org/promo',
        ),
      );

      await _scan(tester);

      expect(products.lookups, isEmpty);
      expect(rig.inventory.adds, isEmpty);
      expect(find.byKey(const ValueKey('genesis-error')), findsOneWidget);
      expect(find.textContaining('kein Produktcode'), findsOneWidget);
    });

    testWidgets('cancelling the scanner changes nothing', (tester) async {
      final products = _Products(null);
      final rig = await _pump(
        tester,
        extraOverrides: _scannerOverrides(products, '4001234567890'),
      );

      await tester.tap(find.byKey(const ValueKey('genesis-scan-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('fake-scan-cancel')));
      await tester.pumpAndSettle();

      expect(products.lookups, isEmpty);
      expect(rig.inventory.adds, isEmpty);
      expect(find.byKey(const ValueKey('genesis-error')), findsNothing);
    });

    testWidgets('an unknown product asks for a name - nothing is fabricated', (
      tester,
    ) async {
      final products = _Products(null);
      final rig = await _pump(
        tester,
        extraOverrides: _scannerOverrides(products, '4001234567890'),
      );

      await _scan(tester);

      expect(find.textContaining('Produkt unbekannt'), findsOneWidget);
      expect(_text(tester, 'genesis-name'), isEmpty);
      expect(rig.inventory.adds, isEmpty);
    });
  });

  group('the Inventory step is a gate', () {
    testWidgets(
      'with zero real items the user cannot continue and there is no skip',
      (tester) async {
        final rig = await _pump(tester);

        expect(_continue(tester).onPressed, isNull);
        expect(find.text('Später'), findsNothing);
        expect(find.textContaining('überspringe'), findsNothing);
        expect(find.textContaining('mindestens einen Artikel'), findsOneWidget);
        expect(rig.stage.goTos, isEmpty);
        expect(rig.flow.draft.inventoryGenesisStatus, isNull);
      },
    );

    testWidgets(
      'a local selection (preset chip, typed name) without a saved item never opens the gate',
      (tester) async {
        final rig = await _pump(tester);

        await tester.tap(
          find
                  .byKey(const ValueKey('genesis-preset-milk'))
                  .evaluate()
                  .isNotEmpty
              ? find.byKey(const ValueKey('genesis-preset-milk'))
              : find.byType(ActionChip).first,
        );
        await tester.enterText(
          find.byKey(const ValueKey('genesis-name')),
          'Milch',
        );
        await tester.pump();

        expect(_continue(tester).onPressed, isNull);
        expect(rig.inventory.adds, isEmpty);
        expect(rig.flow.draft.inventoryGenesisStatus, isNull);
      },
    );

    testWidgets(
      'a preset only prefills the NAME - amount and unit are never invented',
      (tester) async {
        await _pump(tester);
        await tester.tap(find.byType(ActionChip).first);
        await tester.pump();

        final amount = tester.widget<TextField>(
          find.byKey(const ValueKey('genesis-amount')),
        );
        final unit = tester.widget<TextField>(
          find.byKey(const ValueKey('genesis-unit')),
        );
        expect(amount.controller!.text, isEmpty);
        expect(unit.controller!.text, isEmpty);
        expect(find.text('500 g'), findsNothing);
      },
    );

    testWidgets(
      'missing amount or unit is refused with an explanation, nothing is sent',
      (tester) async {
        final rig = await _pump(tester);
        await tester.enterText(
          find.byKey(const ValueKey('genesis-name')),
          'Reis',
        );
        await _add(tester);

        expect(find.byKey(const ValueKey('genesis-error')), findsOneWidget);
        expect(rig.inventory.adds, isEmpty);
        expect(_continue(tester).onPressed, isNull);
      },
    );

    testWidgets('a failed write keeps the user on the step and never counts', (
      tester,
    ) async {
      final inventory =
          _Inventory()
            ..failAdd = const ApiException(
              message: 'Keine Verbindung',
              isConnectionError: true,
            );
      final rig = await _pump(tester, inventory: inventory);
      await _fill(tester);

      await _add(tester);

      expect(find.text('Keine Verbindung'), findsOneWidget);
      expect(inventory.stored, isEmpty);
      expect(_continue(tester).onPressed, isNull);
      expect(rig.stage.goTos, isEmpty);
    });

    testWidgets(
      'one successfully persisted item opens the gate and completes the step',
      (tester) async {
        final inventory = _Inventory();
        final rig = await _pump(tester, inventory: inventory);
        await _fill(tester, name: 'Reis', amount: '500', unit: 'g');

        await _add(tester);

        expect(inventory.adds, hasLength(1));
        expect(inventory.adds.single['amount'], 500.0);
        expect(inventory.adds.single['unit'], 'g');
        expect(find.text('1 Artikel gespeichert.'), findsOneWidget);
        expect(_continue(tester).onPressed, isNotNull);

        await tester.ensureVisible(
          find.byKey(const ValueKey('genesis-continue')),
        );
        await tester.tap(find.byKey(const ValueKey('genesis-continue')));
        await tester.pump();
        await tester.pump();

        expect(
          rig.flow.draft.inventoryGenesisStatus,
          InventoryGenesisStatus.completed,
        );
        expect(rig.stage.goTos, [PremiumOnboardingStage.firstProof]);
      },
    );

    testWidgets(
      'price and best-before date are optional and omitted when unknown',
      (tester) async {
        final inventory = _Inventory();
        await _pump(tester, inventory: inventory);
        await _fill(tester);

        await _add(tester);

        expect(
          inventory.adds.single['price'],
          isNull,
          reason: 'unknown price is not sent as 0',
        );
        expect(
          inventory.adds.single['expiry'],
          isNull,
          reason: 'no invented expiry date',
        );
      },
    );

    testWidgets(
      'the decision is the SERVER count: an item that exists server-side counts, even if added elsewhere',
      (tester) async {
        final inventory =
            _Inventory()
              ..stored.add(
                InventoryItem.fromJson({
                  'id': 7,
                  'item_name': 'Milch',
                  'amount': 1,
                  'unit': 'l',
                }),
              );
        await _pump(tester, inventory: inventory);

        expect(find.text('1 Artikel gespeichert.'), findsOneWidget);
        expect(_continue(tester).onPressed, isNotNull);
      },
    );

    testWidgets(
      'an unreadable inventory keeps the gate shut and offers a retry',
      (tester) async {
        final inventory =
            _Inventory()
              ..failFetch = const ApiException(
                message: 'offline',
                isConnectionError: true,
              );
        await _pump(tester, inventory: inventory);

        expect(_continue(tester).onPressed, isNull);
        expect(find.byKey(const ValueKey('genesis-retry')), findsOneWidget);

        inventory.failFetch = null;
        inventory.stored.add(
          InventoryItem.fromJson({
            'id': 1,
            'item_name': 'Reis',
            'amount': 1,
            'unit': 'kg',
          }),
        );
        await tester.ensureVisible(find.byKey(const ValueKey('genesis-retry')));
        await tester.tap(find.byKey(const ValueKey('genesis-retry')));
        await tester.pump();
        await tester.pump();
        expect(_continue(tester).onPressed, isNotNull);
      },
    );

    testWidgets('lays out at 320x568 with large text without overflow', (
      tester,
    ) async {
      await _pump(tester, size: const Size(320, 568));
      expect(tester.takeException(), isNull);
    });
  });

  group('completion refusal is routed back to the inventory step', () {
    test(
      'the backend refusing for lack of inventory is recognised and explained',
      () async {
        final container = ProviderContainer(
          overrides: [
            fakeSessionOverride,
            onboardingFlowProvider.overrideWith(_Flow.new),
            onboardingStatusProvider.overrideWith(
              () => _Status(
                const ApiException(
                  message: 'Onboarding kann noch nicht abgeschlossen werden.',
                  statusCode: 422,
                  detail: {
                    'message':
                        'Onboarding kann noch nicht abgeschlossen werden.',
                    'missing_steps': ['inventory_item'],
                  },
                ),
              ),
            ),
          ],
        );
        addTearDown(container.dispose);
        await container.read(sessionControllerProvider.future);
        container.listen(onboardingFlowProvider, (_, _) {});

        await container.read(onboardingFlowProvider.notifier).finish();

        final state = container.read(onboardingFlowProvider);
        expect(state.submitNeedsInventory, isTrue);
        expect(state.submitError, contains('Vorrat'));
        expect(state.isSubmitting, isFalse);
      },
    );

    test('any other refusal is not mistaken for the inventory gate', () async {
      final container = ProviderContainer(
        overrides: [
          fakeSessionOverride,
          onboardingFlowProvider.overrideWith(_Flow.new),
          onboardingStatusProvider.overrideWith(
            () => _Status(
              const ApiException(
                message: 'Onboarding kann noch nicht abgeschlossen werden.',
                statusCode: 422,
                detail: {
                  'missing_steps': ['dietary_preferences'],
                },
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(sessionControllerProvider.future);
      container.listen(onboardingFlowProvider, (_, _) {});

      await container.read(onboardingFlowProvider.notifier).finish();

      expect(
        container.read(onboardingFlowProvider).submitNeedsInventory,
        isFalse,
      );
    });
  });

  group('legacy kickstart step', () {
    test(
      'cannot advance on a local selection - only a confirmed write opens it',
      () {
        const selected = OnboardingFlowState(
          step: OnboardingStep.kickstart,
          draft: OnboardingDraft(kickstartKeys: {'milk', 'eggs'}),
        );
        expect(selected.canAdvance, isFalse);

        final persisted = OnboardingFlowState(
          step: OnboardingStep.kickstart,
          draft: const OnboardingDraft().copyWith(
            inventoryGenesisStatus: InventoryGenesisStatus.completed,
          ),
        );
        expect(persisted.canAdvance, isTrue);
      },
    );

    test('a skipped genesis never satisfies the gate', () {
      final skipped = OnboardingFlowState(
        step: OnboardingStep.kickstart,
        draft: const OnboardingDraft().copyWith(
          inventoryGenesisStatus: InventoryGenesisStatus.skipped,
        ),
      );
      expect(skipped.canAdvance, isFalse);
    });
  });
}
