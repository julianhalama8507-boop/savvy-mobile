import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/calories/data/calories_repository.dart';
import 'package:savvy/features/calories/models/calories_models.dart';
import 'package:savvy/features/capture/capture_zone.dart';
import 'package:savvy/features/capture/voice_command_controller.dart';
import 'package:savvy/features/today/data/today_repository.dart';

import 'calories_controller_test.dart'
    show FakeCaloriesRepository, FakeTodayRepository;
import 'support/fake_availability_controller.dart';
import 'support/fake_session_controller.dart';

/// Voice mixed command: the foods of ONE recording are confirmed one sheet at
/// a time. Each confirmation writes only its own entry; a failed estimate (even
/// after the single automatic retry) leaves that food open and reviewable.
NutritionLogDraftResult _draft(String name, double kcal) =>
    NutritionLogDraftResult(
      description: name,
      kcal: kcal,
      proteinG: 10,
      carbsG: 15,
      fatG: 3,
      status: 'ok',
      provider: 'openai',
      degraded: false,
      requestId: 'r',
    );

ApiException _debounced() => const ApiException(
  message: 'Zu schnell hintereinander',
  statusCode: 429,
  detail: {'code': 'ai_debounced', 'retry_after': 0.2},
);

const _foods = [
  PendingFood(
    label: '250 g Skyr',
    transcript: '250 g Skyr',
    clientKey: 'batch-1:food:0',
    mealSlot: 'breakfast',
  ),
  PendingFood(
    label: '1 Banane',
    transcript: '1 Banane',
    clientKey: 'batch-1:food:1',
    mealSlot: 'breakfast',
  ),
];

void main() {
  late List<PendingFood> result;

  Future<FakeCaloriesRepository> pump(
    WidgetTester tester,
    FakeCaloriesRepository repo,
  ) async {
    result = const [];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          caloriesRepositoryProvider.overrideWithValue(repo),
          todayRepositoryProvider.overrideWithValue(FakeTodayRepository()),
          fakeSessionOverride,
          activeWorkspaceIdProvider.overrideWithValue('ws-queue'),
          activeUserIdProvider.overrideWithValue(1),
          availabilityControllerProvider.overrideWith(
            FakeAvailabilityController.new,
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder:
                  (context) => Column(
                    children: [
                      ElevatedButton(
                        onPressed: () async {
                          result = await runFoodConfirmationQueue(
                            context,
                            _pending,
                          );
                        },
                        child: const Text('open'),
                      ),
                    ],
                  ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return repo;
  }

  testWidgets('both sheets in a row save two entries, once each', (
    tester,
  ) async {
    _pending = _foods;
    final repo =
        FakeCaloriesRepository()
          ..extractScript.addAll([
            _draft('250 g Skyr', 130),
            _draft('1 Banane', 130),
          ]);
    await pump(tester, repo);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Loggen'));
    await tester.tap(find.text('Loggen'));
    await tester.pumpAndSettle();
    expect(repo.logRequests, hasLength(1));
    expect(repo.logRequests.first.clientKey, 'batch-1:food:0');
    expect(repo.logRequests.first.mealSlot, 'breakfast');

    // the second sheet is already open
    await tester.ensureVisible(find.text('Loggen'));
    await tester.tap(find.text('Loggen'));
    await tester.pumpAndSettle();
    expect(repo.logRequests, hasLength(2));
    expect(repo.logRequests.last.clientKey, 'batch-1:food:1');
    expect(result, isEmpty);
    expect(repo.extractDraftCallCount, 2);
  });

  testWidgets(
    'a second 429 after the single retry leaves the food open and re-checkable',
    (tester) async {
      _pending = _foods;
      final repo =
          FakeCaloriesRepository()
            ..extractScript.addAll([
              _draft('250 g Skyr', 130),
              _debounced(), // first attempt of the Banane
              _debounced(), // the ONE automatic retry
            ]);
      await pump(tester, repo);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Loggen'));
      await tester.tap(find.text('Loggen'));
      await tester.pumpAndSettle();
      expect(repo.logRequests, hasLength(1));

      // 429 twice: exactly two estimate calls for the Banane, nothing written
      expect(repo.extractDraftCallCount, 3);
      expect(find.text('Loggen'), findsNothing);
      await tester.tapAt(const Offset(10, 10)); // close the sheet
      await tester.pumpAndSettle();

      expect(result.map((f) => f.label), ['1 Banane']);
      expect(repo.logRequests, hasLength(1), reason: 'Skyr is not repeated');

      // review again with the SAME key: the estimate works now
      repo.extractScript.add(_draft('1 Banane', 130));
      _pending = result;
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Loggen'));
      await tester.tap(find.text('Loggen'));
      await tester.pumpAndSettle();

      expect(repo.logRequests, hasLength(2));
      expect(repo.logRequests.map((r) => r.clientKey), [
        'batch-1:food:0',
        'batch-1:food:1',
      ], reason: 'each food saved exactly once, with its own stable key');
      expect(result, isEmpty);
    },
  );

  testWidgets('cancelling the first sheet keeps BOTH foods open', (
    tester,
  ) async {
    _pending = _foods;
    final repo =
        FakeCaloriesRepository()..extractScript.add(_draft('250 g Skyr', 130));
    await pump(tester, repo);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(result, hasLength(2));
    expect(repo.logRequests, isEmpty);
  });
}

List<PendingFood> _pending = const [];
