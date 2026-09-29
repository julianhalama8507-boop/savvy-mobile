import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:savvy/core/audio/audio_capture_controller.dart';
import 'package:savvy/core/audio/wav_encoder.dart';

import 'support/fake_voice.dart';

/// The single microphone lifecycle controller behind every voice entry
/// point. Uses a fake recorder seam — no microphone, no platform channel.
void main() {
  late FakeAudioRecorderBackend backend;
  late ProviderContainer container;

  ProviderContainer build(FakeAudioRecorderBackend b) {
    final c = ProviderContainer(
      overrides: [audioRecorderBackendProvider.overrideWithValue(b)],
    );
    // autoDispose provider — keep it alive for the duration of the test.
    c.listen(audioCaptureControllerProvider, (_, _) {});
    addTearDown(c.dispose);
    return c;
  }

  AudioCaptureController controllerOf(ProviderContainer c) =>
      c.read(audioCaptureControllerProvider.notifier);
  AudioCaptureState stateOf(ProviderContainer c) =>
      c.read(audioCaptureControllerProvider);

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  setUp(() {
    backend = FakeAudioRecorderBackend();
    container = build(backend);
  });

  group('permission', () {
    test('starts idle and never asks for permission on its own', () {
      expect(stateOf(container).status, AudioCaptureStatus.idle);
      expect(backend.permissionRequests, isEmpty);
      expect(backend.startCount, 0);
    });

    test('granted → requests permission once on the tap and records', () async {
      await controllerOf(container).start();

      expect(backend.permissionRequests, [true]);
      expect(backend.startCount, 1);
      expect(stateOf(container).status, AudioCaptureStatus.recording);
    });

    test(
      'denied → permissionDenied state, the recorder is never started',
      () async {
        backend.permissionGranted = false;

        await controllerOf(container).start();

        expect(stateOf(container).status, AudioCaptureStatus.permissionDenied);
        expect(backend.startCount, 0);
      },
    );

    test('can be retried after a denial', () async {
      backend.permissionGranted = false;
      await controllerOf(container).start();
      backend.permissionGranted = true;

      await controllerOf(container).start();

      expect(stateOf(container).status, AudioCaptureStatus.recording);
    });

    test(
      'unsupported platform (web) → unsupported, start is a no-op',
      () async {
        final web = FakeAudioRecorderBackend(supported: false);
        final c = build(web);

        expect(stateOf(c).status, AudioCaptureStatus.unsupported);
        await controllerOf(c).start();

        expect(web.permissionRequests, isEmpty);
        expect(web.startCount, 0);
        expect(stateOf(c).status, AudioCaptureStatus.unsupported);
      },
    );
  });

  group('start / stop', () {
    test(
      'stop returns a real RIFF/WAVE recording with the right MIME type',
      () async {
        await controllerOf(container).start();
        backend.emitSeconds(1);
        await settle();

        final audio = await controllerOf(container).stop();

        expect(audio, isNotNull);
        expect(audio!.mimeType, 'audio/wav');
        expect(audio.filename, 'voice.wav');
        expect(String.fromCharCodes(audio.bytes.sublist(0, 4)), 'RIFF');
        expect(String.fromCharCodes(audio.bytes.sublist(8, 12)), 'WAVE');
        expect(audio.bytes.length, 44 + 32000);
        expect(audio.duration, const Duration(seconds: 1));
        expect(backend.stopCount, 1);
        expect(stateOf(container).status, AudioCaptureStatus.idle);
      },
    );

    test('stop without a recording is a no-op', () async {
      expect(await controllerOf(container).stop(), isNull);
      expect(backend.stopCount, 0);
    });

    test('a recording that is too short is rejected, never uploaded', () async {
      await controllerOf(container).start();
      backend.emitSeconds(0.1);
      await settle();

      final audio = await controllerOf(container).stop();

      expect(audio, isNull);
      expect(stateOf(container).status, AudioCaptureStatus.error);
      expect(stateOf(container).errorMessage, contains('zu kurz'));
    });

    test('a recorder failure at start surfaces an error and releases the '
        'recorder', () async {
      backend.failStartWith = StateError('mic busy');

      await controllerOf(container).start();

      expect(stateOf(container).status, AudioCaptureStatus.error);
      expect(stateOf(container).errorMessage, isNotNull);
      expect(backend.cancelCount, 1);
    });

    test('a stream error mid-recording fails the take instead of returning '
        'partial audio', () async {
      await controllerOf(container).start();
      backend.emitSeconds(1);
      backend.emitError();
      await settle();

      final audio = await controllerOf(container).stop();

      expect(audio, isNull);
      expect(stateOf(container).status, AudioCaptureStatus.error);
    });

    test('a failed take can be dismissed and retried', () async {
      backend.failStartWith = StateError('mic busy');
      await controllerOf(container).start();
      backend.failStartWith = null;

      await controllerOf(container).start();

      expect(stateOf(container).status, AudioCaptureStatus.recording);
    });
  });

  group('cancel + cleanup', () {
    test('cancel discards the audio and calls the recorder cancel', () async {
      await controllerOf(container).start();
      backend.emitSeconds(2);
      await settle();

      await controllerOf(container).cancel();

      expect(backend.cancelCount, 1);
      expect(backend.stopCount, 0);
      expect(stateOf(container).status, AudioCaptureStatus.idle);
      expect(stateOf(container).audio, isNull);
    });

    test('a cancelled take never leaks into the next recording', () async {
      await controllerOf(container).start();
      backend.emitSeconds(3);
      await settle();
      await controllerOf(container).cancel();

      await controllerOf(container).start();
      backend.emitSeconds(1);
      await settle();
      final audio = await controllerOf(container).stop();

      expect(
        audio!.bytes.length,
        44 + 32000,
        reason: 'only the second take\'s audio may be present',
      );
    });

    test('disposing while recording cancels the recorder (no background '
        'recording)', () async {
      await controllerOf(container).start();
      backend.emitSeconds(1);
      await settle();

      container.dispose();

      expect(backend.cancelCount, 1);
    });

    test('disposing while idle does not touch the recorder', () async {
      container.dispose();

      expect(backend.cancelCount, 0);
      expect(backend.stopCount, 0);
    });
  });

  group('double-tap protection', () {
    test('two rapid start() calls open exactly one recording and one '
        'permission request', () async {
      backend.permissionGate = Completer<void>();

      final first = controllerOf(container).start();
      final second = controllerOf(container).start();
      backend.permissionGate!.complete();
      await Future.wait([first, second]);

      expect(backend.permissionRequests.length, 1);
      expect(backend.startCount, 1);
      expect(stateOf(container).status, AudioCaptureStatus.recording);
    });

    test('start() while already recording is ignored', () async {
      await controllerOf(container).start();

      await controllerOf(container).start();

      expect(backend.startCount, 1);
    });

    test('two rapid stop() calls produce one recording', () async {
      await controllerOf(container).start();
      backend.emitSeconds(1);
      await settle();

      final results = await Future.wait([
        controllerOf(container).stop(),
        controllerOf(container).stop(),
      ]);

      expect(results.where((r) => r != null).length, 1);
      expect(backend.stopCount, 1);
    });
  });

  group('privacy', () {
    test('RecordedAudio never prints its audio payload', () {
      final audio = RecordedAudio(
        bytes: Uint8List.fromList(List.filled(64, 7)),
        duration: const Duration(seconds: 2),
      );

      expect(audio.toString(), isNot(contains('7, 7')));
      expect(audio.toString(), contains('64 bytes'));
    });
  });

  group('encodePcm16AsWav', () {
    test('writes a canonical 44-byte PCM header', () {
      final wav = encodePcm16AsWav(
        Uint8List.fromList([1, 2, 3, 4]),
        sampleRate: 16000,
        channels: 1,
      );
      final view = ByteData.sublistView(wav);

      expect(wav.length, 48);
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(view.getUint32(4, Endian.little), 40); // 36 + data length
      expect(String.fromCharCodes(wav.sublist(8, 16)), 'WAVEfmt ');
      expect(view.getUint16(20, Endian.little), 1); // PCM
      expect(view.getUint16(22, Endian.little), 1); // mono
      expect(view.getUint32(24, Endian.little), 16000);
      expect(view.getUint32(28, Endian.little), 32000); // byte rate
      expect(view.getUint16(34, Endian.little), 16);
      expect(String.fromCharCodes(wav.sublist(36, 40)), 'data');
      expect(view.getUint32(40, Endian.little), 4);
      expect(wav.sublist(44), [1, 2, 3, 4]);
    });
  });
}
