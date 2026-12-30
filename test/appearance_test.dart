import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omi_notulen/main.dart';

import 'widget_test.dart' show sample, testCatalogue;

void main() {
  testWidgets('Systeem volgt Android, eigen keuze blijft na herstart', (
    tester,
  ) async {
    final platform = tester.binding.platformDispatcher;
    platform.platformBrightnessTestValue = Brightness.light;
    addTearDown(platform.clearPlatformBrightnessTestValue);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? saved;
    messenger.setMockMethodCallHandler(channel, (c) async {
      switch (c.method) {
        case 'theme':
          return saved;
        case 'setTheme':
          saved = c.arguments['text'];
          return null;
        case 'list':
          return '[]';
        case 'health':
          return jsonEncode(testCatalogue);
        case 'state':
          return {'active': false, 'info': 'Niet verbonden', 'ms': 0};
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Brightness current() =>
        Theme.of(tester.element(find.byType(Home))).brightness;
    Future<void> tap(String label) async {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(Notulen(initialMode: await loadTheme()));
    await tester.pumpAndSettle();
    expect(current(), Brightness.light);
    await tap('Instellingen');
    platform.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(current(), Brightness.dark);
    await tap('Licht');
    expect(saved, 'light');
    expect(current(), Brightness.light);
    await tap('Donker');
    expect(saved, 'dark');
    expect(current(), Brightness.dark);
    await tester.pumpWidget(const SizedBox());
    platform.platformBrightnessTestValue = Brightness.light;
    await tester.pumpWidget(Notulen(initialMode: await loadTheme()));
    await tester.pumpAndSettle();
    expect(current(), Brightness.dark);
    await tap('Instellingen');
    await tap('Systeem');
    expect(saved, 'system');
    expect(current(), Brightness.light);
    await tester.pumpWidget(const SizedBox());
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('Vergadermenu in ${mode.name}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(340, 820);
      addTearDown(tester.view.reset);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      bool working = false;
      messenger.setMockMethodCallHandler(channel, (c) async {
        calls.add(c.method);
        switch (c.method) {
          case 'retry':
            working = true;
            return null;
          case 'list':
            return jsonEncode([
              {...sample, if (working) 'status': 'notes'},
            ]);
          case 'health':
            return jsonEncode(testCatalogue);
          case 'state':
            return {'active': false, 'info': 'Niet verbonden', 'ms': 0};
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(Notulen(initialMode: mode));
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Archief'));
      await tap(find.text('Proef'));
      final more = find.byTooltip('Meer opties');
      await tap(more);
      expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
      await tap(find.text('Titel wijzigen'));
      await tap(find.text('Annuleren'));
      await tap(more);
      await tap(find.text('Verwijderen'));
      expect(find.text('Vergadering verwijderen?'), findsOneWidget);
      await tap(find.text('Annuleren'));
      expect(calls, isNot(contains('delete')));
      await tap(more);
      await tester.tap(find.text('Nieuwe notulen maken'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Verwerken'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(calls, contains('retry'));
      await tester.tap(more);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Nieuwe notulen maken'), findsNothing);
      expect(find.text('Titel wijzigen'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
