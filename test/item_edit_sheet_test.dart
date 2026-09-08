import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/kitchen/models/inventory_edit_draft.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';
import 'package:savvy/features/kitchen/widgets/item_edit_sheet.dart';

/// SPEC-022A.3 mandatory scenarios 37-38 (widget-level): the edit sheet
/// itself must never pre-select/pre-fill a compatibility placeholder as if
/// it were an already-confirmed value.
void main() {
  InventoryItem item({
    required Object? priceKnown,
    required Object? storageKnown,
    required Object? mealPrepKnown,
    double pricePerUnit = 0.0,
    StorageLocation location = StorageLocation.fridge,
    bool isMealPrep = false,
  }) =>
      InventoryItem.fromJson({
        'id': 1,
        'workspace_id': 'ws-1',
        'user_id': 1,
        'item_name': 'Milch',
        'category': '🥛 Kühlregal',
        'expiration_date': null,
        'amount': 1.0,
        'price_per_unit': pricePerUnit,
        'icon': '🥛',
        'unit': 'L',
        'source': 'manual',
        'storage_location': location.apiValue,
        'is_meal_prep': isMealPrep,
        'owner_id': null,
        'owner_name': null,
        'visibility_tag': 'household',
        'price_per_unit_known': priceKnown,
        'storage_location_known': storageKnown,
        'meal_prep_status_known': mealPrepKnown,
      });

  Future<InventoryItemEditDraft?>? resultFuture;

  Widget buildTestApp(InventoryItem item) => ProviderScope(
        overrides: [
          activeWorkspaceIdProvider.overrideWithValue('ws-1'),
          activeUserIdProvider.overrideWithValue(1),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () =>
                    resultFuture = showItemEditSheet(context, item),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

  setUp(() => resultFuture = null);

  testWidgets(
      '(37) unknown storage: no ChoiceChip starts selected, and an '
      'untouched save omits location from the draft', (tester) async {
    final target = item(
        priceKnown: false, storageKnown: false, mealPrepKnown: false);
    await tester.pumpWidget(buildTestApp(target));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final chips = tester.widgetList<ChoiceChip>(find.byType(ChoiceChip));
    expect(chips, isNotEmpty);
    expect(chips.every((c) => c.selected == false), isTrue,
        reason:
            'no compatibility placeholder location may appear pre-selected');

    // The sheet's content can exceed the default 800x600 test viewport, so
    // "Speichern" may render below the visible area -- scroll it into view
    // before tapping (a plain tap() would otherwise hit-test outside the
    // render tree and silently never register, hanging the test).
    await tester.ensureVisible(find.text('Speichern'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();

    final draft = await resultFuture!;
    expect(draft, isNotNull);
    expect(draft!.location, isNull);
  });

  testWidgets(
      '(38) unknown meal-prep: the tri-state control starts on "Nicht '
      'angegeben", and an untouched save omits isPreparedMeal', (tester) async {
    final target = item(
        priceKnown: false, storageKnown: false, mealPrepKnown: false);
    await tester.pumpWidget(buildTestApp(target));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Nicht angegeben'), findsOneWidget);

    final segmented = tester.widget<SegmentedButton<bool?>>(
        find.byType(SegmentedButton<bool?>));
    expect(segmented.selected, {null});

    // The sheet's content can exceed the default 800x600 test viewport, so
    // "Speichern" may render below the visible area -- scroll it into view
    // before tapping (a plain tap() would otherwise hit-test outside the
    // render tree and silently never register, hanging the test).
    await tester.ensureVisible(find.text('Speichern'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();

    final draft = await resultFuture!;
    expect(draft!.isPreparedMeal, isNull);
  });

  testWidgets('unknown price: the price field starts empty, never shows a '
      'compatibility 0.00', (tester) async {
    final target = item(
        priceKnown: false, storageKnown: false, mealPrepKnown: false,
        pricePerUnit: 0.0);
    await tester.pumpWidget(buildTestApp(target));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final priceField = tester.widget<TextField>(
      find.byWidgetPredicate((w) =>
          w is TextField &&
          (w.decoration?.labelText ?? '').startsWith('Preis pro Einheit')),
    );
    expect(priceField.controller!.text, isEmpty);
  });

  testWidgets('known values are prefilled and an untouched save sends no '
      'epistemic fields at all', (tester) async {
    final target = item(
      priceKnown: true,
      storageKnown: true,
      mealPrepKnown: true,
      pricePerUnit: 2.49,
      location: StorageLocation.freezer,
      isMealPrep: true,
    );
    await tester.pumpWidget(buildTestApp(target));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final priceField = tester.widget<TextField>(
      find.byWidgetPredicate((w) =>
          w is TextField &&
          (w.decoration?.labelText ?? '').startsWith('Preis pro Einheit')),
    );
    expect(priceField.controller!.text, '2.49');

    // The sheet's content can exceed the default 800x600 test viewport, so
    // "Speichern" may render below the visible area -- scroll it into view
    // before tapping (a plain tap() would otherwise hit-test outside the
    // render tree and silently never register, hanging the test).
    await tester.ensureVisible(find.text('Speichern'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();

    final draft = await resultFuture!;
    final json = draft!.toRequestJson();
    expect(json.containsKey('price_per_unit'), isFalse);
    expect(json.containsKey('storage_location'), isFalse);
    expect(json.containsKey('is_meal_prep'), isFalse);
  });

  testWidgets(
      '(5) the price field helper text never claims a Budget/Finance '
      'booking', (tester) async {
    final knownItem = item(
        priceKnown: true, storageKnown: true, mealPrepKnown: true,
        pricePerUnit: 1.99);
    await tester.pumpWidget(buildTestApp(knownItem));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Budget'), findsNothing);
    expect(find.textContaining('Finanzen'), findsNothing);
    expect(find.textContaining('gebucht'), findsNothing);
    expect(find.text('Wird für den Vorratswert verwendet'), findsOneWidget);
  });

  testWidgets('a name-only edit on an unknown item never touches epistemic '
      'fields end to end through the real widget', (tester) async {
    final target = item(
        priceKnown: false, storageKnown: false, mealPrepKnown: false);
    await tester.pumpWidget(buildTestApp(target));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Frischmilch');
    // The sheet's content can exceed the default 800x600 test viewport, so
    // "Speichern" may render below the visible area -- scroll it into view
    // before tapping (a plain tap() would otherwise hit-test outside the
    // render tree and silently never register, hanging the test).
    await tester.ensureVisible(find.text('Speichern'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();

    final draft = await resultFuture!;
    final json = draft!.toRequestJson();
    expect(json['item_name'], 'Frischmilch');
    expect(json.containsKey('price_per_unit'), isFalse);
    expect(json.containsKey('storage_location'), isFalse);
    expect(json.containsKey('is_meal_prep'), isFalse);
  });
}
