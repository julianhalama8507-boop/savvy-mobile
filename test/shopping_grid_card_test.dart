import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/shopping/models/shopping_models.dart';
import 'package:savvy/features/shopping/widgets/shopping_grid_card.dart';

/// SPEC-017A: the compact Shopping card must make package-rounding surplus
/// visible ("bleiben übrig") without ever implying an intentional reserve,
/// and only when a real package size makes buy quantity differ from actual
/// demand — see `shopping_grid_card.dart` and `ShoppingItem.packageSurplus`.
ShoppingItem _item({
  double requiredAmount = 400,
  double amount = 400,
  String unit = 'g',
  double? packageSize,
  String? packageUnit,
  int? packagesToBuy,
  double reserveRequiredAmount = 0.0,
  String reason = 'Rezept: Bolognese',
}) =>
    ShoppingItem.fromJson({
      'id': 1,
      'workspace_id': 'ws-1',
      'user_id': 1,
      'item_name': 'Nudeln',
      'category': '🍞 Vorrat',
      'amount': amount,
      'unit': unit,
      'est_price': 1.0,
      'reason': reason,
      'price_per_unit': 0.0025,
      'checked': false,
      'required_amount': requiredAmount,
      'package_size': packageSize,
      'package_unit': packageUnit,
      'packages_to_buy': packagesToBuy,
      'procurement_mode': packageSize == null ? 'manual' : 'automatic',
      'reserve_required_amount': reserveRequiredAmount,
    });

Future<void> _pump(
  WidgetTester tester,
  ShoppingItem item, {
  ValueChanged<bool>? onToggle,
  VoidCallback? onPurchase,
  VoidCallback? onEdit,
  VoidCallback? onDelete,
}) =>
    tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShoppingGridCard(
            item: item,
            household: Household.soloFallback('ws-1', 1),
            onToggle: onToggle ?? (_) {},
            onPurchase: onPurchase ?? () {},
            onEdit: onEdit ?? () {},
            onDelete: onDelete ?? () {},
          ),
        ),
      ),
    );

void main() {
  testWidgets('known package with positive surplus shows needed, buy and leftover',
      (tester) async {
    await _pump(
      tester,
      _item(
        requiredAmount: 400,
        amount: 500,
        packageSize: 500,
        packageUnit: 'g',
        packagesToBuy: 1,
      ),
    );

    expect(find.textContaining('Benötigt 400 g'), findsOneWidget);
    expect(find.textContaining('Kaufen 500 g'), findsOneWidget);
    expect(find.text('100 g bleiben übrig'), findsOneWidget);
  });

  testWidgets('exact package match shows needed/buy but no zero-leftover copy',
      (tester) async {
    await _pump(
      tester,
      _item(
        requiredAmount: 500,
        amount: 500,
        packageSize: 500,
        packageUnit: 'g',
        packagesToBuy: 1,
      ),
    );

    expect(find.textContaining('Benötigt 500 g'), findsOneWidget);
    expect(find.textContaining('Kaufen 500 g'), findsOneWidget);
    expect(find.textContaining('bleiben übrig'), findsNothing);
  });

  testWidgets('no known package size shows the plain quantity, no leftover text',
      (tester) async {
    await _pump(tester, _item(requiredAmount: 400, amount: 400));

    expect(find.textContaining('400 g'), findsOneWidget);
    expect(find.textContaining('Benötigt'), findsNothing);
    expect(find.textContaining('bleiben übrig'), findsNothing);
  });

  testWidgets('multi-package purchase shows the real leftover amount',
      (tester) async {
    await _pump(
      tester,
      _item(
        requiredAmount: 750,
        amount: 1000,
        packageSize: 500,
        packageUnit: 'g',
        packagesToBuy: 2,
      ),
    );

    expect(find.textContaining('Benötigt 750 g'), findsOneWidget);
    expect(find.textContaining('Kaufen 1000 g'), findsOneWidget);
    expect(find.text('250 g bleiben übrig'), findsOneWidget);
  });

  testWidgets('SPEC-017B: reserve contribution shows Pläne/Mindestbestand split, no bare bleiben-übrig line',
      (tester) async {
    // Backend Case B: required 400, reserve GAP 300 (persisted verbatim,
    // never the package-surplus-reduced "extra procurement" figure — see
    // procurement.compute_reserve_extra_procurement's docstring), package
    // 500g -> buy 1000g, incidental surplus 1000-400-300=300.
    await _pump(
      tester,
      _item(
        requiredAmount: 400,
        amount: 1000,
        packageSize: 500,
        packageUnit: 'g',
        packagesToBuy: 2,
        reserveRequiredAmount: 300,
      ),
    );

    expect(find.textContaining('Pläne 400 g'), findsOneWidget);
    expect(find.textContaining('Mindestbestand +300 g'), findsOneWidget);
    expect(find.textContaining('Kaufen 1000 g'), findsOneWidget);
    expect(find.textContaining('300 g bleiben durch Packungsgröße übrig'), findsOneWidget);
    // The old, un-qualified SPEC-017A copy must never appear once reserve
    // contributes — it would misrepresent 300g of intentional reserve as
    // accidental leftover.
    expect(find.text('600 g bleiben übrig'), findsNothing);
  });

  testWidgets('SPEC-017B: reserve contribution with no incidental surplus shows only Kaufen',
      (tester) async {
    // required 400, reserve_required 100, package 500g -> buy 500g exactly,
    // no incidental surplus left over at all.
    await _pump(
      tester,
      _item(
        requiredAmount: 400,
        amount: 500,
        packageSize: 500,
        packageUnit: 'g',
        packagesToBuy: 1,
        reserveRequiredAmount: 100,
      ),
    );

    expect(find.textContaining('Pläne 400 g'), findsOneWidget);
    expect(find.textContaining('Mindestbestand +100 g'), findsOneWidget);
    expect(find.text('Kaufen 500 g'), findsOneWidget);
    expect(find.textContaining('bleiben'), findsNothing);
  });

  group('POL-57 P2B: source badge ("why is this on my list?")', () {
    testWidgets('a plan-derived item shows a PLAN badge', (tester) async {
      await _pump(tester, _item(reason: 'Rezept: Bolognese'));

      expect(find.text('PLAN'), findsOneWidget);
      expect(find.text('VORRAT'), findsNothing);
      expect(find.text('MANUELL'), findsNothing);
    });

    testWidgets('a reserve-only item shows a VORRAT badge', (tester) async {
      await _pump(
        tester,
        _item(reason: 'Mindestbestand', reserveRequiredAmount: 200),
      );

      expect(find.text('VORRAT'), findsOneWidget);
      expect(find.text('PLAN'), findsNothing);
      expect(find.text('MANUELL'), findsNothing);
    });

    testWidgets('a plain manual item shows a MANUELL badge', (tester) async {
      await _pump(tester, _item(reason: 'manual'));

      expect(find.text('MANUELL'), findsOneWidget);
      expect(find.text('PLAN'), findsNothing);
      expect(find.text('VORRAT'), findsNothing);
    });

    testWidgets('a plan item that also carries a reserve contribution shows PLAN, not VORRAT',
        (tester) async {
      // Mirrors the mixed "Pläne … · Mindestbestand +…" case — the plan
      // badge is the more actionable fact (see ShoppingItem.source's doc
      // comment).
      await _pump(
        tester,
        _item(
          reason: 'Rezept: Bolognese',
          requiredAmount: 400,
          amount: 700,
          reserveRequiredAmount: 300,
        ),
      );

      expect(find.text('PLAN'), findsOneWidget);
      expect(find.text('VORRAT'), findsNothing);
    });

    testWidgets('a checked-off item shows no source badge at all', (tester) async {
      await _pump(
        tester,
        ShoppingItem.fromJson({
          'id': 1,
          'workspace_id': 'ws-1',
          'user_id': 1,
          'item_name': 'Nudeln',
          'category': '🍞 Vorrat',
          'amount': 400,
          'unit': 'g',
          'est_price': 1.0,
          'reason': 'Rezept: Bolognese',
          'price_per_unit': 0.0025,
          'checked': true,
          'required_amount': 400,
        }),
      );

      expect(find.text('PLAN'), findsNothing);
      expect(find.text('VORRAT'), findsNothing);
      expect(find.text('MANUELL'), findsNothing);
    });
  });

  testWidgets('purchase, edit and toggle callbacks remain wired', (tester) async {
    var toggled = false;
    var purchased = false;
    var edited = false;

    await _pump(
      tester,
      _item(
        requiredAmount: 400,
        amount: 500,
        packageSize: 500,
        packageUnit: 'g',
        packagesToBuy: 1,
      ),
      onToggle: (_) => toggled = true,
      onPurchase: () => purchased = true,
      onEdit: () => edited = true,
    );

    await tester.tap(find.byIcon(Icons.circle_outlined));
    await tester.tap(find.widgetWithText(FilledButton, 'Gekauft'));
    await tester.tap(find.text('Nudeln'));
    await tester.pumpAndSettle();

    expect(toggled, isTrue);
    expect(purchased, isTrue);
    expect(edited, isTrue);
  });
}
