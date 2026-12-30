part of 'main.dart';

const _legacy = 'deepseek:deepseek-flash';

class _Catalogue {
  final Data raw;
  _Catalogue(this.raw);
  List<Data> get accounts => List<Data>.from(raw['accounts'] ?? []);
  Data get providers => raw['providers'] ?? {};
  Map<String, String> choices(String kind) {
    final result = <String, String>{};
    if (kind == 'audio') result['local'] = 'Whisper small · Eigen VPS';
    for (final a in accounts) {
      final provider = a['provider'];
      final label = a['name'] == provider
          ? provider
          : '${a["name"]} ($provider)';
      for (final model in providers[provider]?[kind] ?? []) {
        result['${a["id"]}:$model'] = '$model · $label';
      }
    }
    return result;
  }

  String label(String id) {
    if (id == 'none') return 'Alleen transcript';
    return choices('audio')[id] ??
        choices('text')[id] ??
        (id == _legacy
            ? 'deepseek-flash · DeepSeek'
            : '${id.split(":").last} · sleutel ontbreekt');
  }
}

class _ModelField extends StatelessWidget {
  final String label, value;
  final Map<String, String> options;
  final ValueChanged<String> select;
  const _ModelField(this.label, this.value, this.options, this.select);
  @override
  Widget build(BuildContext context) => DropdownButtonFormField<String>(
    key: ValueKey('$label-$value'),
    isExpanded: true,
    initialValue: options.containsKey(value) ? value : null,
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
    ),
    hint: const Text('Kies een model'),
    menuMaxHeight: 350,
    items: [
      for (final e in options.entries)
        DropdownMenuItem(
          value: e.key,
          child: Text(
            e.value,
            maxLines: 2,
            style: const TextStyle(fontSize: 14),
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ],
    onChanged: (v) {
      if (v != null) select(v);
    },
  );
}

Future<Data?> _chooseModels(
  BuildContext context,
  _Catalogue catalogue,
  Data current, {
  required String title,
  required String action,
  bool audio = true,
  bool canRedo = false,
}) {
  final voices = catalogue.choices('audio');
  final writers = catalogue.choices('text');
  String voice = current['audioModel'] ?? 'local';
  String writer = current['notesModel'] ?? _legacy;
  if (!writers.containsKey(writer)) writer = audio ? 'none' : '';
  bool redo = audio;
  return showModalBottomSheet<Data>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) {
        final options = {...writers, if (redo) 'none': 'Alleen transcript'};
        final valid =
            (!redo || voices.containsKey(voice)) && options.containsKey(writer);
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, style: strong),
                gap,
                if (canRedo)
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Audio opnieuw uitschrijven'),
                    subtitle: const Text(
                      'Een nieuw transcript vervangt ook je correcties.',
                    ),
                    value: redo,
                    onChanged: (v) => update(() {
                      redo = v;
                      if (v && writer.isEmpty) writer = 'none';
                    }),
                  ),
                if (redo) ...[
                  _ModelField(
                    'Audio naar tekst',
                    voice,
                    voices,
                    (v) => update(() => voice = v),
                  ),
                  small,
                  Text(
                    voice == 'local'
                        ? 'De audio blijft op je telefoon en VPS.'
                        : 'Je audio gaat naar ${voices[voice]?.split(" · ").last ?? "de gekozen aanbieder"}. Hiervoor kunnen kosten gelden.',
                    style: TextStyle(color: ctx.muted),
                  ),
                  gap,
                ],
                _ModelField(
                  'Notulen',
                  writer,
                  options,
                  (v) => update(() => writer = v),
                ),
                small,
                Text(
                  writer == 'none' ? 'Geen transcript naar een taalmodel.' : 'De aanbieder van dit model ontvangt het transcript voor de notulen.',
                  style: TextStyle(color: ctx.muted),
                ),
                if (writers.isEmpty) ...[
                  small,
                  const Text(
                    'Voeg een API-sleutel toe via Instellingen voor meer modellen.',
                  ),
                ],
                gap,
                FilledButton(
                  onPressed: valid
                      ? () => Navigator.pop(ctx, {
                          'notesModel': writer,
                          if (redo) 'audioModel': voice,
                        })
                      : null,
                  child: Text(action),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Annuleren'),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _KeyEditor extends StatefulWidget {
  final _Home home;
  final Data? account;
  const _KeyEditor(this.home, this.account);
  @override
  State<_KeyEditor> createState() => _KeyEditorState();
}

class _KeyEditorState extends State<_KeyEditor> {
  late final account = widget.account;
  late String provider = account?['provider'] ?? 'DeepSeek';
  final keyInput = TextEditingController(), name = TextEditingController();
  String? error;
  bool saving = false;
  @override
  void dispose() {
    keyInput.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> save({bool remove = false}) async {
    if (saving) return;
    final secret = keyInput.text.trim();
    if (!remove &&
        (!RegExp(r'^[a-zA-Z0-9._-]{12,512}$').hasMatch(secret) ||
            name.text.contains(secret))) {
      setState(() => error = 'Controleer de API-sleutel en de naam.');
      return;
    }
    if (remove) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Sleutel verwijderen?'),
          content: const Text(
            'De sleutel wordt van je VPS verwijderd. Kies daarna zo nodig een ander model. Je opnamen en chats blijven bewaard.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Annuleren'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Verwijderen'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => saving = true);
    final result = await widget.home.changeAccount({
      'op': remove
          ? 'remove'
          : account == null
          ? 'add'
          : 'replace',
      if (account != null) 'id': account!['id'],
      if (account == null) ...{'provider': provider, 'name': name.text.trim()},
      if (!remove) 'key': secret,
    });
    if (!mounted) return;
    if (result == null) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      saving = false;
      error = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final details = widget.home.catalogue.providers[provider];
    final models = [
      ...?details?['audio'] as List?,
      ...?details?['text'] as List?,
    ];
    return AlertDialog(
      title: Text(account == null ? 'API-sleutel toevoegen' : account!['name']),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (account == null) ...[
                _ModelField('Aanbieder', provider, {
                  for (final k in widget.home.catalogue.providers.keys) k: k,
                }, (v) => setState(() => provider = v)),
                small,
                TextField(
                  controller: name,
                  maxLength: 40,
                  decoration: InputDecoration(
                    labelText: 'Naam (optioneel)',
                    hintText: provider,
                    counterText: '',
                  ),
                ),
                small,
              ],
              TextField(
                controller: keyInput,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: account == null
                      ? 'API-sleutel'
                      : 'Nieuwe API-sleutel',
                ),
              ),
              small,
              Text(
                'Alleen opgeslagen op je VPS. De sleutel wordt bij het eerste gebruik gecontroleerd.',
                style: TextStyle(color: context.muted, fontSize: 13),
              ),
              if (models.isNotEmpty) ...[
                small,
                Text(
                  models.join(' · '),
                  style: TextStyle(fontSize: 13, color: context.accent),
                ),
              ],
              if (account != null)
                TextButton.icon(
                  onPressed: saving ? null : () => save(remove: true),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Sleutel verwijderen'),
                  style: TextButton.styleFrom(
                    foregroundColor: context.colors.error,
                  ),
                ),
              if (error != null)
                Text(error!, style: TextStyle(color: context.colors.error)),
              if (saving) const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: const Text('Annuleren'),
        ),
        FilledButton(
          onPressed: saving ? null : () => save(),
          child: const Text('Opslaan'),
        ),
      ],
    );
  }
}
