import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/calories/data/calories_repository.dart';
import 'package:savvy/features/calories/models/calories_models.dart';
import 'package:savvy/features/calories/widgets/ai_log_sheet.dart';
import 'package:savvy/features/today/data/today_repository.dart';

import 'calories_controller_test.dart' show FakeCaloriesRepository, FakeTodayRepository;
import 'support/fake_availability_controller.dart';
import 'support/fake_session_controller.dart';

/// POL-57 pre-beta pass — the AI food-logging sheet (`AiLogSheet`), opened
/// by both the mic and the chat icon on the Ernährung app bar. Mirrors
/// `KitchenAuditSheet`'s established shape (see `test/kitchen_audit_test.dart`)
/// with the one honest difference this endpoint has no local deterministic
/// fallback: an unavailable provider must render as exactly that, never a
/// guessed value, and the editable review card must never claim to be
/// anything but an estimate awaiting confirmation.
void main() {
  Widget buildTestApp(FakeCaloriesRepository caloriesRepo, FakeTodayRepository todayRepo) {
    return ProviderScope(
      overrides: [
        caloriesRepositoryProvider.overrideWithValue(caloriesRepo),
        todayRepositoryProvider.overrideWithValue(todayRepo),
        fakeSessionOverride,
        activeWorkspaceIdProvider.overrideWithValue('ws-ai-log-test'),
        activeUserIdProvider.overrideWithValue(1),
        availabilityControllerProvider.overrideWith(FakeAvailabilityController.new),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showAiLogSheet(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> openSheet(WidgetTester tester, FakeCaloriesRepository caloriesRepo,
      [FakeTodayRepository? todayRepo]) async {
    await tester.pumpWidget(buildTestApp(caloriesRepo, todayRepo ?? FakeTodayRepository()));
    // Let sessionControllerProvider resolve before interacting — mirrors
    // the AsyncNotifier-race note in calories_controller_test.dart.
    await tester.pump();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the honest title/copy', (tester) async {
    await openSheet(tester, FakeCaloriesRepository());

    expect(find.text('Mahlzeit loggen'), findsOneWidget);
    expect(find.text('Schätzung anfordern'), findsOneWidget);
  });

  testWidgets('a successful estimate pre-fills an editable review card '
      'labeled as an AI estimate', (tester) async {
    final repo = FakeCaloriesRepository()
      ..nextDraft = const NutritionLogDraftResult(
        description: '250g Skyr und eine Banane',
        kcal: 310,
        proteinG: 28,
        carbsG: 42,
        fatG: 2,
        status: 'ok',
        provider: 'openai',
        degraded: false,
        requestId: 'req-1',
      );
    await openSheet(tester, repo);

    await tester.enterText(find.byType(TextField).first, 'Skyr mit Banane zum Frühstück');
    await tester.tap(find.text('Schätzung anfordern'));
    await tester.pumpAndSettle();

    expect(find.text('KI-SCHÄTZUNG – BITTE KURZ PRÜFEN'), findsOneWidget);
    expect(find.text('250g Skyr und eine Banane'), findsOneWidget);
    expect(find.text('310'), findsOneWidget);
    expect(find.text('Loggen'), findsOneWidget);
  });

  testWidgets('confirming logs the (possibly edited) draft via the existing '
      'canonical log endpoint, never a second write path', (tester) async {
    final repo = FakeCaloriesRepository()
      ..nextDraft = const NutritionLogDraftResult(
        description: '250g Skyr',
        kcal: 130,
        proteinG: 20,
        carbsG: 8,
        fatG: 0.5,
        status: 'ok',
        provider: 'openai',
        degraded: false,
        requestId: 'req-2',
      );
    await openSheet(tester, repo);

    await tester.enterText(find.byType(TextField).first, '250g Skyr');
    await tester.tap(find.text('Schätzung anfordern'));
    await tester.pumpAndSettle();

    // Edit the AI's kcal estimate before confirming.
    final kcalField = find.widgetWithText(TextField, '130');
    await tester.enterText(kcalField, '140');
    // The sheet is scrollable; bring the confirm action into view first.
    await tester.ensureVisible(find.text('Loggen'));
    await tester.tap(find.text('Loggen'));
    await tester.pumpAndSettle();

    expect(repo.logCallCount, 1);
    expect(repo.logs.single.itemName, '250g Skyr');
    expect(repo.logs.single.calories, 140);
    expect(repo.logs.single.source, 'voice_audit');
    expect(repo.extractDraftCallCount, 1,
        reason: 'confirming must not re-run extraction');
  });

  testWidgets('an unavailable provider is reported honestly, never as a '
      'fabricated estimate', (tester) async {
    final repo = FakeCaloriesRepository()
      ..nextDraft = const NutritionLogDraftResult(
        status: 'unavailable',
        provider: 'unavailable',
        degraded: true,
        errorCode: 'ai_disabled',
        requestId: 'req-3',
      );
    await openSheet(tester, repo);

    await tester.enterText(find.byType(TextField).first, '250g Skyr');
    await tester.tap(find.text('Schätzung anfordern'));
    await tester.pumpAndSettle();

    expect(find.textContaining('nicht konfiguriert'), findsOneWidget);
    expect(find.text('Loggen'), findsNothing);
    expect(repo.logCallCount, 0);
  });

  testWidgets('a genuine "no food identified" result shows a calm retry '
      'prompt, not an error and not a fabricated draft', (tester) async {
    final repo = FakeCaloriesRepository()
      ..nextDraft = const NutritionLogDraftResult(
        status: 'ok',
        provider: 'openai',
        degraded: false,
        requestId: 'req-4',
      );
    await openSheet(tester, repo);

    await tester.enterText(find.byType(TextField).first, 'ich war im Park');
    await tester.tap(find.text('Schätzung anfordern'));
    await tester.pumpAndSettle();

    expect(find.text('Keine Mahlzeit erkannt. Versuche es mit konkreteren '
            'Mengen und Namen, z. B. „250g Skyr“.'),
        findsOneWidget);
    expect(find.text('Loggen'), findsNothing);
  });

  testWidgets('an ApiException during extraction renders its safe user '
      'message', (tester) async {
    final repo = FakeCaloriesRepository()
      ..failExtractWith = const ApiException(
          message: 'Ups, das hat nicht geklappt.', statusCode: 500);
    await openSheet(tester, repo);

    await tester.enterText(find.byType(TextField).first, '250g Skyr');
    await tester.tap(find.text('Schätzung anfordern'));
    await tester.pumpAndSettle();

    expect(find.text('Ups, das hat nicht geklappt.'), findsOneWidget);
  });
}
