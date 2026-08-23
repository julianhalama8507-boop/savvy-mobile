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
      'reason': 'Rezept: Bolognese',
      'price_per_unit': 0.0025,
      'checked': false,
      'required_amount': requiredAmount,
      'package_size': packageSize,
      'package_unit': packageUnit,
      'packages_to_buy': packagesToBuy,
      'procurement_mode': packageSize == null ? 'manual' : 'automatic',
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
