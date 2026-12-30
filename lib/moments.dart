part of 'main.dart';

const markKinds = ['Belangrijk', 'Besluit', 'Actiepunt', 'Vraag'];

String fullTranscript(List lines) =>
    lines.map((s) => '[${duration(s['ms'])}] ${s['text']}').join('\n');

List<Data> meetingEntries(Data m) {
  if (m['entries'] != null) return List<Data>.from(m['entries']);
  final marks = List<int>.from(m['marks'] ?? []);
  return [
    for (final (i, ms) in marks.indexed)
      {'ms': ms, 'kind': markKinds.first, 'mark': i, 'text': ''},
  ];
}

List fragment(List lines, int ms) => lines
    .where(
      (s) => s['ms'] <= ms + 30000 && (s['endMs'] ?? s['ms']) >= ms - 30000,
    )
    .toList();

Future<bool> _editEntry(
  _Home home,
  BuildContext context,
  String id,
  int index,
  Data entry,
) async {
  final bookmark = entry['mark'] != null;
  String kind = entry['kind'];
  String text = entry['text'];
  final save = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            20 + MediaQuery.viewInsetsOf(ctx).bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${bookmark ? "Markering" : "Privénotitie"} · ${duration(entry["ms"])}',
                style: strong,
              ),
              small,
              if (bookmark)
                Wrap(
                  spacing: 8,
                  children: [
                    for (final k in markKinds)
                      ChoiceChip(
                        label: Text(k),
                        selected: kind == k,
                        showCheckmark: false,
                        onSelected: (_) => update(() => kind = k),
                      ),
                  ],
                ),
              small,
              TextFormField(
                autofocus: !bookmark,
                initialValue: text,
                minLines: 2,
                maxLines: 5,
                maxLength: 2000,
                decoration: InputDecoration(
                  hintText: bookmark
                      ? 'Privénotitie toevoegen (optioneel)'
                      : 'Wat wil je onthouden?',
                ),
                onChanged: (v) => update(() => text = v),
              ),
              Text(
                'Alleen op deze telefoon. Je notitie blijft buiten de AI-verwerking en het delen.',
                style: TextStyle(color: context.muted, fontSize: 13),
              ),
              gap,
              FilledButton(
                onPressed: !bookmark && text.trim().isEmpty
                    ? null
                    : () => Navigator.pop(ctx, true),
                child: const Text('Opslaan'),
              ),
              if (index >= 0 && !bookmark)
                TextButton(
                  onPressed: () {
                    text = '';
                    Navigator.pop(ctx, true);
                  },
                  child: const Text('Notitie verwijderen'),
                ),
            ],
          ),
        ),
      ),
    ),
  );
  if (save != true || !home.mounted) return false;
  final ok = await home.send('entry', {
    'id': id,
    'index': index,
    'ms': entry['ms'],
    'kind': kind,
    'text': text.trim(),
  });
  if (ok != true || !home.mounted) return false;
  await home.refresh();
  return true;
}

class _Moments extends StatelessWidget {
  const _Moments({
    required this.meeting,
    required this.home,
    required this.play,
  });
  final Data meeting;
  final _Home home;
  final Future<void> Function(int, {int? end}) play;

  @override
  Widget build(BuildContext context) {
    final entries = meetingEntries(meeting).indexed.toList()
      ..sort((a, b) => (a.$2['ms'] as int).compareTo(b.$2['ms']));
    final List lines = meeting['segments'] ?? [];
    final List highlights = meeting['notes']?['highlights'] ?? [];
    final bool audio = meeting['audio'] == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (entries.isEmpty)
          Text(
            'Nog geen momenten. Tik tijdens de opname op Markeer of Notitie.',
            style: TextStyle(color: context.muted),
          ),
        for (final (index, entry) in entries)
          Builder(
            builder: (ctx) {
              final int t = entry['ms'];
              final int? mark = entry['mark'];
              final start = math.max(0, t - 30000);
              final end = math.min(meeting['ms'] as int, t + 30000);
              final summary = mark == null
                  ? null
                  : highlights
                        .where((h) => h['id'] == mark + 1)
                        .firstOrNull?['text'];
              final nearby = mark == null ? [] : fragment(lines, t);
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: panel([
                  ListTile(
                    leading: Icon(
                      mark == null ? Icons.lock_outline : Icons.bookmark,
                      color: context.accent,
                    ),
                    title: Text(
                      entry['kind'],
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(duration(t)),
                    trailing: IconButton(
                      tooltip: 'Bewerken',
                      icon: const Icon(Icons.edit_outlined, size: 20),
                      onPressed: () =>
                          _editEntry(home, ctx, meeting['id'], index, entry),
                    ),
                  ),
                  if (summary != null || entry['text'] != '')
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (summary != null) ...[
                            Text(summary, style: const TextStyle(height: 1.45)),
                            small,
                          ],
                          if (entry['text'] != '')
                            Text(
                              'Privé · ${entry["text"]}',
                              style: TextStyle(
                                color: context.accent,
                                height: 1.4,
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (audio)
                    ListTile(
                      leading: const Icon(Icons.play_circle_outline),
                      title: Text(
                        mark == null
                            ? 'Luister vanaf ${duration(t)}'
                            : '${duration(start)} – ${duration(end)}',
                      ),
                      onTap: () =>
                          mark == null ? play(t) : play(start, end: end),
                    ),
                  if (nearby.isNotEmpty)
                    ExpansionTile(
                      title: const Text('Bekijk fragment'),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      children: [
                        SelectableText(
                          fullTranscript(nearby),
                          style: const TextStyle(height: 1.5),
                        ),
                      ],
                    )
                  else if (mark != null && lines.isNotEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('Geen transcript in dit fragment.'),
                    ),
                ]),
              );
            },
          ),
        if (highlights.isNotEmpty)
          Text(
            'De beschrijvingen zijn gemaakt met AI. Controleer het fragment.',
            style: TextStyle(color: context.muted, fontSize: 13),
          ),
      ],
    );
  }
}

class _Chapters extends StatelessWidget {
  const _Chapters(this.chapters, this.lines, this.play);
  final List chapters;
  final List lines;
  final void Function(int)? play;
  @override
  Widget build(BuildContext context) => panel([
    for (final (i, chapter) in chapters.indexed)
      Builder(
        builder: (ctx) {
          final start = chapter['ref'] - 1;
          final stop = i + 1 < chapters.length
              ? chapters[i + 1]['ref'] - 1
              : lines.length;
          final int ms = lines[start]['ms'];
          return ExpansionTile(
            title: Text(chapter['title']),
            subtitle: Text(duration(ms)),
            leading: play == null
                ? null
                : IconButton(
                    icon: const Icon(Icons.play_circle_outline),
                    tooltip: 'Hoofdstuk afspelen',
                    onPressed: () => play!(ms),
                  ),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              SelectableText(
                fullTranscript(lines.sublist(start, stop)),
                style: const TextStyle(height: 1.5),
              ),
            ],
          );
        },
      ),
  ]);
}
