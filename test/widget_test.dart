import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omi_notulen/main.dart';

void main() {
  test('duration and source references', () {
    expect(duration(3605000), '01:00:05');
    expect(exportText(sample), contains('Budget · Eva · vrijdag [00:15]'));
  });
  test('Volledige tekst, privégegevens en oude markeringen', () {
    final entry = meetingEntries(sample).single;
    expect(entry['ms'], 2000);
    expect(entry['mark'], 0);
    expect(fragment(sample['segments'], 45000), hasLength(1));
    expect(fragment(sample['segments'], 45001), isEmpty);
    final m = {
      ...sample,
      'entries': [
        {'text': 'privégeheim', 'ms': 123},
      ],
    };
    expect(fullTranscript(m['segments']), '[00:15] Eva stuurt het budget.');
    expect(exportText(m), isNot(contains('privégeheim')));
  });

  test('Spraak schuift door, stilte loopt uit en pauze wist de golf', () {
    final history = WaveHistory();
    expect(history.push(0), isFalse);
    history.push(1);
    expect(history.sample(0, .5), .5);
    history.push(0);
    expect(history.sample(1, 1), 1);
    expect(history.sample(0, 1), closeTo(.34, .001));
    for (int i = 0; i < 145; i++) {
      history.push(0);
    }
    expect(history.push(0), isFalse);
    expect(history.values, everyElement(0));
    history.push(3);
    expect(history.values.first, 1);
    history.clear();
    expect(history.values, everyElement(0));
  });

  testWidgets('De golf meet voor de opname en stopt bij pauze', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var reads = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'level');
      reads++;
      return .8;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Widget wave(bool live) => MaterialApp(home: AudioWave(live: live));
    await tester.pumpWidget(wave(true));
    await tester.pump(const Duration(milliseconds: 45));
    await tester.pump(const Duration(milliseconds: 15));
    final paint = tester.widget<CustomPaint>(
      find.byWidgetPredicate((w) => w is CustomPaint && w.painter is Wave),
    );
    final painter = paint.painter! as Wave;
    expect(painter.history.values.first, closeTo(.64, .001));
    expect(reads, 1);
    await tester.pumpWidget(wave(false));
    await tester.pump(const Duration(milliseconds: 200));
    expect(painter.history.values.first, 0);
    expect(reads, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Omi-knop start, markeert en stopt met dubbelklik', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 900);
    addTearDown(tester.view.reset);
    var state = <String, dynamic>{
      'active': true,
      'live': true,
      'ready': true,
      'button': false,
      'info': 'Verbonden',
      'battery': 80,
      'ms': 0,
      'recording': false,
      'marks': 0,
    };
    String draft = '';
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c.method);
      switch (c.method) {
        case 'state':
          return state;
        case 'list':
          return '[]';
        case 'health':
          return jsonEncode(testCatalogue);
        case 'draftTitle':
          draft = c.arguments['text'];
          return null;
        default:
          return null;
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const Notulen());
    await tester.pumpAndSettle();
    final hint = find.textContaining('om de opname te starten');
    expect(hint, findsNothing);
    state['button'] = true;
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(hint, findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Weekoverleg');
    expect(draft, 'Weekoverleg');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    state = {
      ...state,
      'meetingId': 'new',
      'recording': true,
      'ms': 3000,
      'marks': 1,
    };
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(calls, isNot(contains('begin')));
    expect(find.text('Opname loopt'), findsOneWidget);
    expect(find.text('Markeer (1)'), findsOneWidget);
    expect(find.text('Stop opname'), findsOneWidget);
    expect(hint, findsNothing);
    expect(find.textContaining('twee keer snel om te stoppen'), findsOneWidget);
    state = {...state, 'paused': true};
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.textContaining('Druk twee keer snel'), findsOneWidget);
    state = {
      ...state,
      'stoppedByButton': 'new',
      'meetingId': '',
      'recording': false,
      'paused': false,
      'ms': 0,
      'marks': 0,
    };
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(hint, findsOneWidget);
    expect(find.text('Opname gestopt via je Omi.'), findsOneWidget);
    expect(calls, isNot(contains('stop')));
    expect(find.text('Weekoverleg'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  for (final width in [340.0, 412.0]) {
    testWidgets('Opnemen en terugluisteren $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 820);
      addTearDown(tester.view.reset);
      final history = <String>[];
      final actions = <String, dynamic>{};
      final state = <String, dynamic>{
        'device': 'Omi',
        'info': 'Niet verbonden',
        'active': false,
        'live': false,
        'ready': false,
        'battery': -1,
        'ms': 0,
      };
      final list = <Data>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        history.add(call.method);
        actions[call.method] = call.arguments;
        switch (call.method) {
          case 'state':
            return state;
          case 'health':
            return jsonEncode(testCatalogue);
          case 'list':
            return jsonEncode(list);
          case 'connect':
            state.addAll({
              'live': true,
              'active': true,
              'ready': true,
              'battery': 73,
              'info': 'Verbonden',
            });
            break;
          case 'begin':
            state.addAll({'recording': true, 'ms': 12000, 'marks': 0});
            break;
          case 'mark':
            state['marks'] = 1;
            return 12000;
          case 'entry':
            return true;
          case 'chatgpt':
          case 'copyTranscript':
            return 'copied';
          case 'stop':
            state['recording'] = false;
            list.add(sample);
            return sample['id'];
        }
        return null;
      });
      await tester.pumpWidget(const Notulen());
      await tester.pumpAndSettle();
      Future<void> tap(String text) async {
        await tester.ensureVisible(find.text(text).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text(text).first);
        await tester.pumpAndSettle();
      }

      await tap('Omi verbinden');
      await tap('Start vergadering');
      expect(actions['begin']['autoTitle'], true);
      await tap('Markeer (0)');
      expect(history, contains('mark'));
      await tap('Privénotitie toevoegen');
      await tester.enterText(find.byType(TextFormField).last, 'Eigen idee');
      await tester.pumpAndSettle();
      await tap('Opslaan');
      expect(actions['entry']['ms'], 12000);
      expect(actions['entry']['text'], 'Eigen idee');
      await tap('Pauze');
      expect(history, contains('pause'));
      await tap('Stop opname');
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Samenvatting'), findsOneWidget);
      await tap('Budget · Eva · vrijdag');
      expect(history, contains('play'));
      expect(find.text('Hoofdstukken'), findsOneWidget);
      await tap('Momenten');
      expect(find.text('Budget besproken'), findsOneWidget);
      await tap('00:00 – 00:32');
      expect(actions['play']['end'], 32000);
      await tap('Transcript');
      await tester.drag(find.byType(ListView).last, const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(find.text('Eva stuurt het budget.'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).last, 'geen treffers');
      await tester.pumpAndSettle();
      await tap('Volledig transcript kopiëren');
      await tap('Open in ChatGPT');
      for (final name in ['chatgpt', 'copyTranscript']) {
        expect(actions[name]['text'], '[00:15] Eva stuurt het budget.');
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap('Archief');
      expect(find.text('Proef'), findsOneWidget);
      await tap('Instellingen');

      await tap('API-sleutel toevoegen');
      await tap('Annuleren');
      await tester.pumpWidget(const SizedBox());
      messenger.setMockMethodCallHandler(channel, null);
    });
  }
}

final Data sample = {
  'id': 'demo',
  'date': 100000,
  'title': 'Proef',
  'marks': [2000],
  'gaps': [],
  'audio': true,
  'ms': 60000,
  'status': 'done',
  'segments': [
    {'ms': 15000, 'text': 'Eva stuurt het budget.'},
  ],
  'notes': {
    'summary': 'Een proef.',
    'chapters': [
      {'ref': 1, 'title': 'Begroting'},
    ],
    'highlights': [
      {'id': 1, 'text': 'Budget besproken'},
    ],
    'actions': [
      {'text': 'Budget', 'owner': 'Eva', 'due': 'vrijdag', 'ref': 1},
    ],
    'questions': [],
    'decisions': [],
  },
};

const testCatalogue = {
  'accounts': [
    {'id': 'deepseek', 'provider': 'DeepSeek', 'name': 'DeepSeek'},
    {'id': 'work', 'provider': 'OpenAI', 'name': 'Werk'},
  ],
  'providers': {
    'DeepSeek': {
      'audio': [],
      'text': ['deepseek-flash', 'deepseek-v4-pro'],
    },
    'OpenAI': {
      'audio': ['gpt-transcribe'],
      'text': ['gpt-4.1-mini'],
    },
  },
};
