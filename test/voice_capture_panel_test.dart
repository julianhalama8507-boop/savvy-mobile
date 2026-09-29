import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/audio/audio_capture_controller.dart';
import 'package:savvy/core/network/api_exception.dart';
import 'package:savvy/features/auth/state/session_controller.dart';
import 'package:savvy/features/voice/data/transcription_repository.dart';
import 'package:savvy/features/voice/widgets/voice_capture_panel.dart';

import 'support/fake_voice.dart';

/// The shared voice control: mic → record → stop/cancel → transcribe →
/// transcript callback. Everything platform-specific is behind the
/// [FakeAudioRecorderBackend] seam.
void main() {
  late FakeAudioRecorderBackend backend;
  late FakeTranscriptionRepository transcription;
  late List<String> transcripts;

  Widget app({bool enabled = true}) => ProviderScope(
        overrides: [
          audioRecorderBackendProvider.overrideWithValue(backend),
          transcriptionRepositoryProvider.overrideWithValue(transcription),
          activeWorkspaceIdProvider.overrideWithValue('ws-voice-test'),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: VoiceCapturePanel(
              enabled: enabled,
              onTranscript: transcripts.add,
            ),
          ),
        ),
      );

  Future<void> tapMic(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('voice-mic-button')));
    await tester.pump();
    await tester.pump();
  }

  /// Records ~1 s of audio and taps stop, returning once the panel has
  /// finished (or is waiting on the gated upload).
  Future<void> recordAndStop(WidgetTester tester) async {
    await tapMic(tester);
    backend.emitSeconds(1);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('voice-stop-button')));
    await tester.pump();
    await tester.pump();
    await tester.pump();
  }

  setUp(() {
    backend = FakeAudioRecorderBackend();
    transcription = FakeTranscriptionRepository();
    transcripts = [];
  });

  group('idle', () {
    testWidgets('shows a real, labelled mic control and does not touch the '
        'recorder or ask for permission by itself', (tester) async {
      await tester.pumpWidget(app());

      expect(find.byKey(const ValueKey('voice-mic-button')), findsOneWidget);
      expect(find.text('Sprich deine Mahlzeit ein'), findsOneWidget);
      expect(backend.permissionRequests, isEmpty);
      expect(backend.startCount, 0);
    });

    testWidgets('web / unsupported → honest message instead of a dead mic',
        (tester) async {
      backend.supported = false;
      await tester.pumpWidget(app());

      expect(find.byKey(const ValueKey('voice-mic-button')), findsNothing);
      expect(
        find.text('Sprachaufnahme ist in der installierten App verfügbar.'),
        findsOneWidget,
      );
    });

    testWidgets('disabled while the owner is busy', (tester) async {
      await tester.pumpWidget(app(enabled: false));

      await tester.tap(find.byKey(const ValueKey('voice-mic-button')));
      await tester.pump();

      expect(backend.permissionRequests, isEmpty);
    });
  });

  group('permission', () {
    testWidgets('denied → clear guidance, no recording, no upload',
        (tester) async {
      backend.permissionGranted = false;
      await tester.pumpWidget(app());

      await tapMic(tester);

      expect(find.textContaining('Mikrofon-Zugriff'), findsOneWidget);
      expect(find.byKey(const ValueKey('voice-stop-button')), findsNothing);
      expect(backend.startCount, 0);
      expect(transcription.uploaded, isEmpty);
      // The mic is available again so the user can retry or type instead.
      expect(find.byKey(const ValueKey('voice-mic-button')), findsOneWidget);
    });
  });

  group('recording states', () {
    testWidgets('tapping the mic requests permission and shows the recording '
        'state with Stopp + Abbrechen', (tester) async {
      await tester.pumpWidget(app());

      await tapMic(tester);

      expect(backend.permissionRequests, [true]);
      expect(find.text('Aufnahme läuft'), findsOneWidget);
      expect(find.byKey(const ValueKey('voice-stop-button')), findsOneWidget);
      expect(find.byKey(const ValueKey('voice-cancel-button')), findsOneWidget);
      expect(find.byKey(const ValueKey('voice-mic-button')), findsNothing);
    });

    testWidgets('shows elapsed recording time', (tester) async {
      await tester.pumpWidget(app());
      await tapMic(tester);

      await tester.pump(const Duration(seconds: 3));

      expect(find.text('0:03'), findsOneWidget);
    });

    testWidgets('a recorder error at start shows an error, never a fake '
        'recording', (tester) async {
      backend.failStartWith = StateError('mic busy');
      await tester.pumpWidget(app());

      await tapMic(tester);

      expect(find.byKey(const ValueKey('voice-notice')), findsOneWidget);
      expect(find.byKey(const ValueKey('voice-stop-button')), findsNothing);
    });

    testWidgets('double-tapping the mic starts exactly one recording',
        (tester) async {
      backend.permissionGate = Completer<void>();
      await tester.pumpWidget(app());

      final mic = find.byKey(const ValueKey('voice-mic-button'));
      await tester.tap(mic);
      await tester.pump();
      // The panel swapped to its working state — a second tap has no target.
      expect(mic, findsNothing);
      backend.permissionGate!.complete();
      await tester.pump();
      await tester.pump();

      expect(backend.permissionRequests.length, 1);
      expect(backend.startCount, 1);
    });
  });

  group('transcription', () {
    testWidgets('stop → "Transkribiere …" → the audio hits the transcribe '
        'repository and the transcript is delivered', (tester) async {
      transcription
        ..gate = Completer<void>()
        ..nextResult = okTranscript('250 Gramm Skyr und eine Banane');
      await tester.pumpWidget(app());

      await recordAndStop(tester);

      expect(find.text('Transkribiere …'), findsOneWidget);
      expect(transcripts, isEmpty, reason: 'nothing delivered mid-flight');
      transcription.gate!.complete();
      await tester.pump();
      await tester.pump();

      expect(transcripts, ['250 Gramm Skyr und eine Banane']);
      expect(transcription.workspaces, ['ws-voice-test']);
      final audio = transcription.uploaded.single;
      expect(audio.mimeType, 'audio/wav');
      expect(String.fromCharCodes(audio.bytes.sublist(0, 4)), 'RIFF');
      expect(find.byKey(const ValueKey('voice-mic-button')), findsOneWidget);
    });

    testWidgets('an upload error shows the safe message and delivers nothing',
        (tester) async {
      transcription.failWith =
          const ApiException(message: 'Server kaputt.', statusCode: 500);
      await tester.pumpWidget(app());

      await recordAndStop(tester);

      expect(find.text('Server kaputt.'), findsOneWidget);
      expect(transcripts, isEmpty);
      expect(find.byKey(const ValueKey('voice-mic-button')), findsOneWidget);
    });

    testWidgets('a non-API failure is a calm generic message', (tester) async {
      transcription.failWith = StateError('boom');
      await tester.pumpWidget(app());

      await recordAndStop(tester);

      expect(find.textContaining('nicht verarbeitet'), findsOneWidget);
      expect(transcripts, isEmpty);
    });

    testWidgets('transcription unavailable (no provider key) is reported '
        'honestly, never as guessed text', (tester) async {
      transcription.nextResult = const TranscriptionResult(
        transcript: '',
        status: 'unavailable',
        provider: 'unavailable',
        degraded: true,
        errorCode: 'ai_disabled',
        requestId: 'req-x',
      );
      await tester.pumpWidget(app());

      await recordAndStop(tester);

      expect(find.textContaining('nicht konfiguriert'), findsOneWidget);
      expect(transcripts, isEmpty);
    });

    testWidgets('a provider timeout says so and offers typing',
        (tester) async {
      transcription.nextResult = const TranscriptionResult(
        transcript: '',
        status: 'unavailable',
        provider: 'openai',
        degraded: true,
        errorCode: 'ai_timeout',
        requestId: 'req-x',
      );
      await tester.pumpWidget(app());

      await recordAndStop(tester);

      expect(find.textContaining('nicht rechtzeitig'), findsOneWidget);
      expect(transcripts, isEmpty);
    });

    testWidgets('an ok response with blank text is "nothing understood", '
        'not a delivered empty transcript', (tester) async {
      transcription.nextResult = okTranscript('   ');
      await tester.pumpWidget(app());

      await recordAndStop(tester);

      expect(find.textContaining('nichts verstehen'), findsOneWidget);
      expect(transcripts, isEmpty);
    });
  });

  group('cancel + lifecycle', () {
    testWidgets('Abbrechen really cancels: nothing is uploaded or delivered',
        (tester) async {
      await tester.pumpWidget(app());
      await tapMic(tester);
      backend.emitSeconds(2);
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('voice-cancel-button')));
      await tester.pump();
      await tester.pump();

      expect(backend.cancelCount, 1);
      expect(backend.stopCount, 0);
      expect(transcription.uploaded, isEmpty);
      expect(transcripts, isEmpty);
      expect(find.byKey(const ValueKey('voice-mic-button')), findsOneWidget);
    });

    testWidgets('leaving the foreground while recording cancels the take '
        '(no background recording)', (tester) async {
      await tester.pumpWidget(app());
      await tapMic(tester);
      backend.emitSeconds(1);
      await tester.pump();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.pump();
      // Frames are suspended while paused; the user sees the result on
      // returning to the app.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();

      expect(backend.cancelCount, 1);
      expect(transcription.uploaded, isEmpty);
      expect(find.textContaining('in den Hintergrund'), findsOneWidget);
      expect(find.byKey(const ValueKey('voice-mic-button')), findsOneWidget);
    });

    testWidgets('closing the panel mid-recording releases the recorder',
        (tester) async {
      await tester.pumpWidget(app());
      await tapMic(tester);
      backend.emitSeconds(1);
      await tester.pump();

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(backend.cancelCount, 1);
      expect(transcription.uploaded, isEmpty);
    });

    testWidgets('the maximum duration stops the take and transcribes it',
        (tester) async {
      await tester.pumpWidget(app());
      await tapMic(tester);
      backend.emitSeconds(1);
      await tester.pump();

      await tester.pump(AudioCaptureController.maxDuration);
      await tester.pump();
      await tester.pump();
      await tester.pump();

      expect(backend.stopCount, 1);
      expect(transcription.uploaded.length, 1);
      expect(transcripts, ['Ich hatte 250 Gramm Skyr.']);
    });
  });
}
