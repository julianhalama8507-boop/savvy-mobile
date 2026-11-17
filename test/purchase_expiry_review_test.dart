import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/household/state/household_controller.dart';
import 'package:savvy/features/purchases/models/purchase_draft.dart';
import 'package:savvy/features/purchases/state/purchase_draft_controller.dart';
import 'package:savvy/features/purchases/widgets/purchase_line_edit_sheet.dart';

/// The estimated expiry is relative to "today" on purpose: the edit sheet's
/// date picker only accepts dates from `now - 30 days` on, so a fixed calendar
/// date turns this suite red as soon as it ages past that window.
final DateTime _estimatedExpiry = (() {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day).add(const Duration(days: 10));
})();

String _estimatedExpiryLabel() =>
    'ca. ${_estimatedExpiry.day.toString().padLeft(2, '0')}.'
    '${_estimatedExpiry.month.toString().padLeft(2, '0')}. · geschätzt';

/// Expiry in the receipt review: an estimate is always labelled as one, is
/// editable/clearable, and any edit turns it into a user-confirmed date.
PurchaseDraftLine _estimatedLine() => PurchaseDraftLine(
      id: 'l1',
      source: PurchaseLineSource.receipt,
      receiptLabel: 'ERBSENPROTEIN',
      itemName: 'Vly Joghurt',
      amount: 1,
      unit: 'Stk',
      expirationDate: _estimatedExpiry,
      expirationIsEstimate: true,
    );

Future<ProviderContainer> _open(WidgetTester tester, PurchaseDraftLine line) async {
  tester.view.physicalSize = const Size(900, 2200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(overrides: [
    activeUserIdProvider.overrideWithValue(1),
    activeWorkspaceIdProvider.overrideWithValue('ws-1'),
    householdSnapshotProvider.overrideWithValue(Household.soloFallback('ws-1', 1)),
  ]);
  addTearDown(container.dispose);
  // keeps the auto-dispose draft controller alive, like the real screen
  container.listen(purchaseDraftControllerProvider, (_, _) {});
  container.read(purchaseDraftControllerProvider.notifier).updateLine('none', (l) => l);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showEditLineSheet(context, line),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('an estimated expiry is shown as ca. … geschätzt', (tester) async {
    await _open(tester, _estimatedLine());
    expect(find.text(_estimatedExpiryLabel()), findsOneWidget);
    expect(find.text('Ändern'), findsOneWidget);
    expect(find.text('Entfernen'), findsOneWidget);
  });

  testWidgets('clearing the estimate leaves the expiry unknown', (tester) async {
    await _open(tester, _estimatedLine());
    await tester.tap(find.text('Entfernen'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('expiry-label'))).data,
      'Unbekannt',
    );
    expect(find.text('Datum angeben'), findsOneWidget);
  });

  testWidgets('picking a date makes it a confirmed (not estimated) expiry', (tester) async {
    await _open(tester, _estimatedLine());
    await tester.tap(find.text('Ändern'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    final label = tester.widget<Text>(find.byKey(const ValueKey('expiry-label'))).data!;
    expect(label.contains('geschätzt'), isFalse);
    expect(label.startsWith('ca.'), isFalse);
  });

  testWidgets('a line without any suggestion shows unknown, never a date', (tester) async {
    await _open(
      tester,
      const PurchaseDraftLine(
        id: 'l2',
        source: PurchaseLineSource.receipt,
        itemName: 'Mystery',
        amount: 1,
        unit: 'Stk',
      ),
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('expiry-label'))).data,
      'Unbekannt',
    );
  });
}
