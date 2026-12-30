import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omi_notulen/main.dart';

import 'widget_test.dart' show sample, testCatalogue;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<Data> calls;
  late String history;
  late Data selection;
  late Data retry;
  late Data account;
  late String preferences;
  setUp(() {
    calls = [];
    history = '[]';
    selection = {};
    retry = {};
    account = {};
    preferences = '{}';
    messenger.setMockMethodCallHandler(channel, (c) async {
      switch (c.method) {
        case 'state':
          return {'active': false, 'info': 'Niet verbonden', 'ms': 0};
        case 'list':
          return jsonEncode([
            {
              ...sample,
              'entries': [
                {'text': 'privégeheim', 'ms': 1},
              ],
            },
          ]);
        case 'health':
          return jsonEncode(testCatalogue);
        case 'accounts':
          account = jsonDecode(c.arguments['text']);
          return jsonEncode(testCatalogue);
        case 'setPreferences':
          preferences = c.arguments['text'];
          return true;
        case 'chats':
          return history;
        case 'saveChats':
          history = c.arguments['text'];
          return true;
        case 'chat':
          calls.add(jsonDecode(c.arguments['text']));
          return jsonEncode({'answer': 'Antwoord ${calls.length}'});
        case 'nextModels':
          selection = jsonDecode(c.arguments['text']);
          return true;
        case 'retry':
          retry = Data.from(c.arguments);
          return null;
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets('Opnamen en eerdere AI-chats als losse en gecombineerde bron', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(340, 760);
    addTearDown(t.view.reset);
    Future<void> label(String s) => tap(t, find.text(s).last);
    Future<void> ask(String s) async {
      await t.enterText(find.byType(TextField).last, s);
      await t.pumpAndSettle();
      await tap(t, find.byTooltip('Versturen'));
      expect(find.text('Antwoord ${calls.length}'), findsOneWidget);
    }

    await t.pumpWidget(const Notulen(initialMode: ThemeMode.dark));
    await t.pumpAndSettle();
    await label('Chat');
    await label('Bronnen kiezen');
    await label('Proef');
    await label('Gebruik 1 bron');
    await ask('Wat is besproken?');
    expect(
      calls.first['sources'].single['text'],
      '[00:15] Eva stuurt het budget.',
    );
    expect(jsonEncode(calls), isNot(contains('privégeheim')));
    await tap(t, find.text('deepseek-flash · DeepSeek').first);
    await label('gpt-4.1-mini · Werk (OpenAI)');
    await ask('En verder?');
    expect(calls.last['model'], 'work:gpt-4.1-mini');
    expect(calls.last['turns'].single['answer'], 'Antwoord 1');
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(const Notulen());
    await t.pumpAndSettle();
    await label('Chat');
    await label('Bronnen kiezen');
    await label('Wat is besproken?');
    await label('Gebruik 1 bron');
    await ask('Wat zei het vorige model?');
    expect(calls.last['sources'].single['kind'], 'Chat');
    expect(calls.last['sources'].single['text'], contains('Antwoord 2'));
    expect(jsonEncode(calls.last), isNot(contains('Eva stuurt')));
    await tap(t, find.byTooltip('Nieuwe chat'));
    await label('Proef');
    await label('Wat is besproken?');
    await label('Gebruik 2 bronnen');
    await ask('Vergelijk');
    expect(calls.last['sources'], hasLength(2));
    expect(calls.last['turns'], isEmpty);
    await tap(t, find.byTooltip('Chatgeschiedenis'));
    await label('Wat is besproken?');
    expect(find.text('Antwoord 2'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'Apart audiomodel en notulen kiezen en alleen tekst opnieuw verwerken',
    (t) async {
      Future<void> label(String s) => tap(t, find.text(s).last);
      await t.pumpWidget(const Notulen());
      await t.pumpAndSettle();
      await t.drag(find.byType(ListView).first, const Offset(0, -400));
      await t.pumpAndSettle();
      await label('Modellen voor deze opname');
      await label('Whisper small · Eigen VPS');
      await label('gpt-transcribe · Werk (OpenAI)');
      await label('deepseek-flash · DeepSeek');
      await label('deepseek-v4-pro · DeepSeek');
      await label('Gebruik voor deze opname');
      expect(selection, {
        'audioModel': 'work:gpt-transcribe',
        'notesModel': 'deepseek:deepseek-v4-pro',
      });
      await label('Proef');
      await label('Modellen');
      await label('deepseek-flash · DeepSeek');
      await label('gpt-4.1-mini · Werk (OpenAI)');
      await label('Verwerken');
      expect(retry, {'id': 'demo', 'notesModel': 'work:gpt-4.1-mini'});
      await label('Modellen');
      await label('Audio opnieuw uitschrijven');
      await label('Whisper small · Eigen VPS');
      await label('gpt-transcribe · Werk (OpenAI)');
      await label('Verwerken');
      expect(retry['audioModel'], 'work:gpt-transcribe');
      await label('Stel een vraag');
      expect(find.text('Proef'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Nieuwe sleutel verlaat het formulier maar komt niet in lokale instellingen',
    (t) async {
      await t.pumpWidget(const Notulen());
      await t.pumpAndSettle();
      await tap(t, find.text('Instellingen'));
      await t.drag(find.byType(ListView).first, const Offset(0, -650));
      await t.pumpAndSettle();
      await tap(t, find.text('API-sleutel toevoegen').last);
      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await t.enterText(fields.first, 'Project');
      await t.enterText(fields.last, 'mock-key-only-123');
      await tap(t, find.text('Opslaan'));
      expect(account['key'], 'mock-key-only-123');
      expect(account['name'], 'Project');
      expect(account['provider'], 'DeepSeek');
      expect(preferences, isNot(contains('mock-key')));
      await t.pumpWidget(const SizedBox());
    },
  );
}
