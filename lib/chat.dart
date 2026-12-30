part of 'main.dart';

class _ChatData {
  List<Data> history = [];
  final question = TextEditingController();
  bool pending = false;
  String? error;
  Data current = {'sources': <String>[], 'turns': <Data>[]};
  List get sources => current['sources'];
  List get turns => current['turns'];

  void start(List<String> ids, [String? model]) {
    current = {'sources': ids, 'turns': <Data>[], 'model': ?model};
    error = null;
    question.clear();
  }

  Map<String, Data> available(_Home home) => {
    for (final m in home.sessions)
      if ((m['segments'] as List?)?.isNotEmpty == true) m['id']: m,
    for (final thread in history) thread['id']: thread,
  };

  Future<void> persist(_Home home) async {
    if (await home.send('saveChats', {'text': jsonEncode(history)}) != true) {
      home.message('Chatgeschiedenis kon niet worden opgeslagen.');
    }
  }

  Future<void> removeRelated(_Home home, String id) async {
    final removed = {id};
    for (final t in history.reversed) {
      if ((t['sources'] as List).any(removed.contains)) removed.add(t['id']);
    }
    history.removeWhere((t) => removed.contains(t['id']));
    if (removed.contains(current['id']) || sources.any(removed.contains)) {
      start([]);
    }
    home.redraw();
    await persist(home);
  }

  String? model(_Home home) {
    final available = home.catalogue.choices('text');
    final selected = current['model'];
    if (selected != null && available.containsKey(selected)) return selected;
    if (turns.isNotEmpty) return null;
    final preferred = home.defaults['notesModel'] ?? _legacy;
    return available.containsKey(preferred)
        ? preferred
        : available.keys.firstOrNull;
  }

  Future<void> ask(_Home home) async {
    final value = question.text.trim();
    final selected = model(home);
    if (pending || value.isEmpty || sources.isEmpty || selected == null) return;
    final items = available(home);
    if (!sources.every(items.containsKey)) {
      error = 'Een bron ontbreekt. Start een nieuwe chat.';
      home.redraw();
      return;
    }
    final thread = current;
    final body = {
      'model': selected,
      'question': value,
      'sources': [for (final id in sources) _contextFor(items[id]!)],
      'turns': [
        for (final t in turns)
          {'question': t['question'], 'answer': t['answer']},
      ],
    };
    final payload = jsonEncode(body);
    if (utf8.encode(payload).length > 8 * 1024 * 1024) {
      error = 'Te veel tekst. Kies minder bronnen.';
      home.redraw();
      return;
    }
    pending = true;
    error = null;
    home.redraw();
    try {
      final r = await home.send('chat', {'text': payload});
      if (!home.mounted || current != thread) return;
      if (r == null) {
        error = 'Geen verbinding. Controleer Tailscale en probeer opnieuw.';
        return;
      }
      final reply = jsonDecode(r);
      if (reply['error'] != null) {
        error = reply['error'];
        return;
      }
      if (turns.isEmpty) {
        final now = DateTime.now();
        current.addAll({
          'id': 'chat-${now.microsecondsSinceEpoch}',
          'date': now.millisecondsSinceEpoch,
          'title': value.split('\n').first,
        });
        history.insert(0, current);
      }
      current['model'] = selected;
      turns.add({
        'question': value,
        'answer': reply['answer'],
        'label': home.catalogue.label(selected),
      });
      question.clear();
      await persist(home);
    } finally {
      pending = false;
      home.redraw();
    }
  }

  Data _contextFor(Data item) {
    final previous = item.containsKey('turns');
    return {
      'kind': previous ? 'Chat' : 'Opname',
      'title': item['title'],
      'text': previous
          ? (item['turns'] as List)
                .map((t) => 'Vraag: ${t["question"]}\nAntwoord: ${t["answer"]}')
                .join('\n')
          : fullTranscript(item['segments']),
    };
  }
}

class _ChatView extends StatefulWidget {
  final _Home home;
  const _ChatView(this.home);
  @override
  State<_ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<_ChatView> {
  _Home get home => widget.home;
  _ChatData get chat => home.chat;
  final scroll = ScrollController();
  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  void latest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) scroll.jumpTo(0);
    });
  }

  Future<void> pickSources({bool fresh = false}) async {
    final selected = <String>{if (!fresh) ...chat.sources.cast<String>()};
    final items = home.chat.available(home);
    final ids = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(ctx).height * .72,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Kies je bronnen', style: strong),
                  small,
                  const Text(
                    'Combineer opnamen en eerdere chats. Van een chat gebruik je alleen de vragen en antwoorden.',
                  ),
                  gap,
                  Expanded(
                    child: ListView(
                      children: [
                        for (final kind in ['Opnamen', 'Eerdere chats']) ...[
                          Text(
                            kind,
                            style: TextStyle(
                              color: ctx.accent,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          small,
                          if (!items.values.any(
                            (m) =>
                                m.containsKey('turns') ==
                                (kind == 'Eerdere chats'),
                          ))
                            home.empty(
                              kind == 'Opnamen'
                                  ? 'Nog geen transcripties.'
                                  : 'Nog geen chats.',
                            ),
                          for (final m in items.values.where(
                            (m) =>
                                m.containsKey('turns') ==
                                (kind == 'Eerdere chats'),
                          ))
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                m['title'],
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                date(
                                  DateTime.fromMillisecondsSinceEpoch(
                                    m['date'],
                                  ),
                                ),
                              ),
                              value: selected.contains(m['id']),
                              onChanged: (v) => update(() {
                                if (v == true) {
                                  selected.add(m['id']);
                                } else {
                                  selected.remove(m['id']);
                                }
                              }),
                            ),
                          gap,
                        ],
                      ],
                    ),
                  ),
                  FilledButton(
                    onPressed: selected.isEmpty
                        ? null
                        : () => Navigator.pop(ctx, selected.toList()),
                    child: Text(
                      'Gebruik ${selected.length} ${selected.length == 1 ? "bron" : "bronnen"}',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (ids == null || !mounted) return;
    setState(() {
      if (fresh) {
        chat.start(ids);
      } else {
        chat.current['sources'] = ids;
        chat.error = null;
      }
    });
    latest();
  }

  Future<void> history() async {
    final t = await showModalBottomSheet<Data>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          children: [
            const Text('Chatgeschiedenis', style: strong),
            small,
            for (final t in chat.history)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.chat_bubble_outline_rounded),
                title: Text(
                  t['title'],
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  date(DateTime.fromMillisecondsSinceEpoch(t['date'])),
                ),
                onTap: () => Navigator.pop(ctx, t),
                trailing: IconButton(
                  tooltip: 'Chat verwijderen',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: ctx,
                      builder: (c) => AlertDialog(
                        title: const Text('Chat verwijderen?'),
                        content: const Text(
                          'Ook chats met deze chat als bron worden verwijderd. De opnamen blijven bewaard.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(c),
                            child: const Text('Annuleren'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(c, true),
                            child: const Text('Verwijderen'),
                          ),
                        ],
                      ),
                    );
                    if (ok == true && ctx.mounted) {
                      Navigator.pop(ctx);
                      await chat.removeRelated(home, t['id']);
                    }
                  },
                ),
              ),
          ],
        ),
      ),
    );
    if (t == null || !mounted) return;
    setState(() {
      chat.current = t;
      chat.error = null;
      chat.question.clear();
    });
    latest();
  }

  Future<void> submit() async {
    FocusScope.of(context).unfocus();
    await chat.ask(home);
    if (mounted) latest();
  }

  Widget bubble(Data t) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: Container(
            margin: const EdgeInsets.only(left: 30),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: colors.secondaryContainer,
              borderRadius: BorderRadius.circular(20),
            ),
            child: SelectableText(
              t['question'],
              style: TextStyle(
                color: colors.onSecondaryContainer,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
        gap,
        Row(
          children: [
            Icon(Icons.auto_awesome_outlined, color: context.accent, size: 17),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                t['label'],
                style: TextStyle(
                  color: context.accent,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Antwoord kopiëren',
              icon: const Icon(Icons.copy_rounded, size: 18),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: t['answer']));
                if (mounted) home.message('Antwoord gekopieerd.');
              },
            ),
          ],
        ),
        SelectableText(
          t['answer'],
          style: const TextStyle(height: 1.5, fontSize: 16),
        ),
        gap,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final options = home.catalogue.choices('text');
    final items = chat.available(home);
    final ready = chat.sources.isNotEmpty;
    final selected = chat.model(home);
    final canSend = ready && selected != null && !chat.pending;
    final compact =
        MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom <
        560;
    final names = chat.sources
        .map((id) => items[id]?['title'] ?? 'Bron ontbreekt')
        .join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!compact || MediaQuery.viewInsetsOf(context).bottom == 0)
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Chat',
                    style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold),
                  ),
                ),
                if (home.recording)
                  TextButton(
                    onPressed: () {
                      home.tab = 0;
                      home.redraw();
                    },
                    child: Text(duration(home.device['ms'])),
                  ),
                if (chat.history.isNotEmpty)
                  IconButton(
                    tooltip: 'Chatgeschiedenis',
                    onPressed: chat.pending ? null : history,
                    icon: const Icon(Icons.history_rounded),
                  ),
                IconButton(
                  tooltip: 'Nieuwe chat',
                  onPressed: chat.pending
                      ? null
                      : () => pickSources(fresh: true),
                  icon: const Icon(Icons.add_comment_outlined),
                ),
              ],
            ),
          if (!compact || !ready) ...[
            small,
            if (options.isNotEmpty)
              IgnorePointer(
                ignoring: chat.pending,
                child: _ModelField(
                  'Chatmodel',
                  selected ?? '',
                  options,
                  (v) => setState(() => chat.current['model'] = v),
                ),
              ),
            if (ready)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: const Icon(Icons.library_books_outlined),
                title: Text(
                  names,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: chat.turns.isEmpty
                    ? const Icon(Icons.expand_more)
                    : null,
                onTap: chat.pending
                    ? null
                    : chat.turns.isEmpty
                    ? () => pickSources()
                    : () => showDialog<void>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Bronnen'),
                          content: SingleChildScrollView(child: Text(names)),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('Sluiten'),
                            ),
                          ],
                        ),
                      ),
              ),
          ],
          Expanded(
            child: chat.turns.isEmpty
                ? ListView(
                    padding: const EdgeInsets.only(top: 16),
                    children: [
                      if (!ready) ...[
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            height: 52,
                            width: 52,
                            decoration: BoxDecoration(
                              color: ink,
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: const Icon(
                              Icons.forum_outlined,
                              color: lime,
                            ),
                          ),
                        ),
                        gap,
                        const Text(
                          'Waar wil je het over hebben?',
                          style: TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.6,
                          ),
                        ),
                        small,
                        Text(
                          'Kies een of meer transcripties of eerdere AI-chats. Je kunt ook bronnen combineren.',
                          style: TextStyle(color: context.muted, height: 1.5),
                        ),
                        gap,
                        if (items.isNotEmpty)
                          FilledButton.icon(
                            onPressed: () => pickSources(),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Bronnen kiezen'),
                          )
                        else
                          home.empty(
                            'Je eerste transcript verschijnt hier zodra het klaar is.',
                          ),
                      ] else ...[
                        const Text('Stel een vraag', style: strong),
                        small,
                        for (final text in [
                          'Welke afspraken zijn gemaakt?',
                          'Welke vragen staan nog open?',
                          'Wat zijn de belangrijkste verschillen?',
                        ])
                          Align(
                            alignment: Alignment.centerLeft,
                            child: ActionChip(
                              label: Text(text),
                              onPressed: chat.pending
                                  ? null
                                  : () => chat.question.text = text,
                            ),
                          ),
                      ],
                      gap,
                      Text(
                        'Je vraag, gekozen bronnen en het gesprek gaan naar de aanbieder van het chatmodel. Privénotities blijven op je telefoon.',
                        style: TextStyle(fontSize: 13, color: context.muted),
                      ),
                    ],
                  )
                : ListView.builder(
                    controller: scroll,
                    reverse: true,
                    itemCount: chat.turns.length,
                    itemBuilder: (_, i) =>
                        bubble(chat.turns[chat.turns.length - 1 - i]),
                  ),
          ),
          if (chat.pending) ...[
            const LinearProgressIndicator(),
            small,
            const Text('Antwoord ophalen…'),
          ],
          if (chat.error != null)
            Text(chat.error!, style: TextStyle(color: context.colors.error)),
          small,
          if (options.isEmpty)
            FilledButton.icon(
              onPressed: home.showSettings,
              icon: const Icon(Icons.key),
              label: const Text('API-sleutel instellen'),
            )
          else if (ready)
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: chat.question,
                    enabled: !chat.pending,
                    minLines: 1,
                    maxLines: compact ? 2 : 4,
                    maxLength: 4000,
                    decoration: const InputDecoration(
                      hintText: 'Typ je vraag…',
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ValueListenableBuilder(
                  valueListenable: chat.question,
                  builder: (_, v, _) => IconButton.filled(
                    tooltip: 'Versturen',
                    style: IconButton.styleFrom(
                      backgroundColor: lime,
                      foregroundColor: ink,
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: canSend && v.text.trim().isNotEmpty
                        ? submit
                        : null,
                    icon: const Icon(Icons.arrow_upward_rounded),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
