import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

part 'moments.dart';
part 'appearance.dart';
part 'models.dart';
part 'chat.dart';

const ink = Color(0xff142f29),
    lime = Color(0xffcbf783),
    bg = Color(0xfff5f6ef),
    pale = Color(0xffe6ebdf);
const channel = MethodChannel('notulen');
const gap = SizedBox(height: 16);
const small = SizedBox(height: 8);
const strong = TextStyle(
  fontSize: 18,
  fontWeight: FontWeight.w700,
  letterSpacing: -.45,
);
typedef Data = Map<String, dynamic>;

String two(int n) => n.toString().padLeft(2, '0');
String duration(int ms, {bool full = false}) {
  final d = Duration(milliseconds: ms);
  return [
    if (full || d.inHours > 0) two(d.inHours),
    two(d.inMinutes % 60),
    two(d.inSeconds % 60),
  ].join(':');
}

String date(DateTime d, {bool day = false}) {
  const months = [
    'januari',
    'februari',
    'maart',
    'april',
    'mei',
    'juni',
    'juli',
    'augustus',
    'september',
    'oktober',
    'november',
    'december',
  ];
  const days = [
    'Maandag',
    'Dinsdag',
    'Woensdag',
    'Donderdag',
    'Vrijdag',
    'Zaterdag',
    'Zondag',
  ];
  return day
      ? '${days[d.weekday - 1]} ${d.day} ${months[d.month - 1]}'
      : '${d.day} ${months[d.month - 1]} · ${two(d.hour)}:${two(d.minute)}';
}

const labels = {
  'queue': 'Wacht op upload',
  'working': 'Transcriptie bezig',
  'notes': 'Notulen maken',
  'key': 'Kies een model voor notulen',
  'audioKey': 'Controleer de sleutel voor audio',
  'audioError': 'Audioverwerking mislukt',
  'transcript': 'Transcript klaar',
  'badKey': 'Controleer API-sleutel',
  'credit': 'Controleer API-saldo',
  'retry': 'Wacht op verbinding',
  'notesError': 'Notulen mislukt',
  'error': 'Transcriptie mislukt',
  'silent': 'Geen spraak gevonden',
  'done': 'Gereed',
};
bool busy(Data m) =>
    ['queue', 'working', 'notes', 'retry'].contains(m['status']);
String exportText(Data m) {
  final b = StringBuffer(
    '# ${m['title']}\n\n${date(DateTime.fromMillisecondsSinceEpoch(m['date']))}\n',
  );
  final n = m['notes'];
  if (n != null) {
    b.writeln('\n${n["summary"]}');
    headings.forEach((key, label) {
      if (n[key].isEmpty) return;
      b.writeln('\n## $label');
      for (final item in n[key]) {
        b.writeln(
          '- ${itemText(item)} [${duration(m['segments'][item['ref'] - 1]['ms'])}]',
        );
      }
    });
  }
  b.writeln('\n## Transcript');
  for (final s in m['segments'] ?? []) {
    b.writeln('${duration(s['ms'])}  ${s['text']}');
  }
  return b.toString();
}

const headings = {
  'decisions': 'Besluiten',
  'actions': 'Actiepunten',
  'questions': 'Open vragen',
};
String itemText(dynamic item) => [
  item['text'],
  item['owner'],
  item['due'],
].where((x) => x != null && x != '').join(' · ');
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(Notulen(initialMode: await loadTheme()));
}

class Home extends StatefulWidget {
  const Home({super.key, required this.mode, required this.onThemeChanged});
  final ThemeMode mode;
  final ValueChanged<ThemeMode> onThemeChanged;
  @override
  State<Home> createState() => _Home();
}

class _Home extends State<Home> with WidgetsBindingObserver {
  int tab = 0;
  Data device = {};
  List<Data> sessions = [];
  final updates = ValueNotifier<int>(0);
  final title = TextEditingController();
  String query = '';
  Timer? poll, listPoll;
  bool polling = false, listing = false, pending = false;
  _Catalogue catalogue = _Catalogue({});
  Data defaults = {}, next = {};
  Data get choices => next.isEmpty ? defaults : next;
  bool? keySet;
  final chat = _ChatData();
  int revision = 0;
  bool initialized = false;
  String health = 'Verbinding testen…';
  bool get recording => device['recording'] == true;
  bool get active => device['active'] == true;
  bool get ready => device['ready'] == true;
  bool get live => device['live'] == true;
  bool get paused => device['paused'] == true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    refresh();
    initialize();
    startTimers();
  }

  void startTimers() {
    poll?.cancel();
    listPoll?.cancel();
    poll = Timer.periodic(
      const Duration(milliseconds: 330),
      (_) => readDevice(),
    );
    listPoll = Timer.periodic(const Duration(seconds: 4), (_) {
      if (sessions.any(busy)) readList();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      startTimers();
      refresh();
      refreshNext();
      check();
    }
    if (state == AppLifecycleState.paused) {
      poll?.cancel();
      listPoll?.cancel();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    poll?.cancel();
    listPoll?.cancel();
    title.dispose();
    chat.question.dispose();
    updates.dispose();
    super.dispose();
  }

  void message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<dynamic> send(String name, [Data args = const {}]) async {
    try {
      return await channel.invokeMethod(name, args);
    } on PlatformException catch (e) {
      message(e.message ?? 'Probeer opnieuw');
      return null;
    }
  }

  Future<void> readDevice() async {
    if (polling) return;
    polling = true;
    try {
      final d = await send('state');
      if (!mounted || d == null) return;
      final was = recording;
      final previousId = device['meetingId'];
      final next = Data.from(d);
      if (!active &&
          !recording &&
          device['info'] == next['info'] &&
          next['active'] != true &&
          next['playing'] != true &&
          device['playing'] != true &&
          next['position'] == device['position']) {
        return;
      }
      setState(() => device = next);
      updates.value++;
      if (!was && recording) {
        title.clear();
        this.next = {};
        if (tab != 0) message('Opname gestart via je Omi.');
      }
      if (was && !recording) {
        if (previousId != null &&
            previousId != '' &&
            next['stoppedByButton'] == previousId) {
          message('Opname gestopt via je Omi.');
        }
        readList();
      }
    } finally {
      polling = false;
    }
  }

  Future<void> readList() async {
    if (listing) return;
    listing = true;
    try {
      final r = await send('list');
      if (mounted && r != null) {
        setState(() => sessions = List<Data>.from(jsonDecode(r)));
        updates.value++;
      }
    } finally {
      listing = false;
    }
  }

  Future<void> refresh() async {
    await Future.wait([readDevice(), readList()]);
  }

  Future<void> refreshNext() async {
    final prefs = jsonDecode(await send('preferences') ?? '{}') as Data;
    if (mounted) setState(() => next = prefs['next'] ?? {});
  }

  Future<void> initialize() async {
    final prefs = jsonDecode(await send('preferences') ?? '{}') as Data;
    final threads = jsonDecode(await send('chats') ?? '[]');
    if (!mounted) return;
    setState(() {
      catalogue = _Catalogue(prefs.remove('catalogue') ?? {});
      next = prefs.remove('next') ?? {};
      defaults = prefs;
      chat.history = List<Data>.from(threads);
      initialized = true;
    });
    await check();
  }

  Future<void> savePreferences() async {
    await send('setPreferences', {
      'text': jsonEncode({...defaults, 'catalogue': catalogue.raw}),
    });
  }

  Future<void> check() async {
    final request = ++revision;
    try {
      final r = await channel.invokeMethod<String>('health', {});
      if (!mounted || request != revision || r == null) return;
      final data = jsonDecode(r);
      if (data['providers'] == null) throw PlatformException(code: 'outdated');
      await applyCatalogue(data);
    } on PlatformException {
      if (mounted && request == revision) {
        setState(() {
          keySet = null;
          health = 'Niet bereikbaar · controleer Tailscale';
        });
      }
    }
  }

  Future<void> applyCatalogue(Data data) async {
    setState(() {
      catalogue = _Catalogue(data);
      keySet = catalogue.choices('text').isNotEmpty;
      health = 'Verbonden via Tailscale';
    });
    updates.value++;
    await savePreferences();
  }

  Future<String?> changeAccount(Data request) async {
    revision++;
    final r = await send('accounts', {'text': jsonEncode(request)});
    if (!mounted || r == null) {
      return 'Opslaan mislukt. Controleer Tailscale en de sleutel.';
    }
    final data = jsonDecode(r);
    if (data['error'] != null) return data['error'];
    await applyCatalogue(data);
    return null;
  }

  Future<void> configure([Data? account]) async {
    if (catalogue.providers.isEmpty) {
      await check();
    }
    if (!mounted) return;
    if (catalogue.providers.isEmpty) {
      message('Controleer je verbinding met de VPS.');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _KeyEditor(this, account),
    );
    if (ok == true && mounted) message('API-sleutels bijgewerkt op je VPS.');
  }

  Future<void> chooseDefaults({bool once = false}) async {
    final selection = await _chooseModels(
      context,
      catalogue,
      once ? choices : defaults,
      title: once ? 'Volgende opname' : 'Standaardmodellen',
      action: once ? 'Gebruik voor deze opname' : 'Opslaan',
    );
    if (!mounted || selection == null) return;
    if (once) {
      if (recording) {
        message('Opname al gestart. Kies na afloop een ander model.');
        return;
      }
      if (await send('nextModels', {'text': jsonEncode(selection)}) == true &&
          mounted) {
        setState(() => next = selection);
      }
    } else {
      setState(() => defaults = selection);
      await savePreferences();
    }
  }

  Widget modelTile({bool once = false}) {
    final prefs = once ? choices : defaults;
    final writer = prefs['notesModel'] ?? _legacy;
    final label =
        writer == _legacy && !catalogue.choices('text').containsKey(writer)
        ? 'DeepSeek · sleutel nodig'
        : catalogue.label(writer);
    return ListTile(
      leading: const Icon(Icons.tune_rounded),
      title: Text(once ? 'Modellen voor deze opname' : 'Standaardmodellen'),
      subtitle: Text(
        '${catalogue.label(prefs["audioModel"] ?? "local")}\n$label',
      ),
      trailing: const Icon(Icons.expand_more),
      onTap: () => chooseDefaults(once: once),
    );
  }

  void startChat(Data meeting) {
    if (chat.pending) {
      message('Wacht tot de chat klaar is.');
      return;
    }
    chat.start([meeting['id']], meeting['notesModel'] ?? _legacy);
    setState(() => tab = 2);
  }

  void redraw() {
    if (mounted) setState(() {});
  }

  void showSettings() => setState(() => tab = 3);

  Future<void> markNow() async {
    final ms = await send('mark');
    if (ms == null || !mounted) return;
    HapticFeedback.selectionClick();
    await readDevice();
    message(
      'Gemarkeerd op ${duration(ms)} · tik op het moment voor een categorie of notitie.',
    );
  }

  Widget liveMoments() {
    final entries = List<Data>.from(jsonDecode(device['entries'] ?? '[]'));
    final String id = device['meetingId'] ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          onPressed: () => _editEntry(this, context, id, -1, {
            'ms': device['ms'],
            'kind': 'Notitie',
            'text': '',
          }),
          icon: const Icon(Icons.note_add_outlined),
          label: const Text('Privénotitie toevoegen'),
        ),
        if (device['button'] == true)
          Text(
            paused ? 'Druk twee keer snel op je Omi om de opname te stoppen.' : 'Druk één keer op je Omi om te markeren, twee keer snel om te stoppen.',
            style: TextStyle(color: context.muted, fontSize: 13),
          ),
        if (entries.isNotEmpty) ...[
          small,
          panel([
            for (final (index, entry) in entries.indexed.toList().reversed)
              ListTile(
                leading: Icon(
                  entry['mark'] == null ? Icons.lock_outline : Icons.bookmark,
                  color: context.accent,
                ),
                title: Text('${duration(entry["ms"])} · ${entry["kind"]}'),
                subtitle: entry['text'] == ''
                    ? null
                    : Text(
                        entry['text'],
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                trailing: const Icon(Icons.edit_outlined, size: 18),
                onTap: () => _editEntry(this, context, id, index, entry),
              ),
          ]),
        ],
        small,
      ],
    );
  }

  Future<void> record() async {
    if (pending) return;
    setState(() => pending = true);
    try {
      if (recording) {
        final id = await send('stop');
        await refresh();
        if (id != null && mounted) {
          message('Opname in de app gestopt. Controleer ook je Omi.');
          open(id);
        } else if (!recording) {
          message('Geen audio ontvangen. Controleer je Omi.');
        }
      } else if (live) {
        await send('begin', {
          'autoTitle': title.text.trim().isEmpty,
          'text': title.text.trim().isEmpty
              ? 'Overleg · ${date(DateTime.now())}'
              : title.text.trim(),
        });
      } else {
        await send(active ? 'disconnect' : 'connect');
      }
      await readDevice();
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  Future<void> open(String id) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _Meeting(parent: this, id: id),
      ),
    );
    await send('release');
    await refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: tab == 2
              ? _ChatView(this)
              : RefreshIndicator(
                  onRefresh: () async {
                    await refresh();
                    await check();
                  },
                  child: ListView(
                    key: ValueKey(tab),
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: ink,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(
                              Icons.graphic_eq_rounded,
                              color: lime,
                            ),
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                'Omi Notulen',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 21,
                                  letterSpacing: -.7,
                                ),
                              ),
                            ),
                          ),
                          if (recording && tab != 0)
                            TextButton(
                              onPressed: () => setState(() => tab = 0),
                              child: Text(duration(device['ms'])),
                            ),
                          if (!recording || tab == 0)
                            IconButton(
                              tooltip: 'Apparaat',
                              onPressed: deviceSheet,
                              icon: Icon(
                                ready
                                    ? Icons.bluetooth_connected
                                    : Icons.bluetooth,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      if (tab == 0)
                        ...home()
                      else if (tab == 1)
                        ...archive()
                      else
                        ...settings(),
                    ],
                  ),
                ),
        ),
      ),
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: tab,
      onDestinationSelected: (i) {
        setState(() => tab = i);
        if (i == 3) check();
      },
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.mic_none_rounded),
          selectedIcon: Icon(Icons.mic),
          label: 'Opnemen',
        ),
        NavigationDestination(
          icon: Icon(Icons.folder_outlined),
          selectedIcon: Icon(Icons.folder),
          label: 'Archief',
        ),
        NavigationDestination(
          icon: Icon(Icons.chat_bubble_outline_rounded),
          selectedIcon: Icon(Icons.chat_bubble_rounded),
          label: 'Chat',
        ),
        NavigationDestination(
          icon: Icon(Icons.tune_rounded),
          label: 'Instellingen',
        ),
      ],
    ),
  );
  void deviceSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(device['device'] ?? 'Omi', style: strong),
              small,
              Text(device['info'] ?? 'Niet verbonden'),
              gap,
              Text(
                ready
                    ? 'Audiocodec ${device['codec']} · ${device['battery'] >= 0 ? "${device['battery']}% batterij" : "Batterij onbekend"}'
                    : 'Zet je Omi aan en houd hem dicht bij de telefoon. Verbreek zo nodig eerst de verbinding in de officiële Omi-app.',
              ),
              gap,
              const Text(
                'Pauzeren en stoppen gelden voor de app. Je Omi kan zelf audio blijven bewaren. Controleer de opnameknop op het apparaat.',
              ),
              gap,
              FilledButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  if (!recording) send(active ? 'disconnect' : 'connect');
                },
                child: Text(
                  recording
                      ? 'Sluiten'
                      : active
                      ? 'Loskoppelen'
                      : 'Omi verbinden',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> home() => [
    Text(
      date(DateTime.now(), day: true),
      style: TextStyle(color: context.muted, fontWeight: FontWeight.w500),
    ),
    small,
    Text(
      recording
          ? (paused ? 'Opname gepauzeerd' : 'Opname loopt')
          : 'Nieuwe vergadering',
      style: const TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w700,
        letterSpacing: -1,
      ),
    ),
    gap,
    Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: ink,
        borderRadius: BorderRadius.circular(28),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                ready ? Icons.bluetooth_connected : Icons.bluetooth,
                size: 17,
                color: live ? lime : Colors.white70,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  live
                      ? (device['device'] ?? 'Omi') + ' verbonden'
                      : device['info'] ?? 'Niet verbonden',
                  style: TextStyle(
                    color: live ? lime : Colors.white70,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if ((device['battery'] ?? -1) >= 0) ...[
                const Icon(
                  Icons.battery_5_bar_rounded,
                  size: 17,
                  color: Colors.white70,
                ),
                Text(
                  '${device['battery']}%',
                  style: const TextStyle(color: Colors.white70),
                ),
              ],
            ],
          ),
          const SizedBox(height: 24),
          FittedBox(
            child: Text(
              duration(device['ms'] ?? 0, full: true),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 50,
                letterSpacing: 1,
                fontWeight: FontWeight.w500,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          small,
          AudioWave(live: live && !paused),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: recording ? const Color(0xffffb6a4) : lime,
                foregroundColor: ink,
              ),
              onPressed: pending ? null : record,
              icon: Icon(
                recording
                    ? Icons.stop_rounded
                    : live
                    ? Icons.fiber_manual_record
                    : active
                    ? Icons.close
                    : Icons.bluetooth_searching,
              ),
              label: Text(
                recording
                    ? 'Stop opname'
                    : live
                    ? 'Start vergadering'
                    : active
                    ? 'Verbinding annuleren'
                    : 'Omi verbinden',
              ),
            ),
          ),
          if (recording)
            Wrap(
              alignment: WrapAlignment.spaceEvenly,
              children: [
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: () => send('pause'),
                  icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                  label: Text(paused ? 'Hervat' : 'Pauze'),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: paused ? null : markNow,
                  icon: const Icon(Icons.bookmark_border),
                  label: Text('Markeer (${device["marks"]})'),
                ),
              ],
            ),
        ],
      ),
    ),
    gap,
    if (!recording && live && device['button'] == true) ...[
      Row(
        children: [
          Icon(Icons.touch_app_outlined, size: 20, color: context.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Druk één keer kort op je Omi om de opname te starten.',
              style: TextStyle(color: context.muted, fontSize: 14),
            ),
          ),
        ],
      ),
      gap,
    ],
    if (!recording)
      TextField(
        controller: title,
        onChanged: (value) => send('draftTitle', {'text': value}),
        maxLength: 100,
        decoration: const InputDecoration(
          counterText: '',
          prefixIcon: Icon(Icons.edit_outlined, size: 20),
          hintText: 'Titel (leeg voor automatische titel)',
        ),
      ),
    if (recording) liveMoments(),
    if (recording)
      Text(
        'Controleer na afloop ook de opnameknop op je Omi.',
        style: TextStyle(color: context.muted),
      ),
    if (!recording && initialized) ...[
      small,
      panel([modelTile(once: true)]),
    ],
    if (catalogue.accounts.isEmpty && keySet == false && !recording)
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.auto_awesome_outlined),
        title: const Text('API-sleutel toevoegen'),
        subtitle: const Text('Voor automatische notulen'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => configure(),
      ),
    if (keySet == null && health.startsWith('Niet'))
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Offline opnemen beschikbaar'),
        subtitle: Text(health),
        trailing: const Icon(Icons.refresh),
        onTap: check,
      ),
    const SizedBox(height: 18),
    Row(
      children: [
        const Expanded(child: Text('Recente opnamen', style: strong)),
        if (sessions.isNotEmpty)
          TextButton(
            onPressed: () => setState(() => tab = 1),
            child: const Text('Bekijk alle'),
          ),
      ],
    ),
    small,
    if (sessions.isEmpty)
      empty('Je eerste opname verschijnt hier.')
    else
      ...sessions.take(3).map(tile),
  ];
  Widget empty(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Text(text, style: TextStyle(color: context.muted)),
  );
  Widget tile(Data m) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Material(
      color: context.colors.surfaceContainer,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: () => open(m['id']),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        leading: CircleAvatar(
          backgroundColor: context.colors.secondaryContainer,
          foregroundColor: context.colors.onSecondaryContainer,
          child: Icon(
            busy(m) ? Icons.schedule : Icons.multitrack_audio_rounded,
          ),
        ),
        title: Text(
          m['title'],
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          '${date(DateTime.fromMillisecondsSinceEpoch(m['date']))}  ·  ${duration(m['ms'])}${m['status'] == 'done' ? '' : '\n${labels[m['status']]}'}',
          style: TextStyle(fontSize: 13, color: context.muted),
        ),
        trailing: const Icon(Icons.chevron_right, size: 19),
      ),
    ),
  );
  List<Widget> archive() {
    final hits = sessions.where(
      (m) => exportText(m).toLowerCase().contains(query.toLowerCase()),
    );
    return [
      const Text(
        'Archief',
        style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
      ),
      gap,
      TextFormField(
        initialValue: query,
        onChanged: (v) => setState(() => query = v),
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search),
          hintText: 'Zoek in alle vergaderingen',
        ),
      ),
      gap,
      if (hits.isEmpty)
        empty('Geen vergaderingen gevonden.')
      else
        ...hits.map(tile),
    ];
  }

  List<Widget> settings() => [
    const Text(
      'Instellingen',
      style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold),
    ),
    gap,
    const Text('Thema', style: strong),
    const SizedBox(height: 12),
    _ThemeSelector(widget.mode, widget.onThemeChanged),
    const SizedBox(height: 24),
    const Text('Verbindingen', style: strong),
    small,
    panel([
      ListTile(
        leading: const Icon(Icons.bluetooth),
        title: const Text('Omi wearable'),
        subtitle: Text(device['info'] ?? 'Niet verbonden'),
        onTap: deviceSheet,
      ),
      ListTile(
        leading: const Icon(Icons.dns_outlined),
        title: const Text('Transcriptieserver'),
        subtitle: Text(health),
        trailing: const Icon(Icons.refresh),
        onTap: check,
      ),
    ]),
    gap,
    const Text('Modellen en API-sleutels', style: strong),
    small,
    panel([
      modelTile(),
      for (final account in catalogue.accounts)
        ListTile(
          leading: const Icon(Icons.key_rounded),
          title: Text(account['name']),
          subtitle: Text('${account["provider"]} · Sleutel beheren'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => configure(account),
        ),
      ListTile(
        leading: const Icon(Icons.add_circle_outline),
        title: const Text('API-sleutel toevoegen'),
        onTap: () => configure(),
      ),
    ]),
    gap,
    const Text('Transcriptie', style: strong),
    small,
    const Text(
      'Whisper small draait op je VPS. Bij een ander audiomodel gaat de audio naar de gekozen aanbieder. Voor notulen krijgt het taalmodel de tekst. Laat Tailscale ingeschakeld. Externe modellen kunnen kosten in rekening brengen.',
    ),
    gap,
    const Text('Opnamen bewaren', style: strong),
    small,
    const Text(
      'Audio wordt bij het openen van de app opgeruimd vanaf zeven dagen na transcriptie. Je tekst blijft bewaard totdat je de vergadering verwijdert.',
    ),
    gap,
    Text(
      'Geef vooraf aan dat je opneemt. De Omi kan ook zelfstandig audio bewaren. Controleer na afloop de knop op je wearable.',
      style: TextStyle(color: context.muted),
    ),
  ];
}

Widget panel(List<Widget> items) => Material(
  type: MaterialType.card,
  borderRadius: BorderRadius.circular(20),
  clipBehavior: Clip.antiAlias,
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: items,
  ),
);

class AudioWave extends StatefulWidget {
  const AudioWave({required this.live, super.key});
  final bool live;

  @override
  State<AudioWave> createState() => _AudioWaveState();
}

class _AudioWaveState extends State<AudioWave>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const interval = Duration(milliseconds: 45);
  late final AnimationController slide = AnimationController(
    vsync: this,
    duration: interval,
  );
  final history = WaveHistory();
  Timer? timer;
  bool reading = false;
  bool visible = true;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    sync();
  }

  @override
  void didUpdateWidget(AudioWave oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.live != oldWidget.live) sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    visible = state == AppLifecycleState.resumed;
    sync();
  }

  void sync() {
    generation++;
    timer?.cancel();
    history.clear();
    slide.reset();
    if (widget.live && visible) {
      timer = Timer.periodic(interval, (_) => read());
    }
  }

  Future<void> read() async {
    if (reading) return;
    reading = true;
    final id = generation;
    try {
      final level = await channel.invokeMethod<double>('level') ?? 0;
      if (!mounted || generation != id) return;
      if (history.push(level)) {
        if (MediaQuery.disableAnimationsOf(context)) {
          slide.value = 1;
        } else {
          slide.forward(from: 0);
        }
      }
    } on PlatformException {
      // Preview errors must not affect the recording controls.
      if (mounted && generation == id && history.push(0)) slide.value = 1;
    } finally {
      reading = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    slide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox(
      width: double.infinity,
      height: 74,
      child: CustomPaint(painter: Wave(widget.live, history, slide)),
    ),
  );
}

// Newest sample first. Keep transients sharp and let levels fall over several frames.
class WaveHistory {
  final values = List<double>.filled(128, 0);
  int remaining = 0;

  void clear() {
    values.fillRange(0, values.length, 0);
    remaining = 0;
  }

  bool push(double input) {
    final normalized = input.isFinite ? input.clamp(0.0, 1.0) : 0.0;
    // Leave visual space between speech peaks and softer syllables.
    final level = normalized * normalized;
    final previous = values.first;
    final next = level >= previous ? level : .34 * previous + .66 * level;
    if (next >= .018) {
      remaining = values.length;
    } else if (remaining == 0) {
      return false;
    } else {
      remaining--;
    }
    values.setRange(1, values.length, values);
    values[0] = next < .018 ? 0 : next;
    return true;
  }

  double sample(int index, double progress) {
    return values[index + 1] * (1 - progress) + values[index] * progress;
  }
}

class Wave extends CustomPainter {
  final bool live;
  final WaveHistory history;
  final Animation<double> slide;

  Wave(this.live, this.history, this.slide) : super(repaint: slide);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    final n = (size.width / 5.6).floor().clamp(2, history.values.length - 1);
    final mid = size.height / 2;
    for (int i = 0; i < n; i++) {
      final t = i / (n - 1);
      final amplitude = live ? history.sample(i, slide.value) : 0.0;
      final h = .35 + (mid - 2) * amplitude;
      final x = size.width - 2 - t * (size.width - 4);
      paint.color = live
          ? Color.lerp(
              const Color(0xff597b66),
              lime,
              (.48 + .52 * amplitude) * (1 - .72 * t * t),
            )!
          : const Color(0xff537567);
      canvas.drawLine(Offset(x, mid - h), Offset(x, mid + h), paint);
    }
  }

  @override
  bool shouldRepaint(Wave old) =>
      old.live != live || old.history != history || old.slide != slide;
}

Future<String?> edit(
  BuildContext context,
  String label,
  String initial, {
  bool multi = false,
}) async {
  String value = initial;
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(label),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              initialValue: initial,
              autofocus: true,
              maxLines: multi ? 6 : 1,
              onChanged: (v) => value = v,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Annuleren'),
        ),
        FilledButton(
          onPressed: () {
            if (value.trim().isNotEmpty) Navigator.pop(ctx, value.trim());
          },
          child: const Text('Opslaan'),
        ),
      ],
    ),
  );
}

class _Meeting extends StatefulWidget {
  final _Home parent;
  final String id;
  const _Meeting({required this.parent, required this.id});
  @override
  State<_Meeting> createState() => _Detail();
}

class _Detail extends State<_Meeting> {
  _Home get home => widget.parent;
  int tab = 0;
  String find = '';
  bool get playing =>
      home.device['playingId'] == widget.id && home.device['playing'] == true;
  Future<void> play(int ms, {int? end}) async {
    await home.send('play', {'id': widget.id, 'ms': ms, 'end': ?end});
    await home.readDevice();
  }

  Future<void> sendTranscript(List lines, bool direct) async {
    final result = await home.send(direct ? 'chatgpt' : 'copyTranscript', {
      'text': fullTranscript(lines),
    });
    if (!mounted || result == null) return;
    final feedback = switch (result) {
      'file' =>
        'De tekst past niet op het klembord. Deel het volledige tekstbestand.',
      'shared' => 'Transcript gedeeld met ChatGPT en gekopieerd.',
      'paste' => 'Transcript gekopieerd. Kies Plakken in ChatGPT.',
      _ => 'Volledig transcript gekopieerd.',
    };
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(feedback)));
  }

  Future<void> task(String action, Data m) async {
    final id = widget.id;
    if (action == 'delete') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Vergadering verwijderen?'),
          content: const Text(
            'De opname, tekst, notulen en chats die op deze opname zijn gebaseerd worden verwijderd.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuleren'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: ctx.colors.error,
                foregroundColor: ctx.colors.onError,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Verwijderen'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      Navigator.pop(context);
      await home.send('delete', {'id': id});
      await home.chat.removeRelated(home, id);
    } else if (action == 'rename') {
      final name = await edit(context, 'Titel wijzigen', m['title']);
      if (name != null) await home.send('rename', {'id': id, 'text': name});
    } else if (action == 'share') {
      await home.send('share', {'text': exportText(m)});
    } else if (!busy(m)) {
      if (home.catalogue.accounts.isEmpty &&
          (action == 'key' || action == 'badKey')) {
        await home.configure();
        if (!mounted) return;
      }
      final needsAudio = (m['segments'] ?? []).isEmpty;
      final options = await _chooseModels(
        context,
        home.catalogue,
        m,
        title: 'Opnieuw verwerken',
        action: 'Verwerken',
        audio: needsAudio,
        canRedo: !needsAudio && m['audio'] == true,
      );
      if (options == null || !mounted) return;
      await home.send('retry', {'id': id, ...options});
    } else {
      await home.send('retry', {'id': id});
    }
    await home.readList();
  }

  Future<void> correct(Data m, int index) async {
    final lines = List<Data>.from(m['segments']);
    final v = await edit(
      context,
      'Passage corrigeren',
      lines[index]['text'],
      multi: true,
    );
    if (v == null || v == lines[index]['text']) return;
    lines[index] = {...lines[index], 'text': v};
    await home.send('retry', {'id': widget.id, 'segments': jsonEncode(lines)});
    await home.readList();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: home.updates,
    builder: (context, _, child) {
      final m = home.sessions.where((s) => s['id'] == widget.id).firstOrNull;
      if (m == null) {
        return Scaffold(
          appBar: AppBar(),
          body: const Center(child: CircularProgressIndicator()),
        );
      }
      final notes = m['notes'];
      final List lines = m['segments'] ?? [];
      final bool audio = m['audio'] == true;
      final int ms = m['ms'];
      final int pos = home.device['playingId'] == widget.id
          ? home.device['position']
          : 0;
      final List chapters = notes?['chapters'] ?? [];
      final gaps = List<int>.from(m['gaps']);
      final status = m['status'];
      final items = lines
          .asMap()
          .entries
          .where(
            (e) => e.value['text'].toString().toLowerCase().contains(
              find.toLowerCase(),
            ),
          )
          .toList();
      final Widget top = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            m['title'],
            style: const TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.bold,
              letterSpacing: -.8,
            ),
          ),
          small,
          Text(
            '${date(DateTime.fromMillisecondsSinceEpoch(m['date']))}   ·   ${duration(ms)}',
            style: TextStyle(color: context.muted),
          ),
          gap,
          if (gaps.isNotEmpty || m['interrupted'] == true) ...[
            Text(
              'Opname onderbroken. Er kan audio ontbreken. ${gaps.take(6).map((t) => duration(t)).join(" · ")}',
              style: TextStyle(color: context.colors.error),
            ),
            gap,
          ],
          if (busy(m)) ...[
            const LinearProgressIndicator(
              borderRadius: BorderRadius.all(Radius.circular(3)),
            ),
            small,
            Row(
              children: [
                Expanded(child: Text(labels[status] ?? '')),
                if (status == 'retry' || status == 'queue')
                  TextButton(
                    onPressed: () => task('retry', m),
                    child: const Text('Nu proberen'),
                  ),
              ],
            ),
            gap,
          ] else if (status != 'done' && status != 'transcript') ...[
            panel([
              ListTile(
                title: Text(labels[status] ?? 'Probeer opnieuw'),
                subtitle: Text(
                  status == 'silent'
                      ? 'Controleer de opname en de microfoon.'
                      : status == 'key'
                      ? 'Voeg je sleutel toe om notulen te maken.'
                      : 'Je kunt de verwerking opnieuw starten.',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => task(status, m),
              ),
            ]),
            gap,
          ],
          if (lines.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                FilledButton.tonalIcon(
                  onPressed: home.chat.pending
                      ? null
                      : () {
                          Navigator.pop(context);
                          home.startChat(m);
                        },
                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
                  label: const Text('Stel een vraag'),
                ),
                if (!busy(m))
                  TextButton.icon(
                    onPressed: () => task('models', m),
                    icon: const Icon(Icons.tune_rounded, size: 18),
                    label: const Text('Modellen'),
                  ),
              ],
            ),
            small,
            if (tab == 0)
              Text(
                'Audio · ${home.catalogue.label(m["transcribedWith"] ?? "local")}${notes == null ? "" : "\nNotulen · ${home.catalogue.label(m["summarizedWith"] ?? _legacy)}"}',
                style: TextStyle(color: context.muted, fontSize: 13),
              ),
            gap,
          ],
          SegmentedButton<int>(
            style: const ButtonStyle(
              padding: WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 4),
              ),
              textStyle: WidgetStatePropertyAll(
                TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 0, label: Text('Notulen')),
              ButtonSegment(value: 1, label: Text('Transcript')),
              ButtonSegment(value: 2, label: Text('Momenten')),
            ],
            selected: {tab},
            onSelectionChanged: (v) => setState(() => tab = v.first),
          ),
          gap,
          if (tab == 0 && notes != null) ...[
            const Text('Samenvatting', style: strong),
            small,
            SelectableText(
              notes['summary'],
              style: const TextStyle(height: 1.55, fontSize: 16),
            ),
            gap,
            if (chapters.isNotEmpty) ...[
              const Text('Hoofdstukken', style: strong),
              small,
              _Chapters(chapters, lines, audio ? play : null),
              gap,
            ],
            for (final k in headings.keys)
              if (notes[k].isNotEmpty) ...[
                Text(headings[k]!, style: strong),
                small,
                panel([
                  for (final item in notes[k])
                    Builder(
                      builder: (ctx) {
                        final int start = lines[item['ref'] - 1]['ms'];
                        return ListTile(
                          title: Text(itemText(item)),
                          subtitle: Text(
                            '${duration(start)} · ${lines[item["ref"] - 1]["text"]}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: audio
                              ? const Icon(Icons.play_circle_outline)
                              : null,
                          onTap: audio ? () => play(start) : null,
                        );
                      },
                    ),
                ]),
                gap,
              ],
            Text(
              'AI-concept. Controleer afspraken aan de hand van de bron.',
              style: TextStyle(color: context.muted),
            ),
          ] else if (tab == 0) ...[
            Text(
              lines.isEmpty
                  ? 'Hier verschijnen de samenvatting, besluiten en actiepunten.'
                  : 'Het transcript is al beschikbaar.',
              style: TextStyle(color: context.muted),
            ),
            if (lines.isNotEmpty)
              TextButton(
                onPressed: () => setState(() => tab = 1),
                child: const Text('Bekijk transcript'),
              ),
          ] else if (tab == 2) ...[
            _Moments(meeting: m, home: home, play: play),
          ] else if (lines.isNotEmpty) ...[
            FilledButton.icon(
              onPressed: () => sendTranscript(lines, true),
              icon: const Icon(Icons.open_in_new),
              label: const Text('Open in ChatGPT'),
            ),
            TextButton.icon(
              onPressed: () => sendTranscript(lines, false),
              icon: const Icon(Icons.copy_rounded, size: 19),
              label: const Text('Volledig transcript kopiëren'),
            ),
            Text(
              'Open in ChatGPT deelt en kopieert het hele transcript met tijdcodes. Is het invoerveld leeg? Tik dan op Plakken.',
              style: TextStyle(fontSize: 13, color: context.muted),
            ),
            gap,
            TextFormField(
              initialValue: find,
              onChanged: (s) => setState(() => find = s),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Zoek in transcript',
              ),
            ),
            small,
            if (items.isEmpty) const Text('Geen treffers.'),
            if (!busy(m))
              Text(
                'Na een correctie worden de notulen opnieuw gemaakt.',
                style: TextStyle(color: context.muted, fontSize: 13),
              ),
          ] else
            const Text('Nog geen tekst beschikbaar.'),
        ],
      );
      return Scaffold(
        appBar: AppBar(
          title: const Text('Vergadering'),
          actions: [
            if (lines.isNotEmpty)
              IconButton(
                icon: const Icon(Icons.ios_share),
                tooltip: 'Tekst delen',
                onPressed: () => task('share', m),
              ),
            _MeetingMenu(
              canRegenerate: lines.isNotEmpty && !busy(m),
              select: (v) => task(v, m),
            ),
          ],
        ),
        body: SafeArea(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 30),
            itemCount: 1 + (tab == 1 ? items.length : 0),
            itemBuilder: (_, i) {
              if (i == 0) return top;
              final s = items[i - 1];
              final t = s.value['ms'] as int;
              return Padding(
                padding: const EdgeInsets.only(top: 10),
                child: panel([
                  ListTile(
                    title: Text(
                      duration(t),
                      style: TextStyle(
                        color: context.accent,
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    subtitle: Text(
                      s.value['text'],
                      style: TextStyle(
                        color: context.colors.onSurface,
                        fontSize: 16,
                        height: 1.45,
                      ),
                    ),
                    onTap: audio ? () => play(t) : null,
                    trailing: busy(m)
                        ? null
                        : IconButton(
                            tooltip: 'Corrigeren',
                            icon: const Icon(Icons.edit_outlined, size: 19),
                            onPressed: () => correct(m, s.key),
                          ),
                  ),
                ]),
              );
            },
          ),
        ),
        bottomNavigationBar: audio
            ? Material(
                color: ink,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        IconButton.filled(
                          style: IconButton.styleFrom(
                            backgroundColor: lime,
                            foregroundColor: ink,
                          ),
                          tooltip: playing ? 'Pauzeren' : 'Afspelen',
                          onPressed: () =>
                              playing ? home.send('hold') : play(-1),
                          icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                        ),
                        Expanded(
                          child: SizedBox(
                            height: 48,
                            child: Slider(
                              activeColor: lime,
                              inactiveColor: const Color(0xff698079),
                              value: pos.clamp(0, ms).toDouble(),
                              max: math.max(1, ms).toDouble(),
                              onChanged: (v) => play(v.toInt()),
                            ),
                          ),
                        ),
                        Text(
                          duration(pos),
                          style: const TextStyle(
                            color: Colors.white,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            : null,
      );
    },
  );
}
