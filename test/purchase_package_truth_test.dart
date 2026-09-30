import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/household/models/household_models.dart';
import 'package:savvy/features/household/state/household_controller.dart';
import 'package:savvy/features/purchases/models/purchase_draft.dart';
import 'package:savvy/features/purchases/widgets/purchase_line_edit_sheet.dart';

/// Purchase count vs. physical package size: never guessed, never a compound
/// unit, total derived only from a confirmed count × size.
Map<String, dynamic> _candidateJson({
  Object? quantity,
  String? unit,
  Object? count,
  Object? size,
  String? sizeUnit,
}) => {
  'raw_text': 'Skyr 500g',
  'item_name': 'Skyr',
  'quantity': quantity,
  'unit': unit,
  'line_total': 1.49,
  'kind': 'product',
  'confidence': 'high',
  'package_count': count,
  'package_size_amount': size,
  'package_size_unit': sizeUnit,
};

void main() {
  group('receipt candidate → draft line', () {
    test('1 × 500 g is a ready line with a 500 g total', () {
      final line = ReceiptDraftLineCandidate.fromJson(
        _candidateJson(count: 1, size: 500, sizeUnit: 'g'),
      ).toDraftLine('l1');
      expect(line.packageCount, 1);
      expect(line.packageSizeAmount, 500);
      expect(line.unit, 'g');
      expect(line.amount, 500);
      expect(line.needsReview, isFalse);
    });

    test('2 × 500 g totals 1000 g', () {
      final line = ReceiptDraftLineCandidate.fromJson(
        _candidateJson(count: 2, size: 500, sizeUnit: 'g'),
      ).toDraftLine('l1');
      expect(line.amount, 1000);
      expect(line.unit, 'g');
    });

    test('a size without a count is never assumed to be 1 — needs review', () {
      final line = ReceiptDraftLineCandidate.fromJson(
        _candidateJson(size: 500, sizeUnit: 'g'),
      ).toDraftLine('l1');
      expect(line.packageCount, isNull);
      expect(line.amount, isNull);
      expect(line.needsReview, isTrue);
      expect(line.isReadyToConfirm, isFalse);
    });

    test('a plain quantity carries no package fields', () {
      final line = ReceiptDraftLineCandidate.fromJson(
        _candidateJson(quantity: 3, unit: 'Stk'),
      ).toDraftLine('l1');
      expect(line.hasPackageSize, isFalse);
      expect(line.amount, 3);
      expect(line.unit, 'Stk');
      expect(line.toConfirmedLineJson().containsKey('package_count'), isFalse);
    });
  });

  group('confirm payload', () {
    test('confirmed package sends the complete triple, no compound unit', () {
      final json =
          ReceiptDraftLineCandidate.fromJson(
            _candidateJson(count: 2, size: 500, sizeUnit: 'g'),
          ).toDraftLine('l1').toConfirmedLineJson();
      expect(json['amount'], 1000);
      expect(json['unit'], 'g');
      expect(json['package_count'], 2);
      expect(json['package_size_amount'], 500);
      expect(json['package_size_unit'], 'g');
      expect(RegExp(r'\d').hasMatch(json['unit'] as String), isFalse);
    });

    test('an unconfirmed count never leaks a partial triple', () {
      final line = ReceiptDraftLineCandidate.fromJson(
        _candidateJson(size: 500, sizeUnit: 'g'),
      ).toDraftLine('l1');
      expect(line.needsReview, isTrue);
      // Even if serialised defensively, no package key may appear.
      expect(
        line.toConfirmedLineJson().containsKey('package_size_amount'),
        isFalse,
      );
    });

    test('totalFromPackages is null until the count is known', () {
      expect(PurchaseDraftLine.totalFromPackages(null, 500), isNull);
      expect(PurchaseDraftLine.totalFromPackages(6, 1.5), 9);
    });
  });

  testWidgets('edit sheet: package mode requires a count before saving', (
    tester,
  ) async {
    final line = ReceiptDraftLineCandidate.fromJson(
      _candidateJson(size: 500, sizeUnit: 'g'),
    ).toDraftLine('l1');
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeUserIdProvider.overrideWithValue(1),
          activeWorkspaceIdProvider.overrideWithValue('ws-1'),
          householdSnapshotProvider.overrideWithValue(
            Household.soloFallback('ws-1', 1),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder:
                  (context) => TextButton(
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

    expect(find.text('Anzahl fehlt'), findsWidgets);

    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(
      find.text('Bitte die Anzahl der Packungen eingeben.'),
      findsOneWidget,
    );
  });
}
