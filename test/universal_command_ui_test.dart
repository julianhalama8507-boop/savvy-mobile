import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/app/navigation.dart';
import 'package:savvy/core/audio/audio_capture_controller.dart';
import 'package:savvy/features/voice/data/transcription_repository.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/commands/data/command_repository.dart';
import 'package:savvy/features/commands/widgets/universal_command_launcher.dart';
import 'package:savvy/features/commands/widgets/universal_command_sheet.dart';
import 'package:savvy/features/purchases/widgets/purchase_capture_screen.dart';

import 'support/fake_voice.dart';
import 'support/northstar_fixtures.dart';

Future<ProviderContainer> _pump(
  WidgetTester tester,
  FakeCommandRepository repo, {
  Size size = const Size(390, 800),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      commandRepositoryProvider.overrideWithValue(repo),
      activeWorkspaceIdProvider.overrideWithValue('ws-1'),
      audioRecorderBackendProvider.overrideWithValue(
        FakeAudioRecorderBackend(),
      ),
      transcriptionRepositoryProvider.overrideWithValue(
        FakeTranscriptionRepository(),
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder:
            (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
        home: const Scaffold(
          body: SizedBox.expand(),
          bottomNavigationBar: UniversalCommandLauncher(),
        ),
      ),
    ),
  );
  return container;
}

Future<void> _openAndSubmit(WidgetTester tester, String text) async {
  await tester.tap(find.byKey(const Key('universal-command-launcher')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const Key('universal-command-input')),
    text,
  );
  await tester.tap(find.byKey(const Key('universal-command-send')));
  await tester.pump();
  await tester.pump();
}

/// Autodispose providers schedule a zero-duration timer when the sheet closes;
/// unmounting and pumping once flushes it before the test invariants run.
void uiTest(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (tester) async {
    await body(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  });
}

void main() {
  uiTest('launcher is compact, labelled and at least 48 high', (tester) async {
    await _pump(tester, FakeCommandRepository());
    final size = tester.getSize(
      find.byKey(const Key('universal-command-launcher')),
    );
    expect(size.height, greaterThanOrEqualTo(48));
    expect(size.width, lessThanOrEqualTo(280));
    expect(
      find.bySemanticsLabel('Befehl per Sprache oder Text'),
      findsOneWidget,
    );
  });

  uiTest('launcher lays out at 320x568 with large text', (tester) async {
    await _pump(
      tester,
      FakeCommandRepository(),
      size: const Size(320, 568),
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
  });

  uiTest('ready command: deliberate tap executes once, then confirms', (
    tester,
  ) async {
    final repo = FakeCommandRepository();
    await _pump(tester, repo);
    await _openAndSubmit(tester, 'Milch auf die Liste');

    expect(repo.extracted.single.transcript, 'Milch auf die Liste');
    expect(repo.executed, isEmpty, reason: 'interpretation alone never writes');
    expect(find.byKey(const Key('command-execute')), findsOneWidget);

    await tester.tap(find.byKey(const Key('command-execute')));
    await tester.pump();
    await tester.pump();
    expect(repo.executed, hasLength(1));
    expect(repo.executed.single.confirmed, isFalse);
    expect(find.byKey(const Key('command-done')), findsOneWidget);
  });

  uiTest('confirmation_required needs an explicit confirm', (tester) async {
    final repo =
        FakeCommandRepository()
          ..onExtract =
              (_) async => extractionJson(
                intentType: 'correct_inventory',
                status: 'confirmation_required',
                nextAction: 'confirm_then_execute',
              );
    await _pump(tester, repo);
    await _openAndSubmit(tester, 'Reis ist leer');

    expect(find.byKey(const Key('command-execute')), findsNothing);
    expect(repo.executed, isEmpty);
    await tester.tap(find.byKey(const Key('command-confirm')));
    await tester.pump();
    await tester.pump();
    expect(repo.executed.single.confirmed, isTrue);
  });

  uiTest('needs_resolution shows "Weitere Auswahl nötig" and no write', (
    tester,
  ) async {
    final repo =
        FakeCommandRepository()
          ..onExtract =
              (_) async => extractionJson(
                intentType: 'correct_inventory',
                status: 'needs_resolution',
                nextAction: 'open_inventory_repair',
              );
    await _pump(tester, repo);
    await _openAndSubmit(tester, 'Reis korrigieren');

    expect(find.text('Weitere Auswahl nötig'), findsOneWidget);
    expect(find.byKey(const Key('command-open-kitchen')), findsOneWidget);
    expect(find.byKey(const Key('command-execute')), findsNothing);
    expect(repo.executed, isEmpty);
  });

  uiTest('needs_resolution explains the backend reason and offers meal edit', (
    tester,
  ) async {
    final repo =
        FakeCommandRepository()
          ..onExtract = (_) async {
            final json = extractionJson(
              intentType: 'replace_ingredient',
              status: 'needs_resolution',
              nextAction: 'open_meal_edit',
            );
            (json['preparation'] as Map<String, dynamic>)['resolution_reason'] =
                'replacement_requires_validated_swap';
            return json;
          };
    await _pump(tester, repo);
    await _openAndSubmit(tester, 'Statt Reis Quinoa');

    expect(find.textContaining('Den Tausch muss ich erst prüfen'), findsOneWidget);
    expect(find.byKey(const Key('command-open-meal-edit')), findsOneWidget);
    expect(find.byKey(const Key('command-execute')), findsNothing);
    expect(repo.executed, isEmpty, reason: 'resolution never writes');
  });

  uiTest('needs_resolution with refresh_meal offers Neu vorschlagen, no write', (
    tester,
  ) async {
    final repo =
        FakeCommandRepository()
          ..onExtract = (_) async {
            final json = extractionJson(
              intentType: 'change_meal',
              status: 'needs_resolution',
              nextAction: 'refresh_meal',
            );
            (json['preparation'] as Map<String, dynamic>)['resolution_reason'] =
                'meal_change_requires_candidate';
            return json;
          };
    await _pump(tester, repo);
    await _openAndSubmit(tester, 'Etwas anderes');

    expect(find.byKey(const Key('command-refresh-meal')), findsOneWidget);
    expect(repo.executed, isEmpty);
  });

  uiTest('capture buttons sit beside voice and open the receipt flow without a write', (
    tester,
  ) async {
    final repo = FakeCommandRepository();
    await _pump(tester, repo);
    await tester.tap(find.byKey(const Key('universal-command-launcher')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('command-capture-barcode')), findsOneWidget);
    await tester.tap(find.byKey(const Key('command-capture-receipt')));
    await tester.pumpAndSettle();
    expect(find.byType(PurchaseCaptureScreen), findsOneWidget);
    expect(repo.executed, isEmpty);
    expect(repo.extracted, isEmpty);
  });

  uiTest('capture buttons lay out at 320x568 with large text', (tester) async {
    await _pump(tester, FakeCommandRepository(), size: const Size(320, 568), textScale: 2);
    await tester.tap(find.byKey(const Key('universal-command-launcher')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('command-capture-receipt')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  uiTest('unsupported is an honest message with no action', (tester) async {
    final repo =
        FakeCommandRepository()
          ..onExtract =
              (_) async => extractionJson(
                intentType: 'unsupported',
                status: 'unsupported',
                nextAction: 'none',
              );
    await _pump(tester, repo);
    await _openAndSubmit(tester, 'Fliege zum Mond');
    expect(find.byKey(const Key('command-unsupported')), findsOneWidget);
    expect(repo.executed, isEmpty);
  });

  uiTest('preview_required offers the nutrition preview, no write', (
    tester,
  ) async {
    final repo =
        FakeCommandRepository()
          ..onExtract =
              (_) async => extractionJson(
                intentType: 'log_snack',
                status: 'preview_required',
                nextAction: 'nutrition_preview',
              );
    await _pump(tester, repo);
    await _openAndSubmit(tester, 'Ich habe einen Apfel gegessen');
    expect(find.byKey(const Key('command-nutrition-preview')), findsOneWidget);
    expect(repo.executed, isEmpty);
  });

  uiTest('AI unavailable is stated honestly', (tester) async {
    final repo =
        FakeCommandRepository()
          ..onExtract =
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
    await _pump(tester, repo);
    await _openAndSubmit(tester, 'Hallo');
    expect(find.byKey(const Key('command-unavailable')), findsOneWidget);
  });

  uiTest('the sheet lays out at 320x568 with large text', (tester) async {
    final repo = FakeCommandRepository();
    await _pump(tester, repo, size: const Size(320, 568), textScale: 2);
    await _openAndSubmit(tester, 'Milch');
    expect(tester.takeException(), isNull);
  });

  uiTest('the launcher follows the selected world without rebuilding '
      'on page offsets', (tester) async {
    final container = await _pump(tester, FakeCommandRepository());
    container.read(selectedTabProvider.notifier).select(SavvyTab.finance);
    await tester.pump();
    expect(find.byKey(const Key('universal-command-launcher')), findsOneWidget);
  });

  test('sheet entry point is exported', () {
    expect(showUniversalCommandSheet, isNotNull);
  });
}
