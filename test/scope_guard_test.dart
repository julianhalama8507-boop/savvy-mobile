import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Source-level guards for the signed "no scope regression" contract. They scan
/// the real app sources, so a forbidden pattern cannot slip back in unnoticed.
List<File> _dartFiles(String root) =>
    Directory(root)
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();

String _stripComments(String source) => source
    .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '')
    .split('\n')
    .where((l) => !l.trimLeft().startsWith('//'))
    .join('\n');

void main() {
  final lib = _dartFiles('lib');

  Iterable<String> offenders(Pattern pattern, {bool code = true}) sync* {
    for (final file in lib) {
      final raw = file.readAsStringSync();
      final text = code ? _stripComments(raw) : raw;
      if (text.contains(pattern)) yield file.path.replaceAll('\\', '/');
    }
  }

  test('no bottom navigation anywhere in the app', () {
    expect(offenders('BottomNavigationBar'), isEmpty);
    expect(offenders('NavigationBar('), isEmpty);
    expect(offenders('bottomNavigationBar:'), isEmpty);
    expect(offenders('NavigationRail'), isEmpty);
  });

  test('no Rive runtime or asset', () {
    final pubspec = File('pubspec.yaml').readAsStringSync().toLowerCase();
    expect(
      RegExp(r'(^|[^a-z_])rive(:|_flutter|\s)').hasMatch(pubspec),
      isFalse,
    );
    expect(offenders(RegExp(r'package:rive|RiveAnimation|\.riv\b')), isEmpty);
  });

  test('Flutter never talks to an LLM provider or holds a provider secret', () {
    for (final file in lib) {
      final text = _stripComments(file.readAsStringSync());
      for (final needle in [
        'api.openai.com',
        'api.anthropic.com',
        'generativelanguage.googleapis.com',
        'OPENAI_API_KEY',
        'ANTHROPIC_API_KEY',
        RegExp(r'sk-[A-Za-z0-9]{20,}'),
      ]) {
        expect(
          text.contains(needle),
          isFalse,
          reason: '${file.path} references $needle',
        );
      }
    }
  });

  test('the header carries no removed chips', () {
    final header = File('lib/app/global_header.dart').readAsStringSync();
    expect(header.contains('Kein Kochen'), isFalse);
    expect(header.contains('Unterwegs'), isFalse);
    expect(header.contains('POLAWARE'), isTrue);
  });

  test('the old command launcher / pill / sheet are gone', () {
    expect(offenders('UniversalCommandLauncher'), isEmpty);
    expect(offenders('UniversalCommandSheet'), isEmpty);
    expect(offenders('Sprich oder tippe', code: false), isEmpty);
    expect(
      File(
        'lib/features/commands/widgets/universal_command_launcher.dart',
      ).existsSync(),
      isFalse,
    );
  });

  test(
    'the Undo handle is the only rollback surface (no generic rollback call)',
    () {
      expect(offenders(RegExp(r"'/[a-z/_{}$]*rollback")), isEmpty);
      expect(offenders(RegExp(r"'/[a-z/_{}$]*undo-any")), isEmpty);
    },
  );

  test(
    'no hard-coded user or workspace identity in the capture / undo code',
    () {
      for (final path in [
        'lib/features/capture',
        'lib/features/undo',
        'lib/core/cache',
      ]) {
        for (final file in _dartFiles(path)) {
          final text = _stripComments(file.readAsStringSync());
          expect(
            RegExp(r"workspaceId\s*[:=]\s*'[^']+'").hasMatch(text),
            isFalse,
            reason: file.path,
          );
        }
      }
    },
  );
}
