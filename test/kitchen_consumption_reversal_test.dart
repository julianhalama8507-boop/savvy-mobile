import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/models/fact_knowledge.dart';
import 'package:savvy/core/network/api_client.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/household/state/household_controller.dart';
import 'package:savvy/features/kitchen/data/inventory_repository.dart';
import 'package:savvy/features/kitchen/kitchen_messages.dart';
import 'package:savvy/features/kitchen/kitchen_screen.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';
import 'package:savvy/features/today/data/today_repository.dart';

import 'calories_controller_test.dart' show FakeTodayRepository;
import 'support/fake_availability_controller.dart';

/// "Verbrauch rückgängig machen": the correction CTA must be reachable,
/// confirmed, wired to the backend's compensating-event endpoint, honest
/// about what happened (money sentence only when a debt was reversed), and
/// leave no stale state behind.
class _Repo implements InventoryRepository {
  int fetches = 0;
  final List<int> reversed = [];
  Object? reverseError;
  int? eventId = 42;
  HouseholdObligationNotice? obligation = const HouseholdObligationNotice(
    amountEur: 1.25,
    creditorName: 'Max',
  );

  static const _skyr = InventoryItem(
    id: 1,
    workspaceId: 'ws-1',
    userId: 2,
    itemName: 'Skyr',
    category: '📦 Sonstiges',
    expirationDate: null,
    amount: 500,
    pricePerUnit: 0.005,
    icon: '📦',
    unit: 'g',
    source: 'manual',
    location: StorageLocation.fridge,
    isPreparedMeal: false,
    ownership: ItemOwnership(),
    priceKnowledge: FactKnowledge.known,
    storageKnowledge: FactKnowledge.known,
    mealPrepKnowledge: FactKnowledge.unknown,
  );

  @override
  Future<List<InventoryItem>> fetchInventory(
    String workspaceId, {
    String? ownerFilter,
  }) async {
    fetches++;
    return [_skyr];
  }

  @override
  Future<List<ExpiryRadarItem>> fetchExpiryRadar(
    String workspaceId, {
    int daysAhead = 2,
  }) async => const [];

  @override
  Future<ConsumeResult> consume(
    String workspaceId,
    int itemId,
    double amount,
  ) async =>
      ConsumeResult(item: _skyr, obligation: obligation, eventId: eventId);

  @override
  Future<ConsumptionReversalResult> reverseConsumption(
    String workspaceId,
    int eventId,
  ) async {
    final err = reverseError;
    if (err != null) throw err;
    reversed.add(eventId);
    return ConsumptionReversalResult(
      itemName: 'Skyr',
      restoredAmount: 500,
      unit: 'g',
      obligation:
          obligation == null
              ? null
              : const ReversedObligationNotice(
                amountEur: 1.25,
                debtorName: 'Julian',
                creditorName: 'Max',
              ),
      replayed: false,
    );
  }

  @override
  Future<DiscardResult> discard(
    String workspaceId,
    int itemId, {
    bool asWaste = true,
  }) async => throw UnimplementedError();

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
  }) async => throw UnimplementedError();

  @override
  Future<InventoryItem> updateItem(
    String workspaceId,
    int itemId,
    Map<String, dynamic> changes,
  ) async => throw UnimplementedError();

  @override
  Future<void> deleteItem(String workspaceId, int itemId) async {}

  @override
  Future<KitchenAuditExtractionResult> runKitchenAudit(
    String workspaceId,
    String transcript,
  ) async => throw UnimplementedError();
}

Future<_Repo> _pump(WidgetTester tester, {_Repo? repo}) async {
  final r = repo ?? _Repo();
  tester.view.physicalSize = const Size(900, 1800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        inventoryRepositoryProvider.overrideWithValue(r),
        activeWorkspaceIdProvider.overrideWithValue('ws-1'),
        activeUserIdProvider.overrideWithValue(1),
        householdSnapshotProvider.overrideWithValue(
          Household.soloFallback('ws-1', 1),
        ),
        todayRepositoryProvider.overrideWithValue(FakeTodayRepository()),
        availabilityControllerProvider.overrideWith(
          FakeAvailabilityController.new,
        ),
        // The other domains syncAllDomains refreshes fail fast on a refused
        // port and are swallowed by their own AsyncValue.guard.
        apiClientProvider.overrideWithValue(
          ApiClient(dio: Dio(BaseOptions(baseUrl: 'http://127.0.0.1:1'))),
        ),
      ],
      child: const MaterialApp(home: KitchenScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return r;
}

Future<void> _consumeSkyr(WidgetTester tester) async {
  await tester.tap(find.text('Verzehrt').first);
  await tester.pump();
  // The snackbar appears once consume (incl. the cross-domain refresh)
  // finishes and then slides in; it stays up 12 s, so never pumpAndSettle.
  // Wait until its text is actually on screen.
  final onScreen = tester.view.physicalSize.height;
  for (var i = 0; i < 80; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    final texts = find.textContaining('verzehrt');
    if (texts.evaluate().isNotEmpty &&
        tester.getCenter(texts.first).dy < onScreen) {
      break;
    }
  }
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  test('ConsumeResult keeps the event id; absence stays null', () {
    final base = {
      'id': 1,
      'user_id': 1,
      'item_name': 'Skyr',
      'amount': 250.0,
      'unit': 'g',
      'price_per_unit': 0.005,
    };
    expect(
      ConsumeResult.fromJson({...base, 'inventory_event_id': 42}).eventId,
      42,
    );
    expect(ConsumeResult.fromJson(base).eventId, isNull);
  });

  test('ConsumptionReversalResult parses the reversed debt only when sent', () {
    final withDebt = ConsumptionReversalResult.fromJson({
      'item_name': 'Skyr',
      'restored_amount': 250,
      'unit': 'g',
      'obligation_reversed': {
        'amount_eur': 1.25,
        'debtor_name': 'Julian',
        'creditor_name': 'Max',
      },
      'replayed': false,
    });
    expect(withDebt.obligation?.amountEur, 1.25);
    final without = ConsumptionReversalResult.fromJson({
      'item_name': 'Skyr',
      'restored_amount': 250,
      'unit': 'g',
      'obligation_reversed': null,
      'replayed': true,
    });
    expect(without.obligation, isNull);
    expect(without.replayed, isTrue);
  });

  test('reversalMessage states money only for a reversed debt', () {
    const debt = ReversedObligationNotice(
      amountEur: 1.25,
      debtorName: 'Julian',
      creditorName: 'Max',
    );
    expect(
      reversalMessage(
        const ConsumptionReversalResult(
          itemName: 'Skyr',
          restoredAmount: 250,
          unit: 'g',
          obligation: debt,
          replayed: false,
        ),
      ),
      'Skyr wiederhergestellt. Abrechnung von 1,25 € korrigiert.',
    );
    final noMoney = reversalMessage(
      const ConsumptionReversalResult(
        itemName: 'Skyr',
        restoredAmount: 250,
        unit: 'g',
        replayed: false,
      ),
    );
    expect(noMoney, 'Skyr wiederhergestellt.');
    expect(noMoney, isNot(contains('€')));
  });

  testWidgets('consume → "Rückgängig" → confirm → compensating call → '
      'refreshed state and an honest success message', (tester) async {
    final repo = await _pump(tester);
    final fetchesBefore = repo.fetches;

    await _consumeSkyr(tester);
    expect(find.textContaining('Du schuldest Max 1,25 €'), findsOneWidget);
    expect(find.text('Rückgängig'), findsOneWidget);

    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(find.text(reverseConsumptionConfirmTitle), findsOneWidget);
    expect(find.text(reverseConsumptionConfirmBody), findsOneWidget);
    expect(repo.reversed, isEmpty, reason: 'nothing happens before confirming');

    await tester.tap(
      find.widgetWithText(FilledButton, 'Verbrauch rückgängig machen'),
    );
    await tester.pumpAndSettle();

    expect(repo.reversed, [42]);
    expect(
      repo.fetches,
      greaterThan(fetchesBefore + 1),
      reason: 'inventory is re-fetched after the correction',
    );
    expect(
      find.text('Skyr wiederhergestellt. Abrechnung von 1,25 € korrigiert.'),
      findsOneWidget,
    );
  });

  testWidgets('cancelling the confirmation reverses nothing', (tester) async {
    final repo = await _pump(tester);
    await _consumeSkyr(tester);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(repo.reversed, isEmpty);
  });

  testWidgets('a 409 (e.g. already settled) shows the backend reason and '
      'still refreshes', (tester) async {
    final repo = await _pump(tester);
    repo.reverseError = const ApiException(
      message: 'Diese Abrechnung wurde bereits (teilweise) bezahlt.',
      statusCode: 409,
    );
    final before = repo.fetches;
    await _consumeSkyr(tester);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(FilledButton, 'Verbrauch rückgängig machen'),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Diese Abrechnung wurde bereits (teilweise) bezahlt.'),
      findsOneWidget,
    );
    expect(repo.reversed, isEmpty);
    expect(repo.fetches, greaterThan(before + 1));
  });

  testWidgets('a consumption without a debt offers the same correction and '
      'never mentions money', (tester) async {
    final repo = _Repo()..obligation = null;
    await _pump(tester, repo: repo);
    await _consumeSkyr(tester);
    expect(find.textContaining('schuldest'), findsNothing);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(FilledButton, 'Verbrauch rückgängig machen'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Skyr wiederhergestellt.'), findsOneWidget);
  });

  testWidgets('no event id from the backend means no dead button', (
    tester,
  ) async {
    final repo = _Repo()..eventId = null;
    await _pump(tester, repo: repo);
    await _consumeSkyr(tester);
    expect(find.text('Rückgängig'), findsNothing);
  });
}
