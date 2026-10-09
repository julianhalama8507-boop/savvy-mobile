import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/audio/audio_capture_controller.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/availability/state/availability_controller.dart';
import 'package:savvy/features/calories/data/calories_repository.dart';
import 'package:savvy/features/calories/models/calories_models.dart';
import 'package:savvy/features/calories/widgets/ai_log_sheet.dart';
import 'package:savvy/features/kitchen/data/inventory_repository.dart';
import 'package:savvy/features/kitchen/models/inventory_models.dart';
import 'package:savvy/features/kitchen/widgets/kitchen_audit_sheet.dart';
import 'package:savvy/features/onboarding/premium/screens/inventory_genesis_screen.dart';
import 'package:savvy/features/today/data/today_repository.dart';
import 'package:savvy/features/voice/data/transcription_repository.dart';

import 'calories_controller_test.dart'
    show FakeCaloriesRepository, FakeTodayRepository;
import 'kitchen_audit_test.dart' show FakeInventoryRepository;
import 'support/fake_availability_controller.dart';
import 'support/fake_session_controller.dart';
import 'support/fake_voice.dart';

/// End-to-end voice flows (POL-57 voice capture): speech → transcript →
/// the EXISTING domain extraction → the SAME editable review as typed text
/// → explicit confirm. Recorder + transcription are fakes; the extraction
/// and persistence repositories are the same fakes the typed-text tests use,
/// which proves voice adds no second extraction/confirmation path.
void main() {
  late FakeAudioRecorderBackend backend;
  late FakeTranscriptionRepository transcription;

  setUp(() {
    backend = FakeAudioRecorderBackend();
    transcription = FakeTranscriptionRepository();
  });

  List<Override> voiceOverrides() => [
    audioRecorderBackendProvider.overrideWithValue(backend),
    transcriptionRepositoryProvider.overrideWithValue(transcription),
  ];

  /// mic tap → ~1 s of audio → stop → let the whole chain settle.
  Future<void> speak(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('voice-mic-button')));
    await tester.pump();
    await tester.pump();
    backend.emitSeconds(1);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('voice-stop-button')));
    await tester.pumpAndSettle();
  }

  group('Ernährung — voice → the same editable Nutrition Draft review', () {
    Future<void> openSheet(
      WidgetTester tester,
      FakeCaloriesRepository caloriesRepo,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...voiceOverrides(),
            caloriesRepositoryProvider.overrideWithValue(caloriesRepo),
            todayRepositoryProvider.overrideWithValue(FakeTodayRepository()),
            fakeSessionOverride,
            activeWorkspaceIdProvider.overrideWithValue('ws-voice-nutrition'),
            activeUserIdProvider.overrideWithValue(1),
            availabilityControllerProvider.overrideWith(
              FakeAvailabilityController.new,
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder:
                    (context) => ElevatedButton(
                      onPressed: () => showAiLogSheet(context),
                      child: const Text('open'),
                    ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('the mic is a real control (no longer a decorative icon) '
        'with the idle prompt', (tester) async {
      await openSheet(tester, FakeCaloriesRepository());

      expect(find.byKey(const ValueKey('voice-mic-button')), findsOneWidget);
      expect(find.text('Sprich deine Mahlzeit ein'), findsOneWidget);
    });

    testWidgets('speech → transcript is passed into the Nutrition Draft '
        'extraction → editable estimate → nothing logged yet', (tester) async {
      const spoken = 'Ich hatte 250 Gramm Skyr, eine Banane und 30 Gramm Whey.';
      transcription.nextResult = okTranscript(spoken);
      final repo =
          FakeCaloriesRepository()
            ..nextDraft = const NutritionLogDraftResult(
              description: '250 g Skyr, Banane, 30 g Whey',
              kcal: 420,
              proteinG: 62,
              carbsG: 40,
              fatG: 3,
              status: 'ok',
              provider: 'openai',
              degraded: false,
              requestId: 'req-voice-1',
            );
      await openSheet(tester, repo);

      await speak(tester);

      // The audio went to the transcribe endpoint, the transcript went into
      // the EXISTING draft extraction — exactly once.
      expect(transcription.uploaded.length, 1);
      expect(repo.extractDraftCallCount, 1);
      expect(repo.extractDraftCalls.single['transcript'], spoken);
      expect(
        repo.extractDraftCalls.single['workspaceId'],
        'ws-voice-nutrition',
      );
      // The same review card typed text produces.
      expect(find.text('KI-SCHÄTZUNG – BITTE KURZ PRÜFEN'), findsOneWidget);
      expect(find.text('420'), findsOneWidget);
      // No persistence before the explicit confirm.
      expect(repo.logCallCount, 0);
      expect(repo.logs, isEmpty);
    });

    testWidgets('edit + Loggen persists once through the canonical log '
        'path, exactly like typed text', (tester) async {
      transcription.nextResult = okTranscript('250 g Skyr');
      final repo =
          FakeCaloriesRepository()
            ..nextDraft = const NutritionLogDraftResult(
              description: '250 g Skyr',
              kcal: 130,
              proteinG: 20,
              carbsG: 8,
              fatG: 0.5,
              status: 'ok',
              provider: 'openai',
              degraded: false,
              requestId: 'req-voice-2',
            );
      await openSheet(tester, repo);
      await speak(tester);

      await tester.ensureVisible(find.widgetWithText(TextField, '130'));
      await tester.enterText(find.widgetWithText(TextField, '130'), '145');
      await tester.ensureVisible(find.text('Loggen'));
      await tester.tap(find.text('Loggen'));
      await tester.pumpAndSettle();

      expect(repo.logCallCount, 1);
      expect(repo.logs.single.calories, 145);
      expect(repo.logs.single.source, 'voice_audit');
      expect(
        repo.extractDraftCallCount,
        1,
        reason: 'confirming must not re-run extraction',
      );
    });

    testWidgets('the transcript stays visible/editable in the text field', (
      tester,
    ) async {
      transcription.nextResult = okTranscript('zwei Eier und Toast');
      await openSheet(tester, FakeCaloriesRepository());

      await speak(tester);

      expect(find.text('zwei Eier und Toast'), findsOneWidget);
    });

    testWidgets('a transcription failure never runs an extraction or logs '
        'anything, and typing still works', (tester) async {
      transcription.nextResult = const TranscriptionResult(
        transcript: '',
        status: 'unavailable',
        provider: 'unavailable',
        degraded: true,
        errorCode: 'ai_disabled',
        requestId: 'req-x',
      );
      final repo = FakeCaloriesRepository();
      await openSheet(tester, repo);

      await speak(tester);

      expect(repo.extractDraftCallCount, 0);
      expect(repo.logCallCount, 0);
      expect(find.byKey(const ValueKey('voice-notice')), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, '250 g Skyr');
      await tester.tap(find.text('Schätzung anfordern'));
      await tester.pumpAndSettle();
      expect(repo.extractDraftCallCount, 1);
    });

    testWidgets('cancelling a recording extracts and logs nothing', (
      tester,
    ) async {
      final repo = FakeCaloriesRepository();
      await openSheet(tester, repo);

      await tester.tap(find.byKey(const ValueKey('voice-mic-button')));
      await tester.pump();
      await tester.pump();
      backend.emitSeconds(1);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('voice-cancel-button')));
      await tester.pumpAndSettle();

      expect(backend.cancelCount, 1);
      expect(transcription.uploaded, isEmpty);
      expect(repo.extractDraftCallCount, 0);
      expect(repo.logCallCount, 0);
    });

    testWidgets('permission denied leaves the sheet fully usable by text', (
      tester,
    ) async {
      backend.permissionGranted = false;
      await openSheet(tester, FakeCaloriesRepository());

      await tester.tap(find.byKey(const ValueKey('voice-mic-button')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Mikrofon-Zugriff'), findsOneWidget);
      expect(find.text('Schätzung anfordern'), findsOneWidget);
    });
  });

  group('Kitchen — voice → the same editable Kitchen Audit candidates', () {
    Future<void> openSheet(
      WidgetTester tester,
      FakeInventoryRepository repo, {
      ValueChanged<int>? onItemsSaved,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...voiceOverrides(),
            inventoryRepositoryProvider.overrideWithValue(repo),
            activeWorkspaceIdProvider.overrideWithValue('ws-voice-kitchen'),
            activeUserIdProvider.overrideWithValue(1),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder:
                    (context) => ElevatedButton(
                      onPressed:
                          () => showKitchenAuditSheet(
                            context,
                            onItemsSaved: onItemsSaved,
                          ),
                      child: const Text('open'),
                    ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    const spoken =
        'Ich habe Reis, vier Bananen, Milch und ungefähr 500 Gramm Hähnchen.';

    FakeInventoryRepository repoWithCandidates() =>
        FakeInventoryRepository()
          ..nextResult = const KitchenAuditExtractionResult(
            items: [
              KitchenAuditCandidate(itemName: 'Reis'),
              KitchenAuditCandidate(
                itemName: 'Bananen',
                quantity: 4,
                unit: 'Stk',
              ),
              KitchenAuditCandidate(itemName: 'Milch'),
              KitchenAuditCandidate(
                itemName: 'Hähnchen',
                quantity: 500,
                unit: 'g',
              ),
            ],
            provider: 'openai',
            degraded: false,
            requestId: 'req-kitchen-voice',
          );

    testWidgets('the mic is a real control with Kitchen wording', (
      tester,
    ) async {
      await openSheet(tester, FakeInventoryRepository());

      expect(find.byKey(const ValueKey('voice-mic-button')), findsOneWidget);
      expect(find.text('Sprich deinen Bestand ein'), findsOneWidget);
    });

    testWidgets('speech → transcript is passed into the Kitchen Audit '
        'extraction → editable candidates → nothing persisted yet', (
      tester,
    ) async {
      transcription.nextResult = okTranscript(spoken);
      final repo = repoWithCandidates();
      await openSheet(tester, repo);

      await speak(tester);

      expect(transcription.uploaded.length, 1);
      expect(repo.runKitchenAuditCallCount, 1);
      expect(repo.runKitchenAuditCalls.single['transcript'], spoken);
      expect(
        repo.runKitchenAuditCalls.single['workspaceId'],
        'ws-voice-kitchen',
      );
      expect(find.text('Alles übernehmen'), findsOneWidget);
      expect(find.text('Reis'), findsOneWidget);
      expect(find.text('Hähnchen'), findsOneWidget);
      expect(
        repo.addItemCalls,
        isEmpty,
        reason: 'no inventory write before the explicit confirm',
      );
    });

    testWidgets('"Alles übernehmen" persists the reviewed candidates through '
        'the canonical inventory path and reports the count', (tester) async {
      transcription.nextResult = okTranscript(spoken);
      final repo = repoWithCandidates();
      final saved = <int>[];
      await openSheet(tester, repo, onItemsSaved: saved.add);
      await speak(tester);

      // Reis and Milch were named without an amount: the review shows
      // "Menge fehlt" and refuses to persist until the user supplies one.
      await tester.ensureVisible(find.text('Alles übernehmen'));
      await tester.tap(find.text('Alles übernehmen'));
      await tester.pumpAndSettle();
      expect(repo.addItemCalls, isEmpty);
      expect(saved, isEmpty);

      // TextField 0 is the transcript; then name/amount/unit per row.
      await tester.enterText(find.byType(TextField).at(2), '500'); // Reis
      await tester.enterText(find.byType(TextField).at(3), 'g');
      await tester.enterText(find.byType(TextField).at(8), '1'); // Milch
      await tester.enterText(find.byType(TextField).at(9), 'l');
      await tester.ensureVisible(find.text('Alles übernehmen'));
      await tester.tap(find.text('Alles übernehmen'));
      await tester.pumpAndSettle();

      expect(repo.addItemCalls.length, 4);
      expect(saved, [4]);
      expect(find.text('4 Artikel gespeichert.'), findsOneWidget);
    });

    testWidgets('a cancelled recording sends nothing to extraction', (
      tester,
    ) async {
      final repo = repoWithCandidates();
      await openSheet(tester, repo);

      await tester.tap(find.byKey(const ValueKey('voice-mic-button')));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('voice-cancel-button')));
      await tester.pumpAndSettle();

      expect(transcription.uploaded, isEmpty);
      expect(repo.runKitchenAuditCallCount, 0);
      expect(repo.addItemCalls, isEmpty);
    });
  });

  group('Onboarding Inventory Genesis — the same Kitchen voice primitive', () {
    testWidgets('offers voice input and is a gate: there is no "Später"', (
      tester,
    ) async {
      await tester.pumpWidget(
        _GenesisHarness.app(FakeInventoryRepository(), backend, transcription),
      );
      await tester.pump();

      expect(
        find.byKey(const ValueKey('genesis-voice-button')),
        findsOneWidget,
      );
      expect(find.text('Später'), findsNothing);
    });

    testWidgets('voice → Kitchen Audit sheet → confirm counts real saved '
        'items on the Genesis screen', (tester) async {
      transcription.nextResult = okTranscript(
        'Ich habe Reis und vier Bananen.',
      );
      final repo =
          _PersistingInventory()
            ..nextResult = const KitchenAuditExtractionResult(
              items: [
                KitchenAuditCandidate(itemName: 'Reis'),
                KitchenAuditCandidate(
                  itemName: 'Bananen',
                  quantity: 4,
                  unit: 'Stk',
                ),
              ],
              provider: 'openai',
              degraded: false,
              requestId: 'req-genesis',
            );
      await tester.pumpWidget(
        _GenesisHarness.app(repo, backend, transcription),
      );
      await tester.pump();

      await tester.ensureVisible(
        find.byKey(const ValueKey('genesis-voice-button')),
      );
      await tester.tap(find.byKey(const ValueKey('genesis-voice-button')));
      await tester.pumpAndSettle();
      expect(find.text('Bestand erkennen'), findsOneWidget);

      await speak(tester);
      expect(
        repo.addItemCalls,
        isEmpty,
        reason: 'nothing persisted before the explicit confirm',
      );
      // Reis has no stated amount: the user supplies a real one first.
      final sheetFields = find.descendant(
        of: find.byType(KitchenAuditSheet),
        matching: find.byType(TextField),
      );
      await tester.enterText(sheetFields.at(2), '500');
      await tester.enterText(sheetFields.at(3), 'g');
      await tester.ensureVisible(find.text('Alles übernehmen'));
      await tester.tap(find.text('Alles übernehmen'));
      await tester.pumpAndSettle();

      expect(repo.addItemCalls.length, 2);
      // Close the sheet; the Genesis screen now reports the real count.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      // The gate counts what the SERVER holds (here: the two confirmed saves).
      expect(find.text('2 Artikel gespeichert.'), findsOneWidget);
      final next = tester.widget<FilledButton>(
        find.byKey(const ValueKey('genesis-continue')),
      );
      expect(next.onPressed, isNotNull);
    });
  });
}

/// A repository whose inventory read reflects what was actually persisted -
/// the Genesis gate trusts the server count, not a local counter.
class _PersistingInventory extends FakeInventoryRepository {
  @override
  Future<List<InventoryItem>> fetchInventory(
    String workspaceId, {
    String? ownerFilter,
  }) async {
    fetchInventoryCallCount++;
    return [
      for (final (i, call) in addItemCalls.indexed)
        InventoryItem.fromJson({
          'id': i + 1,
          'item_name': call['itemName'],
          'amount': call['amount'],
          'unit': call['unit'],
        }),
    ];
  }
}

/// Onboarding Inventory Genesis exposes the SAME Kitchen voice primitive —
/// no third recorder, no separate extraction.
class _GenesisHarness {
  static Widget app(
    FakeInventoryRepository repo,
    FakeAudioRecorderBackend backend,
    FakeTranscriptionRepository transcription,
  ) => ProviderScope(
    overrides: [
      audioRecorderBackendProvider.overrideWithValue(backend),
      transcriptionRepositoryProvider.overrideWithValue(transcription),
      inventoryRepositoryProvider.overrideWithValue(repo),
      fakeSessionOverride,
      activeWorkspaceIdProvider.overrideWithValue('ws-genesis'),
      activeUserIdProvider.overrideWithValue(1),
    ],
    child: const MaterialApp(home: InventoryGenesisScreen()),
  );
}
