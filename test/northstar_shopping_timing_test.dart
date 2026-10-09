import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/shopping/data/northstar_shopping_repository.dart';
import 'package:savvy/features/shopping/models/northstar_shopping_models.dart';
import 'package:savvy/features/shopping/northstar_shopping_screen.dart';

import 'support/northstar_fixtures.dart';

Future<void> _pump(
  WidgetTester tester,
  FakeNorthstarRepository repo, {
  Size size = const Size(390, 800),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        northstarShoppingRepositoryProvider.overrideWithValue(repo),
        activeWorkspaceIdProvider.overrideWithValue('ws-1'),
      ],
      child: MaterialApp(
        builder:
            (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
        home: const NorthstarShoppingScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

FakeNorthstarRepository _repo(
  Map<String, dynamic>? timing, {
  bool withItems = true,
}) {
  return FakeNorthstarRepository()
    ..onFetch =
        (scope) async => projectionJson(
          scope: scope.wire,
          timing: timing,
          items:
              withItems
                  ? [
                    projectionItemJson(
                      key: 'reis:g',
                      name: 'Reis',
                      urgency: 'today',
                    ),
                  ]
                  : const [],
        );
}

void main() {
  group('NorthstarShoppingTiming model', () {
    test('parses a due-window recommendation', () {
      final t = NorthstarShoppingTiming.fromJson({
        'recommended_date': '2026-10-06',
        'basis': 'due_window',
        'store_availability': 'unknown',
        'perishability': 'not_considered',
      });
      expect(t.hasRecommendation, isTrue);
      expect(t.storeAvailability, 'unknown');
    });

    test('none basis has no recommendation', () {
      final t = NorthstarShoppingTiming.fromJson({
        'recommended_date': null,
        'basis': 'none',
        'store_availability': 'unknown',
      });
      expect(t.hasRecommendation, isFalse);
    });

    test('rejects an unknown availability instead of guessing', () {
      expect(
        () => NorthstarShoppingTiming.fromJson({
          'recommended_date': '2026-10-06',
          'basis': 'due_window',
          'store_availability': 'maybe',
        }),
        throwsFormatException,
      );
    });

    test('projection without shopping_timing keeps timing null', () {
      final p = NorthstarShoppingProjection.fromJson(projectionJson());
      expect(p.timing, isNull);
    });
  });

  testWidgets(
    'shows the recommended day and says opening hours were not checked',
    (tester) async {
      await _pump(
        tester,
        _repo({
          'recommended_date': '2026-10-06',
          'basis': 'due_window',
          'store_availability': 'unknown',
          'perishability': 'not_considered',
        }),
      );
      expect(find.byKey(const Key('shopping-timing')), findsOneWidget);
      expect(find.textContaining('Di, 6.10.'), findsOneWidget);
      expect(
        find.textContaining('Öffnungszeiten nicht geprüft'),
        findsOneWidget,
      );
    },
  );

  testWidgets('overdue need says shop today', (tester) async {
    await _pump(
      tester,
      _repo({
        'recommended_date': '2026-10-04',
        'basis': 'overdue_today',
        'store_availability': 'unknown',
        'perishability': 'not_considered',
      }),
    );
    expect(find.textContaining('Heute einkaufen'), findsOneWidget);
  });

  testWidgets(
    'no recommendation, missing timing or empty list shows no timing line',
    (tester) async {
      await _pump(
        tester,
        _repo({
          'recommended_date': null,
          'basis': 'none',
          'store_availability': 'unknown',
        }),
      );
      expect(find.byKey(const Key('shopping-timing')), findsNothing);

      await _pump(tester, _repo(null));
      expect(find.byKey(const Key('shopping-timing')), findsNothing);

      await _pump(
        tester,
        _repo({
          'recommended_date': '2026-10-06',
          'basis': 'due_window',
          'store_availability': 'unknown',
        }, withItems: false),
      );
      expect(find.byKey(const Key('shopping-timing')), findsNothing);
    },
  );

  testWidgets(
    'the old header receipt/capture action is gone (global capture owns it)',
    (tester) async {
      await _pump(tester, _repo(null));
      expect(find.byKey(const Key('shopping-capture')), findsNothing);
      expect(find.byIcon(Icons.document_scanner_outlined), findsNothing);
      expect(find.byTooltip('Einkauf erfassen'), findsNothing);
    },
  );

  for (final scale in [1.0, 2.0]) {
    testWidgets('timing line lays out at 320x568 with text scale $scale', (
      tester,
    ) async {
      await _pump(
        tester,
        _repo({
          'recommended_date': '2026-10-06',
          'basis': 'due_window',
          'store_availability': 'unknown',
        }),
        size: const Size(320, 568),
        textScale: scale,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
