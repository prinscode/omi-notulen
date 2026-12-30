part of 'main.dart';

const _night = Color(0xff0d1715);
const _nightCard = Color(0xff192824);

extension _Palette on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  Color get muted => colors.onSurfaceVariant;
  Color get accent => colors.secondary;
}

Future<ThemeMode> loadTheme() async {
  try {
    final stored = await channel.invokeMethod<String>('theme');
    return ThemeMode.values.where((m) => m.name == stored).firstOrNull ??
        ThemeMode.system;
  } on PlatformException {
    return ThemeMode.system;
  } on MissingPluginException {
    return ThemeMode.system;
  }
}

class Notulen extends StatefulWidget {
  const Notulen({super.key, this.initialMode = ThemeMode.system});
  final ThemeMode initialMode;

  @override
  State<Notulen> createState() => _NotulenState();
}

class _NotulenState extends State<Notulen> {
  late ThemeMode mode = widget.initialMode;

  Future<void> selectMode(ThemeMode value) async {
    if (value == mode) return;
    setState(() => mode = value);
    try {
      await channel.invokeMethod<void>('setTheme', {'text': value.name});
    } on PlatformException {
      if (mounted && mode == value) {
        messenger.currentState?.showSnackBar(
          const SnackBar(
            content: Text('Het thema kon niet worden opgeslagen.'),
          ),
        );
      }
    }
  }

  final messenger = GlobalKey<ScaffoldMessengerState>();

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    scaffoldMessengerKey: messenger,
    title: 'Omi Notulen',
    theme: _appTheme(Brightness.light),
    darkTheme: _appTheme(Brightness.dark),
    themeMode: mode,
    builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
      value: _bars(context.colors.brightness),
      child: child!,
    ),
    home: Home(mode: mode, onThemeChanged: selectMode),
  );
}

SystemUiOverlayStyle _bars(Brightness brightness) {
  final icons = brightness == Brightness.dark
      ? Brightness.light
      : Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: icons,
    systemNavigationBarIconBrightness: icons,
    systemNavigationBarColor: Colors.transparent,
  );
}

ThemeData _appTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final background = dark ? _night : bg;
  final card = dark ? _nightCard : Colors.white;
  final text = dark ? const Color(0xffeef5ed) : ink;
  final secondary = dark ? const Color(0xffafc3b9) : const Color(0xff5d7169);
  final scheme = ColorScheme.fromSeed(seedColor: ink, brightness: brightness)
      .copyWith(
        primary: dark ? lime : ink,
        onPrimary: dark ? ink : Colors.white,
        secondary: dark ? const Color(0xffb3e597) : const Color(0xff33694c),
        secondaryContainer: dark ? const Color(0xff304b3c) : pale,
        onSecondaryContainer: dark ? lime : ink,
        surface: background,
        surfaceContainerLow: card,
        surfaceContainer: card,
        surfaceContainerHigh: dark ? const Color(0xff21332d) : Colors.white,
        onSurface: text,
        onSurfaceVariant: secondary,
        outlineVariant: dark
            ? const Color(0xff364940)
            : const Color(0xffdce4d9),
        error: dark ? const Color(0xffffa99c) : const Color(0xffab352d),
        onError: dark ? const Color(0xff511009) : Colors.white,
        surfaceTint: Colors.transparent,
      );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    scaffoldBackgroundColor: background,
    colorScheme: scheme,
    cardColor: card,
    canvasColor: card,
    dividerColor: scheme.outlineVariant,
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      foregroundColor: text,
      systemOverlayStyle: _bars(brightness),
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: background,
      indicatorColor: lime,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected) ? ink : secondary,
        ),
      ),
      height: 72,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: card,
      hintStyle: TextStyle(color: secondary),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 52),
        textStyle: const TextStyle(
          fontFamily: 'Roboto',
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}

class _ThemeSelector extends StatelessWidget {
  const _ThemeSelector(this.mode, this.select);
  final ThemeMode mode;
  final ValueChanged<ThemeMode> select;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (option, label) in const [
          (ThemeMode.system, 'Systeem'),
          (ThemeMode.light, 'Licht'),
          (ThemeMode.dark, 'Donker'),
        ]) ...[
          if (option != ThemeMode.system) const SizedBox(width: 10),
          Expanded(
            child: Semantics(
              selected: mode == option,
              button: true,
              inMutuallyExclusiveGroup: true,
              child: Material(
                clipBehavior: Clip.antiAlias,
                color: mode == option
                    ? colors.secondaryContainer
                    : colors.surfaceContainer,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: BorderSide(
                    color: mode == option
                        ? colors.primary
                        : colors.outlineVariant,
                    width: mode == option ? 2 : 1,
                  ),
                ),
                child: InkWell(
                  onTap: () => select(option),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(9, 10, 9, 11),
                    child: Column(
                      children: [
                        Stack(
                          children: [
                            CustomPaint(
                              size: const Size(double.infinity, 58),
                              painter: _ThemePreview(option),
                            ),
                            if (mode == option)
                              Positioned(
                                right: 2,
                                top: 2,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: lime,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: ink),
                                  ),
                                  child: const Icon(
                                    Icons.check_rounded,
                                    size: 16,
                                    color: ink,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        small,
                        Text(
                          label,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: mode == option
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: mode == option
                                ? colors.onSecondaryContainer
                                : colors.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _ThemePreview extends CustomPainter {
  const _ThemePreview(this.mode);
  final ThemeMode mode;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final pen = Paint();
    final frame = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(10),
    );
    void box(
      double x,
      double y,
      double width,
      double h,
      double r,
      Color color,
    ) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, width, h),
          Radius.circular(r),
        ),
        pen..color = color,
      );
    }

    void sample(bool dark) {
      canvas.drawRRect(frame, pen..color = dark ? _night : bg);
      box(8, 8, 7, 7, 2, dark ? lime : ink);
      box(19, 10, w * .34, 3, 2, dark ? Colors.white : ink);
      box(7, 20, w - 14, 31, 6, dark ? const Color(0xff25473c) : ink);
      for (var i = 0; i < 11; i++) {
        final height = const [3, 6, 9, 5, 7, 13, 9, 4, 8, 6, 3][i].toDouble();
        box(12 + i * (w - 26) / 10, 30 - height / 2, 2, height, 1, lime);
      }
      box(13, 40, w - 26, 5, 3, lime);
    }

    sample(mode == ThemeMode.dark);
    if (mode == ThemeMode.system) {
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(w / 2, 0, w / 2, size.height));
      sample(true);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ThemePreview old) => old.mode != mode;
}

class _MeetingMenu extends StatelessWidget {
  const _MeetingMenu({required this.canRegenerate, required this.select});
  final bool canRegenerate;
  final ValueChanged<String> select;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    PopupMenuItem<String> action(String key, String title, IconData icon) {
      final danger = key == 'delete';
      return PopupMenuItem(
        value: key,
        height: 56,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: danger
                    ? scheme.error.withValues(alpha: .11)
                    : scheme.secondaryContainer,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(
                icon,
                size: 19,
                color: danger ? scheme.error : scheme.onSecondaryContainer,
              ),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Text(
                title,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                  color: danger ? scheme.error : scheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return PopupMenuButton<String>(
      tooltip: 'Meer opties',
      icon: const Icon(Icons.more_vert_rounded),
      position: PopupMenuPosition.under,
      offset: const Offset(-12, 4),
      color: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 10,
      shadowColor: Colors.black.withValues(alpha: .32),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: scheme.outlineVariant, width: .8),
      ),
      constraints: const BoxConstraints(minWidth: 248, maxWidth: 304),
      menuPadding: const EdgeInsets.symmetric(vertical: 6),
      onSelected: select,
      itemBuilder: (_) => [
        action('rename', 'Titel wijzigen', Icons.edit_outlined),
        if (canRegenerate)
          action('retry', 'Nieuwe notulen maken', Icons.auto_awesome_outlined),
        PopupMenuDivider(
          indent: 16,
          endIndent: 16,
          height: 10,
          color: scheme.outlineVariant,
        ),
        action('delete', 'Verwijderen', Icons.delete_outline_rounded),
      ],
    );
  }
}
