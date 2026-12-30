import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

void main() {
  const root = 'android/app/src/main';
  String read(String path) => File('$root/$path').readAsStringSync();

  test('Normale en ronde launcher gebruiken dezelfde adaptieve lagen', () {
    final manifest = read('AndroidManifest.xml');
    for (final name in ['icon', 'roundIcon']) {
      expect(manifest, contains('android:$name="@mipmap/omi_launcher"'));
    }
    for (final api in [26, 33]) {
      final xml = read('res/mipmap-anydpi-v$api/omi_launcher.xml');
      expect(xml, contains('<adaptive-icon'));
      expect(
        xml,
        contains('<background android:drawable="@drawable/omi_background"'),
      );
      expect(xml, contains('<foreground android:drawable="@drawable/notulen"'));
      if (api == 33) {
        expect(
          xml,
          contains('<monochrome android:drawable="@drawable/notulen"'),
        );
      }
    }
    expect(
      read('res/drawable/omi_background.xml'),
      contains('android:shape="rectangle"'),
    );
    expect(read('res/mipmap-anydpi/omi_launcher.xml'), contains('<vector'));
  });

  test('Alle vijf balkjes passen binnen de veilige cirkel van 66 dp', () {
    final xml = read('res/drawable/notulen.xml');
    expect(xml, isNot(contains('fillColor')));
    final width = double.parse(
      RegExp(r'strokeWidth="([0-9.]+)"').firstMatch(xml)![1]!,
    );
    final bars = RegExp(r'M(\d+),(\d+)V(\d+)').allMatches(xml);
    expect(bars, hasLength(5));
    for (final bar in bars) {
      final dx = double.parse(bar[1]!) - 54;
      for (final index in [2, 3]) {
        final dy = double.parse(bar[index]!) - 54;
        expect(math.sqrt(dx * dx + dy * dy) + width / 2, lessThan(33));
      }
    }
  });
}
