import 'dart:io';

import 'package:decent_bench/app/app_metadata.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('app metadata version', () {
    test('matches the pubspec version', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final match = RegExp(
        r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+)(?:\+[0-9]+)?\s*$',
        multiLine: true,
      ).firstMatch(pubspec);

      expect(
        match,
        isNotNull,
        reason: 'pubspec.yaml must declare a semantic version',
      );
      expect(
        kDecentBenchVersion,
        match!.group(1),
        reason:
            'kDecentBenchVersion drives --version, the About dialog, quality '
            'reports, and theme compatibility. Keep it in sync with '
            'pubspec.yaml.',
      );
    });

    test('desktop runner fallback version matches the app version', () {
      final runnerRc = File('windows/runner/Runner.rc');
      if (!runnerRc.existsSync()) {
        return;
      }
      expect(
        runnerRc.readAsStringSync(),
        contains('#define VERSION_AS_STRING "$kDecentBenchVersion"'),
        reason:
            'The Windows runner fallback version must match '
            'kDecentBenchVersion.',
      );
    });
  });
}
