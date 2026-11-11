import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/audio/audio_capture_controller.dart';
import 'package:savvy/core/cache/resolution_cache.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/core/observability/analytics.dart';
import 'package:savvy/core/observability/analytics_events.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/capture/capture_navigation.dart';
import 'package:savvy/features/capture/capture_zone.dart';
import 'package:savvy/features/capture/voice_command_controller.dart';
import 'package:savvy/features/commands/data/command_repository.dart';
import 'package:savvy/features/commands/models/command_models.dart';
import 'package:savvy/features/meals/northstar/data/northstar_meal_repository.dart';
import 'package:savvy/features/meals/northstar/state/northstar_meal_controller.dart';
import 'package:savvy/features/settings/preferences/learned_preferences.dart';
import 'package:savvy/features/undo/undo_button.dart';
import 'package:savvy/features/undo/undo_controller.dart';
import 'package:savvy/features/voice/data/transcription_repository.dart';

import 'support/fake_analytics.dart';
import 'support/fake_voice.dart';
import 'support/nested_overrides.dart';
import 'support/northstar_fixtures.dart';
import 'support/northstar_meal_fixtures.dart';

SessionData _session(String workspaceId) => SessionData(
  userId: 1,
  email: 'u@example.com',
  displayName: 'U',
  workspaceId: workspaceId,
  workspaces: [
    WorkspaceSummary(
      id: workspaceId,
      name: workspaceId,
      mode: 'single',
      memberId: 'm',
      isOwnerRole: true,
    ),
  ],
  accessToken: 'a',
  refreshToken: 'r',
);

class _Session extends SessionController {
  @override
  Future<SessionData?> build() async => _session('ws-1');

  void switchWorkspace(String id) => state = AsyncData(_session(id));
  void signOut() => state = const AsyncData<SessionData?>(null);
}

class _FakePreferences implements PreferencesRepository {
  LearnedPreferences learned = const LearnedPreferences(
    ingredients: [],
    recipes: [],
    note: '',
  );
  Object? failFetch;
  final List<({String key, IngredientStance stance})> corrections = [];

  @override
  Future<LearnedPreferences> fetchLearned(String workspaceId) async {
    final failure = failFetch;
    if (failure != null) throw failure;
    return learned;
  }

  @override
  Future<void> correctIngredient(
    String workspaceId, {
    required String productKey,
    required IngredientStance stance,
  }) async {
    corrections.add((key: productKey, stance: stance));
  }
}

Map<String, dynamic> _prep({
  String status = 'ready',
  String nextAction = 'execute',
  String? reason,
  Map<String, dynamic>? target,
}) => {
  'status': status,
  'next_action': nextAction,
  'resolution_reason': reason,
  'target': target ?? <String, dynamic>{},
};

Map<String, dynamic> _extraction({
  Map<String, dynamic>? intent,
  Map<String, dynamic>? preparation,
  String provider = 'openai',
}) => {
  'status': 'ok',
  'intent':
      intent ??
      {
        'intent_type': 'add_shopping_item',
        'confidence': 'high',
        'item_name': 'Hafermilch',
        'amount': 2,
        'unit': 'l',
      },
  'preparation': preparation ?? _prep(),
  'provider': provider,
  'degraded': false,
  'error_code': null,
  'model': 'm',
  'request_id': 'r',
};

Map<String, dynamic> _executed({
  String? needId = 'need-1',
  Map<String, dynamic>? prep,
}) => {
  'executed': true,
  'replayed': false,
  'preparation': prep ?? _prep(),
  if (needId != null) 'shopping_need_id': needId,
};

class _Rig {
  _Rig(
    this.container,
    this.audio,
    this.transcription,
    this.commands,
    this.prefs,
    this.settingsOpened,
  );

  final ProviderContainer container;
  final FakeAudioRecorderBackend audio;
  final FakeTranscriptionRepository transcription;
  final FakeCommandRepository commands;
  final _FakePreferences prefs;
  final List<int> settingsOpened;

  VoiceState get voice => container.read(voiceCommandControllerProvider);
  UndoState get undo => container.read(undoControllerProvider);
}

Future<_Rig> _pump(
  WidgetTester tester, {
  bool reduceMotion = false,
  Size size = const Size(390, 844),
  double textScale = 1,
  FakeAudioRecorderBackend? audio,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final backend = audio ?? FakeAudioRecorderBackend();
  final transcription =
      FakeTranscriptionRepository()
        ..nextResult = okTranscript('2 Liter Hafermilch auf die Einkaufsliste');
  final commands =
      FakeCommandRepository()..onExtract = (_) async => _extraction();
  commands.onExecute = (_) async => _executed();
  final prefs = _FakePreferences();
  final settingsOpened = <int>[];
  final container = ProviderContainer(
    overrides: [
      sessionControllerProvider.overrideWith(_Session.new),
      ...nestedScreenOverrides(
        kitchen: false,
        nutrition: false,
        includeToday: true,
      ),
      northstarMealRepositoryProvider.overrideWithValue(
        FakeMealRepository()
          ..onEnsure = (slot) => slotJson(slot, reason: 'no_eligible_recipe'),
      ),
      mealSurfaceClockProvider.overrideWithValue(
        () => DateTime(2026, 10, 6, 18),
      ),
      audioRecorderBackendProvider.overrideWithValue(backend),
      transcriptionRepositoryProvider.overrideWithValue(transcription),
      commandRepositoryProvider.overrideWithValue(commands),
      preferencesRepositoryProvider.overrideWithValue(prefs),
      appSettingsOpenerProvider.overrideWithValue(
        () async => settingsOpened.add(1),
      ),
    ],
  );
  addTearDown(container.dispose);
  await container.read(sessionControllerProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder:
            (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: reduceMotion,
                textScaler: TextScaler.linear(textScale),
              ),
              child: child!,
            ),
        home: const Scaffold(
          body: SafeArea(
            child: Column(
              children: [
                UndoSlot(),
                Expanded(child: SizedBox.expand()),
                VoiceFeedbackBand(),
                CaptureZone(),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return _Rig(
    container,
    backend,
    transcription,
    commands,
    prefs,
    settingsOpened,
  );
}

Finder get _mic => find.byKey(const Key('capture-mic'));

Future<void> _settle(WidgetTester tester, [int pumps = 6]) async {
  for (var i = 0; i < pumps; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

/// Holds the mic until recording has really started.
Future<TestGesture> _holdUntilRecording(WidgetTester tester, _Rig rig) async {
  final gesture = await tester.startGesture(tester.getCenter(_mic));
  await tester.pump(kHoldToRecordThreshold);
  await _settle(tester);
  expect(
    rig.voice.phase,
    VoicePhase.recording,
    reason: 'recording started after the hold',
  );
  return gesture;
}

/// Lets every timer expire so the test ends with none pending.
Future<void> _drain(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 15));
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  group('capture zone layout', () {
    testWidgets(
      'left product capture, dominant centre mic, right receipt capture',
      (tester) async {
        await _pump(tester);
        final product = tester.getRect(
          find.byKey(const Key('capture-product-button')),
        );
        final receipt = tester.getRect(
          find.byKey(const Key('capture-receipt-button')),
        );
        final mic = tester.getRect(find.byKey(const Key('capture-mic')));

        expect(product.center.dx, lessThan(mic.center.dx));
        expect(mic.center.dx, lessThan(receipt.center.dx));
        expect((mic.center.dy - product.center.dy).abs(), lessThan(1));
        expect((mic.center.dy - receipt.center.dy).abs(), lessThan(1));
        expect(
          (mic.center.dx - 195).abs(),
          lessThan(2),
          reason: 'the microphone sits in the centre of the screen',
        );
        // Dominant: the mic circle has at least twice the radius of the old 34 px bubble.
        expect(kCaptureMicDiameter / 2, greaterThanOrEqualTo(2 * 17));
        expect(kCaptureMicDiameter, greaterThan(kCaptureSideDiameter * 1.3));
        await _drain(tester);
      },
    );

    testWidgets(
      'no "Sprich oder tippe" copy, no long pill, only accessible tooltips',
      (tester) async {
        await _pump(tester);
        expect(find.textContaining('Sprich oder tippe'), findsNothing);
        expect(
          find.byKey(const Key('universal-command-launcher')),
          findsNothing,
        );
        expect(
          find.byType(Text),
          findsNothing,
          reason: 'the zone itself carries no visible copy',
        );

        expect(
          find.byTooltip('Produkt scannen: Barcode oder QR-Code'),
          findsOneWidget,
        );
        expect(find.byTooltip('Kassenbon fotografieren'), findsOneWidget);
        expect(find.byTooltip('Mikrofon gedrückt halten'), findsOneWidget);
        // The zone never spans the screen like a pill.
        final zone = tester.getRect(find.byKey(const Key('capture-zone')));
        final controls = tester
            .getRect(find.byKey(const Key('capture-product-button')))
            .expandToInclude(
              tester.getRect(find.byKey(const Key('capture-receipt-button'))),
            );
        expect(controls.width, lessThan(zone.width - 32));
        await _drain(tester);
      },
    );

    testWidgets('semantics describe the mic and its hold gesture', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(tester);
      expect(
        find.bySemanticsLabel(RegExp('Sprachbefehl.*gedrückt halten')),
        findsOneWidget,
      );
      handle.dispose();
      await _drain(tester);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets(
        '320x568 at text scale $scale: no overflow, controls stay inside the screen',
        (tester) async {
          await _pump(tester, size: const Size(320, 568), textScale: scale);
          expect(tester.takeException(), isNull);
          for (final key in [
            'capture-product-button',
            'capture-mic',
            'capture-receipt-button',
          ]) {
            final r = tester.getRect(find.byKey(Key(key)));
            expect(r.left, greaterThanOrEqualTo(0), reason: key);
            expect(r.right, lessThanOrEqualTo(320), reason: key);
            expect(r.bottom, lessThanOrEqualTo(568), reason: key);
          }
          await _drain(tester);
        },
      );
    }
  });

  group('hold-to-record gesture', () {
    testWidgets(
      'a press shorter than 500 ms records nothing and opens no menu',
      (tester) async {
        final rig = await _pump(tester);

        final gesture = await tester.startGesture(tester.getCenter(_mic));
        await tester.pump(const Duration(milliseconds: 450));
        expect(rig.voice.phase, VoicePhase.holding);
        expect(
          rig.audio.startCount,
          0,
          reason: 'still no recording before the threshold',
        );
        await gesture.up();
        await _settle(tester);

        expect(rig.voice.phase, VoicePhase.idle);
        expect(rig.audio.startCount, 0);
        expect(rig.transcription.uploaded, isEmpty);
        expect(rig.commands.extracted, isEmpty);
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.byType(AlertDialog), findsNothing);
        await _drain(tester);
      },
    );

    testWidgets('a plain tap does nothing at all', (tester) async {
      final rig = await _pump(tester);
      await tester.tap(_mic);
      await _settle(tester);
      expect(rig.voice.phase, VoicePhase.idle);
      expect(rig.audio.startCount, 0);
      expect(find.byType(BottomSheet), findsNothing);
      await _drain(tester);
    });

    testWidgets('holding for 500 ms starts recording immediately', (
      tester,
    ) async {
      final rig = await _pump(tester);
      final gesture = await tester.startGesture(tester.getCenter(_mic));

      await tester.pump(const Duration(milliseconds: 450));
      expect(rig.audio.startCount, 0);
      await tester.pump(const Duration(milliseconds: 60));
      await _settle(tester);

      expect(rig.audio.startCount, 1);
      expect(rig.voice.phase, VoicePhase.recording);

      await gesture.cancel();
      await _drain(tester);
    });

    testWidgets('while recording the mic visibly pulses', (tester) async {
      final rig = await _pump(tester);
      final gesture = await _holdUntilRecording(tester, rig);

      double scale() =>
          tester
              .widget<Transform>(find.byKey(const Key('capture-mic-pulse')))
              .transform
              .storage[0];
      await tester.pump(const Duration(milliseconds: 150));
      final a = scale();
      await tester.pump(const Duration(milliseconds: 300));
      final b = scale();

      expect(find.byKey(const Key('capture-mic-pulse')), findsOneWidget);
      expect(a, isNot(b), reason: 'the halo scale changes over time');
      expect(a, greaterThan(1.0));

      await gesture.cancel();
      await _drain(tester);
    });

    testWidgets(
      'Reduce Motion: recording is shown without any pulsing motion',
      (tester) async {
        final rig = await _pump(tester, reduceMotion: true);
        final gesture = await _holdUntilRecording(tester, rig);

        double scale() =>
            tester
                .widget<Transform>(find.byKey(const Key('capture-mic-pulse')))
                .transform
                .storage[0];
        final a = scale();
        await tester.pump(const Duration(milliseconds: 400));
        expect(scale(), a);
        expect(a, 1.0);

        await gesture.cancel();
        await _drain(tester);
      },
    );

    testWidgets('release after recording stops, submits exactly once', (
      tester,
    ) async {
      final rig = await _pump(tester);
      final gesture = await _holdUntilRecording(tester, rig);

      rig.audio.emitSeconds(1.2);
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      await _settle(tester, 12);

      expect(rig.audio.stopCount, 1);
      expect(
        rig.transcription.uploaded,
        hasLength(1),
        reason: 'exactly one transcription',
      );
      expect(rig.commands.extracted, hasLength(1));
      expect(rig.commands.executed, hasLength(1));
      await _drain(tester);
    });

    testWidgets(
      'a pointer cancel while recording aborts, releases the recorder and submits nothing',
      (tester) async {
        final rig = await _pump(tester);
        final gesture = await _holdUntilRecording(tester, rig);
        rig.audio.emitSeconds(1.0);

        await gesture.cancel();
        await _settle(tester, 10);

        expect(rig.audio.cancelCount, greaterThanOrEqualTo(1));
        expect(rig.transcription.uploaded, isEmpty);
        expect(rig.commands.executed, isEmpty);
        expect(rig.voice.phase, VoicePhase.idle);
        expect(rig.voice.busy, isFalse);
        await _drain(tester);
      },
    );

    testWidgets(
      'a pointer cancel before the threshold never starts the recorder',
      (tester) async {
        final rig = await _pump(tester);
        final gesture = await tester.startGesture(tester.getCenter(_mic));
        await tester.pump(const Duration(milliseconds: 300));
        await gesture.cancel();
        await tester.pump(const Duration(seconds: 3));

        expect(rig.audio.startCount, 0);
        expect(rig.voice.phase, VoicePhase.idle);
        await _drain(tester);
      },
    );

    testWidgets('backgrounding the app aborts a recording safely', (
      tester,
    ) async {
      final rig = await _pump(tester);
      final gesture = await _holdUntilRecording(tester, rig);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await _settle(tester, 10);

      expect(rig.audio.cancelCount, greaterThanOrEqualTo(1));
      expect(rig.voice.phase, VoicePhase.idle);
      expect(rig.transcription.uploaded, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await gesture.cancel();
      await _drain(tester);
    });

    testWidgets('a second finger never starts a second recording', (
      tester,
    ) async {
      final rig = await _pump(tester);
      final first = await tester.startGesture(
        tester.getCenter(_mic),
        pointer: 1,
      );
      final second = await tester.startGesture(
        tester.getCenter(_mic),
        pointer: 2,
      );
      await tester.pump(kHoldToRecordThreshold);
      await _settle(tester);

      expect(rig.audio.startCount, 1);
      await second.up(); // the extra finger lifting must not end the recording
      await _settle(tester);
      expect(rig.voice.phase, VoicePhase.recording);

      await first.cancel();
      await _drain(tester);
    });

    testWidgets(
      'an unreleased recording is limited by the recorder, and screen readers can toggle',
      (tester) async {
        final handle = tester.ensureSemantics();
        final rig = await _pump(tester);
        final semantics = tester.getSemantics(_mic);
        expect(
          semantics.getSemanticsData().hasAction(SemanticsAction.tap),
          isTrue,
        );

        tester.semantics.tap(find.semantics.byLabel(RegExp('Sprachbefehl')));
        await _settle(tester);
        expect(rig.voice.phase, VoicePhase.recording);
        rig.audio.emitSeconds(1.0);
        tester.semantics.tap(find.semantics.byLabel(RegExp('Aufnahme läuft')));
        await _settle(tester, 12);
        expect(rig.transcription.uploaded, hasLength(1));
        handle.dispose();
        await _drain(tester);
      },
    );
  });

  group('multi-action recording (batch)', () {
    CommandBatchExtractionResult twoItems() =>
        CommandBatchExtractionResult.fromJson({
          'status': 'ok',
          'provider': 'deterministic',
          'degraded': false,
          'error_code': null,
          'actions': [
            {
              'intent': {
                'intent_type': 'add_shopping_item',
                'confidence': 'high',
                'item_name': 'Milch',
                'amount': 2,
                'unit': 'l',
              },
              'preparation': preparationJson(),
            },
            {
              'intent': {
                'intent_type': 'add_shopping_item',
                'confidence': 'high',
                'item_name': 'Brot',
                'amount': 1,
                'unit': 'Stk',
              },
              'preparation': preparationJson(),
            },
          ],
        });

    testWidgets('two actions are sent as ONE batch and both reported saved', (
      tester,
    ) async {
      final rig = await _pump(tester);
      rig.commands.batchOverride = twoItems();
      unawaited(
        rig.container
            .read(voiceCommandControllerProvider.notifier)
            .runTranscript('ignored'),
      );
      await _settle(tester, 12);

      expect(rig.commands.batchesExecuted, hasLength(1));
      expect(rig.commands.batchesExecuted.single, hasLength(2));
      expect(rig.commands.executed, isEmpty, reason: 'no single execute');
      expect(rig.voice.kind, VoiceFeedbackKind.success);
      await _drain(tester);
    });

    testWidgets('a partly saved batch is never reported as fully saved', (
      tester,
    ) async {
      final rig = await _pump(tester);
      rig.commands.batchOverride = twoItems();
      rig.commands.onExecuteBatch =
          (_) async => const CommandBatchExecutionResult(
            results: [
              CommandBatchActionOutcome(index: 0, outcome: 'applied'),
              CommandBatchActionOutcome(index: 1, outcome: 'rejected'),
            ],
            allDone: false,
          );
      unawaited(
        rig.container
            .read(voiceCommandControllerProvider.notifier)
            .runTranscript('ignored'),
      );
      await _settle(tester, 12);

      expect(rig.voice.kind, VoiceFeedbackKind.info);
      expect(rig.voice.message, contains('1 von 2'));
      await _drain(tester);
    });

    testWidgets('a food waits for confirmation while the shopping item is saved', (
      tester,
    ) async {
      final rig = await _pump(tester);
      CommandBatchAction action(Map<String, dynamic> intent, String status) =>
          CommandBatchAction.fromJson({
            'intent': {'confidence': 'high', ...intent},
            'preparation': preparationJson(status: status),
          });
      rig.commands.batchOverride = CommandBatchExtractionResult(
        available: true,
        degraded: false,
        errorCode: null,
        provider: 'deterministic',
        actions: [
          action({
            'intent_type': 'log_snack',
            'item_name': 'Skyr',
            'amount': 250,
            'unit': 'g',
            'meal_slot': 'breakfast',
            'day_offset': 0,
          }, 'preview_required'),
          action({
            'intent_type': 'add_shopping_item',
            'item_name': 'Milch',
            'amount': 1,
            'unit': 'l',
          }, 'ready'),
        ],
      );
      rig.commands.onExecuteBatch =
          (sent) async => CommandBatchExecutionResult.fromJson({
            'all_done': false,
            'results': [
              {
                'index': 0,
                'outcome': 'not_executed',
                'execute': {
                  'executed': false,
                  'preparation': preparationJson(status: 'preview_required'),
                },
              },
            ],
          });
      unawaited(
        rig.container
            .read(voiceCommandControllerProvider.notifier)
            .runTranscript('ignored'),
      );
      await _settle(tester, 12);

      // Only the READY action is sent; the food is never auto-saved.
      expect(rig.commands.batchesExecuted.single, hasLength(1));
      final followUp = rig.voice.followUp;
      expect(followUp, isA<VoiceOpenFoodQueue>());
      final food = (followUp as VoiceOpenFoodQueue).foods.single;
      expect(food.mealSlot, 'breakfast');
      expect(food.label, '250 g Skyr');
      expect(food.clientKey, endsWith(':food:0'));
      expect(rig.voice.message, contains('Noch offen'));
      expect(rig.voice.kind, VoiceFeedbackKind.info);
      await _drain(tester);
    });

    testWidgets('a lost connection retries with the SAME batch key', (
      tester,
    ) async {
      final rig = await _pump(tester);
      rig.commands.batchOverride = twoItems();
      var calls = 0;
      rig.commands.onExecuteBatch = (_) async {
        calls++;
        if (calls == 1) throw serverError();
        return const CommandBatchExecutionResult(
          results: [
            CommandBatchActionOutcome(index: 0, outcome: 'replayed'),
            CommandBatchActionOutcome(index: 1, outcome: 'applied'),
          ],
          allDone: true,
        );
      };
      final voice = rig.container.read(voiceCommandControllerProvider.notifier);
      unawaited(voice.runTranscript('ignored'));
      await _settle(tester, 12);
      expect(rig.voice.kind, isNot(VoiceFeedbackKind.success));
      unawaited(voice.runTranscript('ignored'));
      await _settle(tester, 12);
      expect(rig.voice.kind, VoiceFeedbackKind.success);
      expect(rig.commands.batchesExecuted, hasLength(2));
      await _drain(tester);
    });
  });

  group('permission and failure handling', () {
    testWidgets(
      'permission denied: no crash, explanation + settings recovery, no stuck recording',
      (tester) async {
        final rig = await _pump(
          tester,
          audio: FakeAudioRecorderBackend(permissionGranted: false),
        );
        final gesture = await tester.startGesture(tester.getCenter(_mic));
        await tester.pump(kHoldToRecordThreshold);
        await _settle(tester);
        await gesture.up();
        await _settle(tester);

        expect(rig.voice.phase, VoicePhase.error);
        expect(rig.voice.busy, isFalse);
        expect(find.textContaining('Mikrofon'), findsWidgets);
        expect(find.byKey(const Key('voice-follow-up')), findsOneWidget);

        await tester.tap(find.byKey(const Key('voice-follow-up')));
        await _settle(tester);
        expect(rig.settingsOpened, [
          1,
        ], reason: 'the OS settings recovery path is offered');
        expect(rig.audio.startCount, 0);
        await _drain(tester);
      },
    );

    testWidgets(
      'a too-short recording explains itself and leaves nothing busy',
      (tester) async {
        final rig = await _pump(tester);
        final gesture = await _holdUntilRecording(tester, rig);
        rig.audio.emitSeconds(0.2);
        await gesture.up();
        await _settle(tester, 12);

        expect(rig.voice.busy, isFalse);
        expect(rig.transcription.uploaded, isEmpty);
        expect(rig.commands.executed, isEmpty);
        await _drain(tester);
      },
    );

    testWidgets(
      'a failed transcription mutates nothing and never leaves a stale busy state',
      (tester) async {
        final rig = await _pump(tester);
        rig.transcription.failWith = serverError();
        final gesture = await _holdUntilRecording(tester, rig);
        rig.audio.emitSeconds(1.2);
        await gesture.up();
        await _settle(tester, 12);

        expect(rig.voice.phase, VoicePhase.error);
        expect(rig.voice.busy, isFalse);
        expect(rig.commands.executed, isEmpty);
        expect(find.byKey(const Key('voice-feedback')), findsOneWidget);
        expect(
          find.textContaining('ApiException'),
          findsNothing,
          reason: 'no raw exception text',
        );

        // The mic is usable again: a second hold works.
        rig.transcription.failWith = null;
        final again = await _holdUntilRecording(tester, rig);
        expect(rig.audio.startCount, 2);
        await again.cancel();
        await _drain(tester);
      },
    );

    testWidgets(
      'unavailable speech-to-text is stated honestly, nothing is applied',
      (tester) async {
        final rig = await _pump(tester);
        rig.transcription.nextResult = const TranscriptionResult(
          transcript: '',
          status: 'unavailable',
          provider: 'unavailable',
          degraded: true,
          requestId: 'r',
          errorCode: 'ai_disabled',
        );
        final gesture = await _holdUntilRecording(tester, rig);
        rig.audio.emitSeconds(1.2);
        await gesture.up();
        await _settle(tester, 12);

        // Honest AND specific: the server has no speech-to-text - this is
        // not presented as a device problem or a generic "unavailable".
        expect(find.textContaining('nicht eingerichtet'), findsOneWidget);
        expect(find.textContaining('nicht an deinem Gerät'), findsOneWidget);
        expect(rig.commands.extracted, isEmpty);
        expect(rig.voice.busy, isFalse);
        await _drain(tester);
      },
    );
  });

  group('Build 3 - voice root causes and diagnostics', () {
    late FakeAnalytics events;

    setUp(() => analytics = events = FakeAnalytics());
    tearDown(() => analytics = const NoOpAnalytics());

    List<VoiceCommandFailed> failures() =>
        events.captured.whereType<VoiceCommandFailed>().toList();

    testWidgets(
      'first use: the permission dialog never leaves a silent, aborted recording',
      (tester) async {
        // Not asked yet: the silent check says no, the system dialog grants it.
        final audio = FakeAudioRecorderBackend()..alreadyGranted = false;
        final rig = await _pump(tester, audio: audio);

        final gesture = await tester.startGesture(tester.getCenter(_mic));
        await tester.pump(kHoldToRecordThreshold);
        // The system alert takes the touch away from the app.
        await gesture.cancel();
        await _settle(tester);

        expect(audio.permissionRequests, [true], reason: 'asked exactly once');
        expect(audio.startCount, 0, reason: 'nothing records behind the alert');
        expect(rig.voice.busy, isFalse);
        expect(
          find.textContaining('Mikrofon ist jetzt erlaubt'),
          findsOneWidget,
          reason: 'the user is told what to do next',
        );
        expect(
          failures(),
          isEmpty,
          reason: 'a granted permission is no failure',
        );

        // Second hold: permission is there, the recording simply starts.
        audio.alreadyGranted = true;
        final again = await _holdUntilRecording(tester, rig);
        expect(audio.startCount, 1);
        await again.cancel();
        await _drain(tester);
      },
    );

    testWidgets(
      'a transient system overlay (inactive) does not abort; leaving the app does',
      (tester) async {
        final rig = await _pump(tester);
        final gesture = await _holdUntilRecording(tester, rig);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await _settle(tester);
        expect(rig.voice.phase, VoicePhase.recording);
        expect(rig.audio.cancelCount, 0);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await _settle(tester);
        expect(rig.voice.busy, isFalse, reason: 'no background recording');
        expect(rig.audio.cancelCount, 1);
        expect(rig.transcription.uploaded, isEmpty);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await gesture.cancel();
        await _drain(tester);
      },
    );

    Future<_Rig> speakInto(
      WidgetTester tester, {
      FakeAudioRecorderBackend? audio,
      void Function(_Rig rig)? arrange,
    }) async {
      final rig = await _pump(tester, audio: audio);
      arrange?.call(rig);
      final gesture = await _holdUntilRecording(tester, rig);
      rig.audio.emitSeconds(1.2);
      await gesture.up();
      await _settle(tester, 12);
      return rig;
    }

    TranscriptionResult unavailable(String code) => TranscriptionResult(
      transcript: '',
      status: 'unavailable',
      provider: 'unavailable',
      degraded: true,
      requestId: 'r',
      errorCode: code,
    );

    for (final (code, text, failure) in const [
      ('ai_timeout', 'zu lange gebraucht', VoiceFailureCode.timeout),
      (
        'ai_model_unavailable',
        'nicht eingerichtet',
        VoiceFailureCode.transcriptionBackendFailed,
      ),
      (
        'ai_provider_auth',
        'nicht eingerichtet',
        VoiceFailureCode.transcriptionBackendFailed,
      ),
      (
        'ai_audio_rejected',
        'konnte nicht verarbeitet werden',
        VoiceFailureCode.transcriptionBackendFailed,
      ),
      (
        'ai_provider_rate_limited',
        'überlastet',
        VoiceFailureCode.transcriptionBackendFailed,
      ),
      (
        'ai_provider_unreachable',
        'nicht erreichbar',
        VoiceFailureCode.transcriptionBackendFailed,
      ),
    ]) {
      testWidgets('backend says $code -> its own message and diagnostic', (
        tester,
      ) async {
        final rig = await speakInto(
          tester,
          arrange: (rig) => rig.transcription.nextResult = unavailable(code),
        );
        expect(find.textContaining(text), findsOneWidget);
        expect(rig.commands.extracted, isEmpty);
        expect(rig.commands.executed, isEmpty);
        final event = failures().single;
        expect(event.code, failure);
        expect(event.properties['backend_code'], code);
        await _drain(tester);
      });
    }

    testWidgets('upload timeout, lost connection and refused audio differ', (
      tester,
    ) async {
      for (final (error, expected) in [
        (
          const ApiException(
            message: 'x',
            isTimeout: true,
            isConnectionError: true,
          ),
          VoiceFailureCode.timeout,
        ),
        (
          const ApiException(message: 'x', isConnectionError: true),
          VoiceFailureCode.uploadFailed,
        ),
        (
          const ApiException(message: 'x', statusCode: 415),
          VoiceFailureCode.uploadFailed,
        ),
        (
          const ApiException(message: 'x', statusCode: 500),
          VoiceFailureCode.transcriptionBackendFailed,
        ),
        (const FormatException('malformed'), VoiceFailureCode.aiParseFailed),
      ]) {
        events.captured.clear();
        final rig = await speakInto(
          tester,
          arrange: (rig) => rig.transcription.failWith = error,
        );
        expect(failures().single.code, expected, reason: '$error');
        expect(rig.voice.busy, isFalse);
        expect(rig.commands.executed, isEmpty);
        await _drain(tester);
      }
    });

    testWidgets('a recorder that cannot start names the audio session', (
      tester,
    ) async {
      final audio =
          FakeAudioRecorderBackend()
            ..failStartWith = PlatformException(
              code: 'record',
              message: 'Failed to start recording',
              details: 'setActive: The operation could not be completed',
            );
      final rig = await _pump(tester, audio: audio);
      final gesture = await tester.startGesture(tester.getCenter(_mic));
      await tester.pump(kHoldToRecordThreshold);
      await _settle(tester);
      await gesture.up();
      await _settle(tester);

      expect(find.textContaining('Mikrofon ist gerade belegt'), findsOneWidget);
      expect(failures().single.code, VoiceFailureCode.audioSessionFailed);
      expect(rig.voice.busy, isFalse);

      // Any other start error is a recorder initialisation failure.
      events.captured.clear();
      audio.failStartWith = StateError('no input node');
      final second = await tester.startGesture(tester.getCenter(_mic));
      await tester.pump(kHoldToRecordThreshold);
      await _settle(tester);
      await second.up();
      await _settle(tester);
      expect(failures().single.code, VoiceFailureCode.recorderInitFailed);
      await _drain(tester);
    });

    testWidgets('an empty recording and a failed write are their own stages', (
      tester,
    ) async {
      final rig = await _pump(tester);
      final gesture = await _holdUntilRecording(tester, rig);
      rig.audio.emitSeconds(0.2);
      await gesture.up();
      await _settle(tester, 12);
      expect(failures().single.code, VoiceFailureCode.emptyRecording);
      await _drain(tester);

      events.captured.clear();
      await speakInto(
        tester,
        arrange:
            (rig) => rig.commands.onExecute = (_) async => throw serverError(),
      );
      expect(failures().single.code, VoiceFailureCode.persistenceFailed);
      await _drain(tester);
    });

    test('diagnostics never carry free text', () {
      const event = VoiceCommandFailed(
        code: VoiceFailureCode.transcriptionBackendFailed,
        backendCode: 'the provider said: sk-secret, transcript "Pfeffer"',
        httpStatus: 502,
      );
      expect(event.properties, {
        'code': 'transcription_backend_failed',
        'backend_code': 'other',
        'http_status': 502,
      });
      expect(
        classifyRecorderStartError(
          PlatformException(code: 'record', details: 'setCategory: failed'),
        ),
        AudioCaptureFailure.audioSession,
      );
      expect(
        classifyRecorderStartError(Exception('boom')),
        AudioCaptureFailure.recorderInit,
      );
    });

    testWidgets('"Ich brauche Pfeffer" is applied directly, with one Undo', (
      tester,
    ) async {
      final rig = await speakInto(
        tester,
        arrange: (rig) {
          rig.transcription.nextResult = okTranscript('Ich brauche Pfeffer');
          rig.commands.onExtract =
              (_) async => _extraction(
                provider: 'deterministic',
                intent: {
                  'intent_type': 'mark_pantry_missing',
                  'confidence': 'high',
                  'item_name': 'Pfeffer',
                },
              );
        },
      );
      // No confirmation step for an unambiguous, reversible command.
      expect(rig.voice.phase, VoicePhase.done);
      expect(find.byKey(const Key('voice-confirm')), findsNothing);
      expect(find.text('Pfeffer steht auf dem Einkauf'), findsOneWidget);
      final sent = rig.commands.executed.single;
      expect(sent.intent.intentType, CommandIntentType.markPantryMissing);
      expect(sent.intent.toJson().containsKey('amount'), isFalse);
      expect(sent.confirmed, isFalse);
      expect(rig.undo.current, isNotNull);
      expect(failures(), isEmpty);
      await _drain(tester);
    });

    testWidgets('"Pfeffer ist leer" offers no half Undo', (tester) async {
      final rig = await speakInto(
        tester,
        arrange: (rig) {
          rig.commands.onExtract =
              (_) async => _extraction(
                intent: {
                  'intent_type': 'mark_pantry_missing',
                  'confidence': 'high',
                  'item_name': 'Pfeffer',
                  'inventory_operation': 'remove',
                },
              );
        },
      );
      expect(
        find.text('Pfeffer ist leer – steht auf dem Einkauf'),
        findsOneWidget,
      );
      expect(rig.undo.current, isNull);
      await _drain(tester);
    });

    testWidgets('an ambiguous pantry request asks instead of guessing', (
      tester,
    ) async {
      final rig = await speakInto(
        tester,
        arrange: (rig) {
          rig.commands.onExtract =
              (_) async => _extraction(
                intent: {
                  'intent_type': 'mark_pantry_missing',
                  'confidence': 'high',
                  'item_name': 'Milch',
                },
                preparation: _prep(
                  status: 'needs_resolution',
                  nextAction: 'none',
                  reason: 'not_a_pantry_product',
                ),
              );
        },
      );
      expect(find.textContaining('Wie viel brauchst du?'), findsOneWidget);
      expect(rig.commands.executed, isEmpty);
      await _drain(tester);
    });
  });

  group('direct apply', () {
    Future<void> speak(WidgetTester tester, _Rig rig) async {
      final gesture = await _holdUntilRecording(tester, rig);
      rig.audio.emitSeconds(1.2);
      await gesture.up();
      await _settle(tester, 14);
    }

    testWidgets(
      'a valid reversible command is applied directly - no confirmation sheet',
      (tester) async {
        final rig = await _pump(tester);

        await speak(tester, rig);

        expect(find.byType(BottomSheet), findsNothing);
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byKey(const Key('voice-confirm')), findsNothing);
        expect(rig.commands.executed, hasLength(1));
        final request = rig.commands.executed.single;
        expect(request.confirmed, isFalse);
        expect(request.source, CommandSource.voice);
        expect(request.intent.intentType, CommandIntentType.addShoppingItem);
        expect(find.textContaining('Hafermilch'), findsWidgets);
        expect(rig.voice.phase, VoicePhase.done);
        expect(rig.voice.busy, isFalse);
        await _drain(tester);
      },
    );

    testWidgets('a pending state is visible the moment the finger lifts', (
      tester,
    ) async {
      final rig = await _pump(tester);
      final gate = Completer<void>();
      rig.transcription.gate = gate;
      final gesture = await _holdUntilRecording(tester, rig);
      rig.audio.emitSeconds(1.2);
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 100));

      expect(rig.voice.phase, VoicePhase.transcribing);
      expect(find.byKey(const Key('voice-feedback')), findsOneWidget);
      expect(find.text('Wird verstanden …'), findsOneWidget);
      // The app stays usable while pending: other controls are still there.
      expect(find.byKey(const Key('capture-receipt-button')), findsOneWidget);

      gate.complete();
      await _settle(tester, 14);
      await _drain(tester);
    });

    testWidgets('the Undo X appears only after the mutation succeeded', (
      tester,
    ) async {
      final rig = await _pump(tester);
      expect(find.byKey(const Key('undo-button')), findsNothing);

      await speak(tester, rig);
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const Key('undo-button')), findsOneWidget);
      expect(rig.undo.current!.label, contains('Hafermilch'));
      await _drain(tester);
    });

    testWidgets('no Undo is offered when the command was not applied', (
      tester,
    ) async {
      final rig = await _pump(tester);
      rig.commands.onExtract =
          (_) async => _extraction(
            preparation: _prep(
              status: 'needs_resolution',
              nextAction: 'none',
              reason: 'missing_amount',
            ),
          );

      await speak(tester, rig);

      expect(
        rig.commands.executed,
        isEmpty,
        reason: 'ambiguous: no mutation, not even attempted',
      );
      expect(rig.undo.visible, isFalse);
      expect(find.byKey(const Key('undo-button')), findsNothing);
      expect(
        find.textContaining('Es wurde nichts geändert').evaluate().isNotEmpty ||
            find.textContaining('Wie viel genau').evaluate().isNotEmpty,
        isTrue,
      );
      expect(rig.voice.busy, isFalse);
      await _drain(tester);
    });

    testWidgets(
      'an execute the backend refuses mutates nothing and shows one inline message',
      (tester) async {
        final rig = await _pump(tester);
        rig.commands.onExecute =
            (_) async => {
              'executed': false,
              'replayed': false,
              'preparation': _prep(
                status: 'needs_resolution',
                nextAction: 'none',
                reason: 'need_not_cancellable',
              ),
            };

        await speak(tester, rig);

        expect(rig.undo.visible, isFalse);
        expect(
          find.textContaining('lässt sich nicht entfernen'),
          findsOneWidget,
        );
        expect(rig.voice.busy, isFalse);
        await _drain(tester);
      },
    );

    testWidgets(
      'an execute failure shows a safe message, no Undo, no stale state',
      (tester) async {
        final rig = await _pump(tester);
        rig.commands.onExecute = (_) async => throw serverError();

        await speak(tester, rig);

        expect(rig.voice.phase, VoicePhase.error);
        expect(rig.voice.busy, isFalse);
        expect(rig.undo.visible, isFalse);
        await _drain(tester);
      },
    );

    testWidgets(
      'a command that needs confirmation asks inline once, then applies with confirmed=true',
      (tester) async {
        final rig = await _pump(tester);
        rig.commands.onExtract =
            (_) async => _extraction(
              intent: {'intent_type': 'mark_meal_done', 'confidence': 'high'},
              preparation: _prep(
                status: 'confirmation_required',
                nextAction: 'confirm_then_execute',
              ),
            );

        await speak(tester, rig);
        expect(
          rig.commands.executed,
          isEmpty,
          reason: 'nothing is applied before the explicit yes',
        );
        expect(find.byKey(const Key('voice-confirm')), findsOneWidget);
        expect(
          find.byType(BottomSheet),
          findsNothing,
          reason: 'inline chip, never a sheet',
        );

        await tester.tap(find.byKey(const Key('voice-confirm')));
        await _settle(tester, 12);

        expect(rig.commands.executed, hasLength(1));
        expect(rig.commands.executed.single.confirmed, isTrue);
        expect(
          rig.undo.visible,
          isFalse,
          reason: 'meal completion has no safe reversal',
        );
        await _drain(tester);
      },
    );

    testWidgets('cancelling the inline confirmation applies nothing', (
      tester,
    ) async {
      final rig = await _pump(tester);
      rig.commands.onExtract =
          (_) async => _extraction(
            intent: {'intent_type': 'mark_meal_done', 'confidence': 'high'},
            preparation: _prep(
              status: 'confirmation_required',
              nextAction: 'confirm_then_execute',
            ),
          );
      await speak(tester, rig);

      await tester.tap(find.byKey(const Key('voice-cancel')));
      await _settle(tester);

      expect(rig.commands.executed, isEmpty);
      expect(rig.voice.phase, VoicePhase.idle);
      await _drain(tester);
    });

    testWidgets('an unsupported command says so and changes nothing', (
      tester,
    ) async {
      final rig = await _pump(tester);
      rig.commands.onExtract =
          (_) async => _extraction(
            intent: {'intent_type': 'unsupported', 'confidence': 'high'},
            preparation: _prep(status: 'unsupported', nextAction: 'none'),
          );
      await speak(tester, rig);

      expect(rig.commands.executed, isEmpty);
      expect(find.textContaining('noch nicht'), findsOneWidget);
      await _drain(tester);
    });

    testWidgets(
      'a needs-resolution result with a meal action offers one small actionable button',
      (tester) async {
        final rig = await _pump(tester);
        rig.commands.onExtract =
            (_) async => _extraction(
              intent: {
                'intent_type': 'replace_ingredient',
                'confidence': 'high',
                'source_ingredient_name': 'Reis',
                'replacement_ingredient_name': 'Quinoa',
              },
              preparation: _prep(
                status: 'needs_resolution',
                nextAction: 'open_meal_edit',
                reason: 'replacement_requires_validated_swap',
              ),
            );
        await speak(tester, rig);

        expect(rig.commands.executed, isEmpty);
        expect(find.text('Essen bearbeiten'), findsOneWidget);
        await _drain(tester);
      },
    );
  });

  group('undo of a voice mutation', () {
    Future<void> speak(WidgetTester tester, _Rig rig) async {
      final gesture = await _holdUntilRecording(tester, rig);
      rig.audio.emitSeconds(1.2);
      await gesture.up();
      await _settle(tester, 14);
    }

    testWidgets(
      'the X reverses the REAL mutation through the backend (cancels exactly that need)',
      (tester) async {
        final rig = await _pump(tester);
        await speak(tester, rig);
        await tester.pump(const Duration(milliseconds: 300));

        await tester.tap(find.byKey(const Key('undo-button')));
        await _settle(tester, 12);

        expect(rig.commands.executed, hasLength(2));
        final undoRequest = rig.commands.executed.last;
        expect(
          undoRequest.intent.intentType,
          CommandIntentType.removeShoppingItem,
        );
        expect(
          undoRequest.context.focusedShoppingNeedId,
          'need-1',
          reason: 'exactly the need the add created',
        );
        expect(undoRequest.confirmed, isTrue);
        expect(
          undoRequest.idempotencyKey,
          isNot(rig.commands.executed.first.idempotencyKey),
        );
        expect(rig.undo.visible, isFalse);
        await _drain(tester);
      },
    );

    testWidgets(
      'a second mutation replaces the first Undo handle and restarts the window',
      (tester) async {
        final rig = await _pump(tester);
        var need = 0;
        rig.commands.onExecute =
            (req) async =>
                req.intent.intentType == CommandIntentType.removeShoppingItem
                    ? _executed(needId: req.context.focusedShoppingNeedId)
                    : _executed(needId: 'need-${++need}');
        await speak(tester, rig);
        final firstId = rig.undo.current!.id;
        await tester.pump(const Duration(seconds: 7));

        await speak(tester, rig);

        expect(rig.undo.current!.id, isNot(firstId));
        await tester.pump(
          const Duration(seconds: 4),
        ); // the FIRST window would be over
        expect(rig.undo.visible, isTrue);
        await tester.tap(find.byKey(const Key('undo-button')));
        await _settle(tester, 12);
        expect(
          rig.commands.executed.last.context.focusedShoppingNeedId,
          'need-2',
        );
        await _drain(tester);
      },
    );

    testWidgets('the Undo X expires after at most 10 seconds', (tester) async {
      final rig = await _pump(tester);
      await speak(tester, rig);
      expect(rig.undo.visible, isTrue);

      await tester.pump(const Duration(seconds: 10, milliseconds: 100));

      expect(rig.undo.visible, isFalse);
      await _drain(tester);
    });

    testWidgets(
      'a voice preference is undone by restoring the previous stance, not by guessing',
      (tester) async {
        final rig = await _pump(tester);
        rig.prefs.learned = LearnedPreferences(
          ingredients: [
            LearnedPreference.fromJson({
              'subject_type': 'ingredient',
              'subject_key': 'hafermilch',
              'display_name': 'Hafermilch',
              'state': 'disliked',
              'explicit': true,
              'score': -8.0,
              'confidence': 1.0,
              'event_count': 1,
            }),
          ],
          recipes: const [],
          note: '',
        );
        rig.commands.onExtract =
            (_) async => _extraction(
              intent: {
                'intent_type': 'set_preference',
                'confidence': 'high',
                'preference_subject': 'Hafermilch',
                'preference_sentiment': 'like',
              },
              preparation: _prep(
                target: {
                  'product_key': 'hafermilch',
                  'display_name': 'Hafermilch',
                },
              ),
            );
        rig.commands.onExecute =
            (_) async => _executed(
              needId: null,
              prep: _prep(
                target: {
                  'product_key': 'hafermilch',
                  'display_name': 'Hafermilch',
                },
              ),
            );
        await speak(tester, rig);
        await tester.pump(const Duration(milliseconds: 300));

        await tester.tap(find.byKey(const Key('undo-button')));
        await _settle(tester, 12);

        expect(rig.prefs.corrections, [
          (key: 'hafermilch', stance: IngredientStance.dislike),
        ]);
        await _drain(tester);
      },
    );

    testWidgets(
      'no preference Undo is offered when the previous stance cannot be read',
      (tester) async {
        final rig = await _pump(tester);
        rig.prefs.failFetch = serverError();
        rig.commands.onExtract =
            (_) async => _extraction(
              intent: {
                'intent_type': 'set_preference',
                'confidence': 'high',
                'preference_subject': 'Hafermilch',
                'preference_sentiment': 'like',
              },
              preparation: _prep(target: {'product_key': 'hafermilch'}),
            );
        rig.commands.onExecute =
            (_) async => _executed(
              needId: null,
              prep: _prep(target: {'product_key': 'hafermilch'}),
            );
        await speak(tester, rig);

        expect(
          rig.commands.executed,
          hasLength(1),
          reason: 'the preference itself was applied',
        );
        expect(
          rig.undo.visible,
          isFalse,
          reason: 'an Undo that could destroy a prior stance is not offered',
        );
        await _drain(tester);
      },
    );
  });

  group('interpretation cache', () {
    Future<void> speak(WidgetTester tester, _Rig rig) async {
      final gesture = await _holdUntilRecording(tester, rig);
      rig.audio.emitSeconds(1.2);
      await gesture.up();
      await _settle(tester, 14);
    }

    testWidgets(
      'a repeated command reuses the interpretation but ALWAYS executes freshly',
      (tester) async {
        final rig = await _pump(tester);
        await speak(tester, rig);
        await tester.pump(const Duration(seconds: 5));

        await speak(tester, rig);

        expect(
          rig.commands.extracted,
          hasLength(1),
          reason: 'the second meaning came from the cache',
        );
        expect(
          rig.commands.executed,
          hasLength(2),
          reason: 'the side effect is never replayed from cache',
        );
        expect(
          rig.commands.executed[0].idempotencyKey,
          isNot(rig.commands.executed[1].idempotencyKey),
        );
        await _drain(tester);
      },
    );

    testWidgets('the cache is workspace scoped and cleared on logout', (
      tester,
    ) async {
      final rig = await _pump(tester);
      await speak(tester, rig);
      final cache = rig.container.read(resolutionCacheProvider);
      expect(cache.length, greaterThan(0));

      (rig.container.read(sessionControllerProvider.notifier) as _Session)
          .switchWorkspace('ws-2');
      await tester.pump();
      expect(
        rig.container.read(resolutionCacheProvider).length,
        0,
        reason: 'new workspace, empty cache',
      );

      await tester.pump(const Duration(seconds: 5));
      await speak(tester, rig);
      expect(
        rig.commands.extracted,
        hasLength(2),
        reason: 'no leakage across workspaces',
      );

      (rig.container.read(sessionControllerProvider.notifier) as _Session)
          .signOut();
      await tester.pump();
      expect(rig.container.read(resolutionCacheProvider).length, 0);
      await _drain(tester);
    });

    testWidgets(
      'a failing cached interpretation is dropped, never reused blindly',
      (tester) async {
        final rig = await _pump(tester);
        await speak(tester, rig);
        await tester.pump(const Duration(seconds: 5));
        rig.commands.onExecute = (_) async => throw serverError();
        await speak(tester, rig); // cache hit, execute fails
        await tester.pump(const Duration(seconds: 5));

        rig.commands.onExecute = (_) async => _executed();
        await speak(tester, rig);

        expect(
          rig.commands.extracted,
          hasLength(2),
          reason: 'the stale interpretation was invalidated',
        );
        await _drain(tester);
      },
    );
  });

  group('regression: the former unstable confirmation sequence', () {
    Future<void> speak(WidgetTester tester, _Rig rig) async {
      final gesture = await _holdUntilRecording(tester, rig);
      rig.audio.emitSeconds(1.2);
      await gesture.up();
      await _settle(tester, 14);
    }

    void needsConfirmation(_Rig rig) {
      rig.commands.onExtract =
          (_) async => _extraction(
            intent: {'intent_type': 'mark_meal_done', 'confidence': 'high'},
            preparation: _prep(
              status: 'confirmation_required',
              nextAction: 'confirm_then_execute',
            ),
          );
    }

    testWidgets(
      'confirm -> server failure returns to a healthy idle state and the mic works again',
      (tester) async {
        final rig = await _pump(tester);
        needsConfirmation(rig);
        await speak(tester, rig);
        expect(rig.voice.phase, VoicePhase.awaitingConfirmation);

        rig.commands.onExecute = (_) async => throw StateError('boom');
        await tester.tap(find.byKey(const Key('voice-confirm')));
        await _settle(tester, 12);

        expect(rig.voice.phase, VoicePhase.error);
        expect(rig.voice.busy, isFalse, reason: 'no stale busy state');
        expect(rig.undo.visible, isFalse);
        expect(find.textContaining('StateError'), findsNothing);
        expect(find.textContaining('boom'), findsNothing);

        // The failure message fades; the controller is healthy and idle again.
        await tester.pump(const Duration(seconds: 8));
        expect(rig.voice.phase, VoicePhase.idle);

        // ... and a fresh command works end to end.
        rig.commands.onExtract = (_) async => _extraction();
        rig.commands.onExecute = (_) async => _executed();
        await speak(tester, rig);
        expect(rig.voice.phase, VoicePhase.done);
        expect(rig.voice.busy, isFalse);
        await _drain(tester);
      },
    );

    testWidgets('a double tap on the confirmation applies exactly once', (
      tester,
    ) async {
      final rig = await _pump(tester);
      needsConfirmation(rig);
      await speak(tester, rig);

      await tester.tap(find.byKey(const Key('voice-confirm')));
      rig.container.read(voiceCommandControllerProvider.notifier)
        ..confirmPending()
        ..confirmPending();
      await _settle(tester, 14);

      expect(rig.commands.executed, hasLength(1));
      expect(rig.voice.busy, isFalse);
      await _drain(tester);
    });

    testWidgets(
      'cancel, then immediately record again: no leftover pending command',
      (tester) async {
        final rig = await _pump(tester);
        needsConfirmation(rig);
        await speak(tester, rig);
        await tester.tap(find.byKey(const Key('voice-cancel')));
        await _settle(tester);
        expect(rig.voice.phase, VoicePhase.idle);

        rig.commands.onExtract = (_) async => _extraction();
        rig.transcription.nextResult = okTranscript('Zwei Liter Hafermilch');
        await speak(tester, rig);
        expect(rig.commands.executed, hasLength(1));
        expect(
          rig.commands.executed.single.intent.intentType,
          CommandIntentType.addShoppingItem,
          reason: 'the cancelled command was never revived',
        );
        expect(
          rig.container
              .read(voiceCommandControllerProvider.notifier)
              .hasPendingConfirmation,
          isFalse,
        );
        await _drain(tester);
      },
    );

    testWidgets('confirming after logout applies nothing and does not throw', (
      tester,
    ) async {
      final rig = await _pump(tester);
      needsConfirmation(rig);
      await speak(tester, rig);

      (rig.container.read(sessionControllerProvider.notifier) as _Session)
          .signOut();
      await _settle(tester, 6);
      await rig.container
          .read(voiceCommandControllerProvider.notifier)
          .confirmPending();
      await _settle(tester, 6);

      expect(rig.commands.executed, isEmpty);
      expect(rig.voice.phase, VoicePhase.idle);
      expect(tester.takeException(), isNull);
      await _drain(tester);
    });
  });

  group('session changes', () {
    testWidgets(
      'logout while recording aborts the recording and clears voice state',
      (tester) async {
        final rig = await _pump(tester);
        final gesture = await _holdUntilRecording(tester, rig);

        (rig.container.read(sessionControllerProvider.notifier) as _Session)
            .signOut();
        await _settle(tester, 10);

        expect(rig.voice.phase, VoicePhase.idle);
        expect(rig.audio.cancelCount, greaterThanOrEqualTo(1));
        await gesture.cancel();
        await _drain(tester);
      },
    );
  });

  group(
    'FPD-03 A/S2: an execute call with an unknown outcome is retried safely',
    () {
      const sentence = 'Pack zwei Liter Milch auf die Einkaufsliste';
      final milk = {
        'intent_type': 'add_shopping_item',
        'confidence': 'high',
        'item_name': 'Milch',
        'amount': 2,
        'unit': 'l',
      };

      testWidgets(
        'the audited sentence is sent as ONE exact execute request (fakes)',
        (tester) async {
          final rig = await _pump(tester);
          rig.commands.onExtract =
              (_) async => _extraction(intent: milk, provider: 'deterministic');

          unawaited(
            rig.container
                .read(voiceCommandControllerProvider.notifier)
                .runTranscript(sentence),
          );
          await _settle(tester, 8);

          expect(rig.commands.executed, hasLength(1));
          final request = rig.commands.executed.single;
          expect(request.intent.intentType, CommandIntentType.addShoppingItem);
          expect(request.intent.itemName, 'Milch');
          expect(request.intent.amount, 2);
          expect(request.intent.unit, 'l');
          expect(request.source, CommandSource.voice);
          expect(request.confirmed, isFalse);
          await _drain(tester);
        },
      );

      testWidgets('after a timeout the identical retry reuses the SAME key', (
        tester,
      ) async {
        final rig = await _pump(tester);
        rig.commands.onExtract =
            (_) async => _extraction(intent: milk, provider: 'deterministic');
        var calls = 0;
        rig.commands.onExecute = (_) async {
          calls++;
          if (calls == 1) {
            throw const ApiException(
              message: 'x',
              isTimeout: true,
              isConnectionError: true,
            );
          }
          return _executed();
        };
        final voice = rig.container.read(
          voiceCommandControllerProvider.notifier,
        );

        unawaited(voice.runTranscript(sentence));
        await _settle(tester, 8);
        // never claims "nothing changed" when the server may have committed
        expect(find.textContaining('nicht sicher'), findsOneWidget);
        expect(find.textContaining('Es wurde nichts geändert'), findsNothing);

        unawaited(voice.runTranscript(sentence));
        await _settle(tester, 8);

        expect(rig.commands.executed, hasLength(2));
        expect(
          rig.commands.executed[1].idempotencyKey,
          rig.commands.executed[0].idempotencyKey,
          reason: 'a committed first attempt must be replayed, not duplicated',
        );
        await _drain(tester);
      });

      testWidgets('after the retry succeeded the next command gets a NEW key', (
        tester,
      ) async {
        final rig = await _pump(tester);
        rig.commands.onExtract =
            (_) async => _extraction(intent: milk, provider: 'deterministic');
        var calls = 0;
        rig.commands.onExecute = (_) async {
          calls++;
          if (calls == 1) {
            throw const ApiException(message: 'x', isConnectionError: true);
          }
          return _executed();
        };
        final voice = rig.container.read(
          voiceCommandControllerProvider.notifier,
        );

        unawaited(voice.runTranscript(sentence)); // unknown outcome
        await _settle(tester, 8);
        unawaited(voice.runTranscript(sentence)); // retry, same key, success
        await _settle(tester, 8);
        await _drain(tester);
        unawaited(
          voice.runTranscript(sentence),
        ); // a deliberate, separate command
        await _settle(tester, 8);

        final keys =
            rig.commands.executed.map((r) => r.idempotencyKey).toList();
        expect(keys, hasLength(3));
        expect(keys[1], keys[0]);
        expect(keys[2], isNot(keys[0]));
        await _drain(tester);
      });

      testWidgets('a definitive server error does not pin the key', (
        tester,
      ) async {
        final rig = await _pump(tester);
        rig.commands.onExtract =
            (_) async => _extraction(intent: milk, provider: 'deterministic');
        var calls = 0;
        rig.commands.onExecute = (_) async {
          calls++;
          if (calls == 1) throw serverError();
          return _executed();
        };
        final voice = rig.container.read(
          voiceCommandControllerProvider.notifier,
        );

        unawaited(voice.runTranscript(sentence));
        await _settle(tester, 8);
        unawaited(voice.runTranscript(sentence));
        await _settle(tester, 8);

        expect(
          rig.commands.executed[1].idempotencyKey,
          isNot(rig.commands.executed[0].idempotencyKey),
        );
        await _drain(tester);
      });
    },
  );
}
