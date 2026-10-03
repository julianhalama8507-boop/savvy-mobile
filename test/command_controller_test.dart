import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/commands/data/command_repository.dart';
import 'package:savvy/features/commands/models/command_models.dart';
import 'package:savvy/features/commands/state/command_controller.dart';
import 'package:savvy/features/today/models/today_models.dart';
import 'package:savvy/features/today/state/today_controller.dart';

import 'support/northstar_fixtures.dart';

Future<void> _settle() => Future<void>.delayed(Duration.zero);

Map<String, dynamic> _todayJson({String? mealId}) => {
  'workspace_id': 'ws-1',
  'date': '2026-10-03',
  'day_state': 'IN_PROGRESS',
  'recommendation': {
    'plan_id': null,
    'slot': null,
    'recipe': null,
    'reason': null,
  },
  'next_best_action': null,
  'tiles': <dynamic>[],
  'macros': {
    'total': 0.0,
    'goal': 2000,
    'remaining': 2000.0,
    'pct': 0.0,
    'over': false,
    'carbs': 0.0,
    'protein': 0.0,
    'fat': 0.0,
    'carbs_goal': 200,
    'protein_goal': 150,
    'fat_goal': 67,
  },
  'plan': <dynamic>[],
  if (mealId != null)
    'planned_focus': {
      'meal_id': mealId,
      'recipe_id': null,
      'name': 'Bolognese',
      'slot': 'dinner',
      'servings': 2,
      'overdue': false,
      'missing_ingredient_names': <dynamic>[],
      'other_pending_count': 0,
    },
};

class _TodayWithFocus extends TodayController {
  _TodayWithFocus(this.mealId);
  final String? mealId;
  int refreshes = 0;

  @override
  Future<TodayResponse> build() async =>
      TodayResponse.fromJson(_todayJson(mealId: mealId));

  @override
  Future<void> refresh() async {
    refreshes++;
  }
}

void main() {
  late FakeCommandRepository repo;
  late ProviderContainer container;
  _TodayWithFocus? today;

  CommandController notifier() =>
      container.read(commandControllerProvider.notifier);
  CommandState state() => container.read(commandControllerProvider);

  Future<void> boot({String? mealId}) async {
    today = _TodayWithFocus(mealId);
    container = ProviderContainer(
      overrides: [
        commandRepositoryProvider.overrideWithValue(repo),
        activeWorkspaceIdProvider.overrideWithValue('ws-1'),
        todayControllerProvider.overrideWith(() => today!),
      ],
    );
    addTearDown(container.dispose);
    container.listen(commandControllerProvider, (_, _) {});
    container.listen(commandContextProvider, (_, _) {});
    container.listen(todayControllerProvider, (_, _) {});
    await _settle();
  }

  setUp(() => repo = FakeCommandRepository());

  group('models', () {
    test('extraction rejects unknown enum values', () {
      expect(
        () => CommandIntentExtractionResult.fromJson(
          extractionJson(status: 'mystery'),
        ),
        throwsFormatException,
      );
      expect(
        () => CommandIntentExtractionResult.fromJson(
          extractionJson(intentType: 'fly_to_moon'),
        ),
        throwsFormatException,
      );
      expect(
        () => CommandIntentExtractionResult.fromJson(
          extractionJson(nextAction: 'explode'),
        ),
        throwsFormatException,
      );
    });

    test('unavailable extraction has no intent and no preparation', () {
      final r = CommandIntentExtractionResult.fromJson({
        'status': 'unavailable',
        'intent': null,
        'preparation': null,
        'provider': 'unavailable',
        'degraded': true,
        'error_code': 'ai_disabled',
        'model': null,
        'request_id': 'r',
      });
      expect(r.available, isFalse);
      expect(r.intent, isNull);
      expect(r.preparation, isNull);
    });

    test('unknown amount stays null and is omitted from the request', () {
      final r = CommandIntentExtractionResult.fromJson(extractionJson());
      expect(r.intent!.amount, isNull);
      expect(r.intent!.unit, isNull);
      expect(r.intent!.toJson().containsKey('amount'), isFalse);
    });

    test('execute request has no transcript, audio or ids from the AI', () {
      final r = CommandIntentExtractionResult.fromJson(extractionJson());
      final json =
          CommandExecuteRequest(
            intent: r.intent!,
            context: const CommandContext(surface: CommandSurface.dashboard),
            idempotencyKey: 'k',
            source: CommandSource.voice,
            confirmed: false,
          ).toJson();
      expect(json.keys.toSet(), {
        'intent',
        'context',
        'idempotency_key',
        'source',
        'confirmed',
      });
      final text = jsonEncode(json);
      expect(text.contains('transcript'), isFalse);
      expect(text.contains('audio'), isFalse);
      expect(text.contains('workspace'), isFalse);
      expect(text.contains('user_id'), isFalse);
    });

    test('only ready / confirmation_required are executable', () {
      for (final status in CommandPreparationStatus.values) {
        final prep = CommandPreparation(
          status: status,
          nextAction: CommandNextAction.none,
        );
        expect(
          prep.isExecutable,
          status == CommandPreparationStatus.ready ||
              status == CommandPreparationStatus.confirmationRequired,
        );
      }
    });
  });

  group('context', () {
    test('dashboard surface carries the focused meal id from Today', () async {
      await boot(mealId: 'meal-uuid-1');
      await _settle();
      final ctx = container.read(commandContextProvider);
      expect(ctx.surface, CommandSurface.dashboard);
      expect(ctx.focusedMealPlanItemId, 'meal-uuid-1');
      expect(ctx.focusedShoppingNeedId, isNull);
    });

    test('no planned focus means no meal id (never fabricated)', () async {
      await boot();
      await _settle();
      expect(
        container.read(commandContextProvider).focusedMealPlanItemId,
        isNull,
      );
    });

    test('other worlds never send the meal and report their surface', () async {
      await boot(mealId: 'meal-uuid-1');
      await _settle();
      container.read(selectedTabProvider.notifier).select(SavvyTab.shopping);
      var ctx = container.read(commandContextProvider);
      expect(ctx.surface, CommandSurface.shopping);
      expect(ctx.focusedMealPlanItemId, isNull);
      container.read(selectedTabProvider.notifier).select(SavvyTab.finance);
      ctx = container.read(commandContextProvider);
      expect(ctx.surface, CommandSurface.finance);
      expect(ctx.focusedMealPlanItemId, isNull);
    });

    test('submit sends the context to extraction', () async {
      await boot(mealId: 'meal-uuid-1');
      await _settle();
      await notifier().submit('Milch kaufen');
      expect(
        repo.extracted.single.context.focusedMealPlanItemId,
        'meal-uuid-1',
      );
    });
  });

  group('flows', () {
    test('ready: executes with confirmed=false only after execute()', () async {
      await boot();
      await notifier().submit(
        'Milch auf die Liste',
        source: CommandSource.voice,
      );
      expect(state().phase, CommandPhase.prepared);
      expect(repo.executed, isEmpty, reason: 'extraction never writes');

      await notifier().execute();
      expect(repo.executed, hasLength(1));
      expect(repo.executed.single.confirmed, isFalse);
      expect(repo.executed.single.source, CommandSource.voice);
      expect(state().phase, CommandPhase.executed);
      expect(state().result!.executed, isTrue);
    });

    test(
      'confirmation_required: never executes without explicit confirmation',
      () async {
        repo.onExtract =
            (_) async => extractionJson(
              status: 'confirmation_required',
              nextAction: 'confirm_then_execute',
            );
        await boot();
        await notifier().submit('Reis auf 0 setzen');
        await notifier().execute();
        expect(repo.executed, isEmpty);

        await notifier().execute(userConfirmed: true);
        expect(repo.executed.single.confirmed, isTrue);
      },
    );

    for (final status in [
      'needs_resolution',
      'preview_required',
      'unsupported',
    ]) {
      test('$status never calls execute, even when confirmed', () async {
        repo.onExtract =
            (_) async => extractionJson(status: status, nextAction: 'none');
        await boot();
        await notifier().submit('irgendwas');
        await notifier().execute();
        await notifier().execute(userConfirmed: true);
        expect(repo.executed, isEmpty);
      });
    }

    test(
      'unavailable extraction yields an honest state and no write',
      () async {
        repo.onExtract =
            (_) async => {
              'status': 'unavailable',
              'intent': null,
              'preparation': null,
              'provider': 'unavailable',
              'degraded': true,
              'error_code': 'ai_disabled',
              'model': null,
              'request_id': 'r',
            };
        await boot();
        await notifier().submit('Hallo');
        expect(state().phase, CommandPhase.unavailable);
        await notifier().execute();
        expect(repo.executed, isEmpty);
      },
    );

    test('an extraction failure is surfaced', () async {
      repo.onExtract = (_) async => throw serverError('AI limit');
      await boot();
      await notifier().submit('Hallo');
      expect(state().phase, CommandPhase.failed);
      expect(state().errorMessage, 'AI limit');
    });

    test(
      'retry after an execute failure reuses the same idempotency key',
      () async {
        await boot();
        var calls = 0;
        repo.onExecute = (_) async {
          calls++;
          if (calls == 1) throw serverError('offline');
          return {
            'executed': true,
            'replayed': false,
            'preparation': preparationJson(),
          };
        };
        await notifier().submit('Milch');
        await notifier().execute();
        expect(state().phase, CommandPhase.prepared);
        expect(state().errorMessage, 'offline');
        await notifier().execute();
        expect(repo.executed, hasLength(2));
        expect(
          repo.executed[1].idempotencyKey,
          repo.executed[0].idempotencyKey,
        );
        expect(state().phase, CommandPhase.executed);
      },
    );

    test('a new transcript gets a new idempotency key', () async {
      await boot();
      await notifier().submit('Milch');
      final first = notifier().debugIdempotencyKey;
      await notifier().submit('Brot');
      expect(notifier().debugIdempotencyKey, isNot(first));
    });

    test('an executed command is not executed twice', () async {
      await boot();
      await notifier().submit('Milch');
      await notifier().execute();
      await notifier().execute();
      expect(repo.executed, hasLength(1));
    });

    test('reset drops transcript, intent and key', () async {
      await boot();
      await notifier().submit('Milch');
      notifier().reset();
      expect(state().transcript, isNull);
      expect(state().intent, isNull);
      expect(notifier().debugIdempotencyKey, isNull);
    });

    test('executing refreshes Today for a meal command', () async {
      repo.onExtract =
          (_) async => extractionJson(intentType: 'mark_meal_done');
      await boot(mealId: 'm1');
      await _settle();
      await notifier().submit('Essen fertig');
      await notifier().execute();
      expect(today!.refreshes, 1);
    });
  });
}
