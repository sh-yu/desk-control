import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'features/actions/actions.dart';
import 'features/audio/audio.dart';
import 'features/home/music.dart';
import 'features/remote/remote.dart';
import 'features/settings/settings.dart';
import 'features/system/metrics.dart';
import 'networking/desk_connection.dart';
import 'ui/common.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: DeskApp()));
}

class DeskApp extends ConsumerStatefulWidget {
  const DeskApp({super.key});
  @override
  ConsumerState<DeskApp> createState() => _DeskAppState();
}

class _DeskAppState extends ConsumerState<DeskApp> {
  static const platform = MethodChannel('deskcontrol/platform');
  final settings = DeskSettings();
  final navigator = GlobalKey<NavigatorState>();
  late final DeskConnection desk;
  late final AppLifecycleListener lifecycle;
  int tab = 0;
  int artRevision = 0;
  Color? albumAccent;
  bool active = true;
  bool restored = false;
  String? shortcut;

  @override
  void initState() {
    super.initState();
    desk = ref.read(connectionProvider);
    desk.discover = (pin) async {
      try {
        return await platform.invokeMethod<String>('discover', pin);
      } on PlatformException {
        return null;
      } on MissingPluginException {
        return null;
      }
    };
    settings.addListener(change);
    desk.artwork.addListener(sampleArt);
    platform.setMethodCallHandler((call) async {
      if (call.method == 'shortcut') {
        shortcut = call.arguments as String;
        if (restored) applyShortcut();
      } else if (call.method == 'networkAvailable' && restored) {
        unawaited(desk.connect());
      }
    });
    lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.inactive) {
          desk.send('input.release_all', const {}, input: true);
        }
        if (state == AppLifecycleState.resumed) {
          active = true;
          desk.setActive(true);
          unawaited(nativeDisplay());
        } else if (state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.detached) {
          active = false;
          desk.setActive(false);
          unawaited(nativeDisplay());
        }
      },
    );
    unawaited(restore());
  }

  Future<void> restore() async {
    try {
      await settings.load();
    } on Exception {
      /* Use defaults when settings are unavailable. */
    }
    try {
      shortcut ??= await platform.invokeMethod<String>('takeShortcut');
    } on MissingPluginException {
      // The Android channel is absent in widget tests.
    }
    if (!mounted) return;
    restored = true;
    select(
      settings.remember ? settings.lastTab : settings.defaultTab,
      save: false,
    );
    applyShortcut();
    unawaited(nativeDisplay());
    unawaited(desk.restore());
  }

  void applyShortcut() {
    final destination = shortcut;
    shortcut = null;
    if (destination == null) return;
    navigator.currentState?.popUntil((route) => route.isFirst);
    switch (destination) {
      case 'home':
        select(0);
      case 'remote':
        select(1);
      case 'audio':
        select(2);
      case 'actions':
        select(3);
      case 'wake':
        navigator.currentState?.push(
          MaterialPageRoute<void>(builder: (_) => SettingsPage(desk, settings)),
        );
    }
  }

  void select(int index, {bool save = true}) {
    setState(() => tab = index);
    if (save) settings.update('lastTab', index);
    desk.setView(tabIds[index]);
  }

  void change() {
    setState(() {});
    unawaited(nativeDisplay());
    sampleArt();
  }

  Future<void> nativeDisplay() async {
    try {
      await platform.invokeMethod<void>('keepAwake', settings.dock && active);
    } on MissingPluginException {
      // The Android channel is absent in widget tests.
    }
  }

  void sampleArt() {
    final ticket = ++artRevision;
    final bytes = desk.artwork.value;
    if (bytes == null || settings.theme != DeskTheme.artwork) {
      if (albumAccent != null) setState(() => albumAccent = null);
      return;
    }
    unawaited(colorFrom(bytes, ticket));
  }

  Future<void> colorFrom(Uint8List bytes, int ticket) async {
    try {
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 16,
        targetHeight: 16,
      );
      final image = (await codec.getNextFrame()).image;
      try {
        final data = await image.toByteData();
        if (data == null || !mounted || ticket != artRevision) return;
        var red = 0, green = 0, blue = 0, weight = 0;
        for (var i = 0; i + 3 < data.lengthInBytes; i += 4) {
          final r = data.getUint8(i),
              g = data.getUint8(i + 1),
              b = data.getUint8(i + 2);
          final hi = [r, g, b].reduce((x, y) => x > y ? x : y);
          final lo = [r, g, b].reduce((x, y) => x < y ? x : y);
          final w = hi - lo;
          red += r * w;
          green += g * w;
          blue += b * w;
          weight += w;
        }
        if (weight > 0) {
          final base = Color.fromARGB(
            255,
            red ~/ weight,
            green ~/ weight,
            blue ~/ weight,
          );
          setState(
            () => albumAccent = HSLColor.fromColor(
              base,
            ).withLightness(.72).toColor(),
          );
        }
      } finally {
        image.dispose();
        codec.dispose();
      }
    } on Exception {
      /* Keep the normal accent when artwork cannot be decoded. */
    }
  }

  ThemeData themeFor(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final bedtime = settings.theme == DeskTheme.bedtime;
    final oled = bedtime || settings.theme == DeskTheme.oled;
    final accent = bedtime
        ? const Color(0xffd3a08f)
        : albumAccent ?? const Color(0xffb6d5bf);
    final base = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: brightness,
    );
    final c = dark
        ? base.copyWith(
            primary: accent,
            onPrimary: const Color(0xff1b3023),
            surface: oled ? Colors.black : const Color(0xff101114),
            surfaceContainer: oled
                ? const Color(0xff141416)
                : const Color(0xff22252a),
            surfaceContainerHigh: const Color(0xff292d32),
            onSurface: const Color(0xfff1f2f4),
            onSurfaceVariant: const Color(0xffaab1bb),
            outlineVariant: const Color(0xff363a40),
            error: const Color(0xffe58b8b),
          )
        : base;
    final theme = ThemeData(
      useMaterial3: true,
      colorScheme: c,
      brightness: brightness,
      scaffoldBackgroundColor: c.surface,
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          side: BorderSide(color: c.outlineVariant),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: c.surfaceContainer,
        indicatorColor: c.primaryContainer,
        height: 68,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      ),
    );
    return theme.copyWith(
      textTheme: theme.textTheme.copyWith(
        headlineSmall: theme.textTheme.headlineSmall?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -.6,
        ),
        titleLarge: theme.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -.3,
        ),
        titleMedium: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: navigator,
    title: 'DESK CONTROL',
    theme: themeFor(Brightness.light),
    darkTheme: themeFor(Brightness.dark),
    themeMode: switch (settings.theme) {
      DeskTheme.system => ThemeMode.system,
      DeskTheme.light => ThemeMode.light,
      _ => ThemeMode.dark,
    },
    debugShowCheckedModeBanner: false,
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: const [Locale('en'), Locale('ko')],
    home: _Dashboard(desk, settings, tab, select),
  );

  @override
  void dispose() {
    lifecycle.dispose();
    platform.setMethodCallHandler(null);
    desk.artwork.removeListener(sampleArt);
    settings.removeListener(change);
    settings.dispose();
    super.dispose();
  }
}

class _Dashboard extends StatefulWidget {
  const _Dashboard(this.desk, this.settings, this.tab, this.select);
  final DeskConnection desk;
  final DeskSettings settings;
  final int tab;
  final ValueChanged<int> select;
  @override
  State<_Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<_Dashboard> {
  late final history = MetricHistory(widget.desk);

  @override
  void initState() {
    super.initState();
    widget.desk.error.addListener(report);
  }

  void report() {
    if (!mounted) return;
    final code = widget.desk.error.value;
    widget.desk.error.value = null;
    if (code == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(
          code == 'forbidden'
              ? tr(
                  context,
                  'The PC denied this action.',
                  'PC에서 이 동작을 허용하지 않았습니다.',
                )
              : tr(
                  context,
                  'The PC could not complete this action.',
                  'PC에서 이 동작을 완료할 수 없습니다.',
                ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    widget.desk.error.removeListener(report);
    history.dispose();
    super.dispose();
  }

  void pair() => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => PairPage(widget.desk)));

  @override
  Widget build(BuildContext context) {
    final desk = widget.desk;
    final colors = Theme.of(context).colorScheme;
    final icons = [
      Icons.dashboard_outlined,
      Icons.touch_app_outlined,
      Icons.equalizer,
      Icons.bolt_outlined,
      Icons.monitor_heart_outlined,
    ];
    final ime = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: widget.tab == 0 ? 58 : 67,
        title: ListenableBuilder(
          listenable: Listenable.merge([desk.pc, desk.status]),
          builder: (context, _) {
            final status = desk.status.value;
            final label = switch (status) {
              DeskStatus.connected => tr(context, 'Connected', '연결됨'),
              DeskStatus.connecting => tr(context, 'Connecting', '연결 중'),
              DeskStatus.reconnecting => tr(context, 'Reconnecting', '다시 연결 중'),
              DeskStatus.offline => tr(context, 'Offline', '오프라인'),
              DeskStatus.authRequired => tr(context, 'Pair again', '다시 페어링 필요'),
            };
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  desk.pc.value ?? 'DESK CONTROL',
                  style: Theme.of(context).textTheme.titleLarge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Row(
                  children: [
                    Icon(
                      status == DeskStatus.connected
                          ? Icons.circle
                          : Icons.circle_outlined,
                      size: 9,
                      color: status == DeskStatus.connected
                          ? colors.primary
                          : colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label,
                        style: Theme.of(context).textTheme.bodySmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
        actions: [
          IconButton(
            tooltip: tr(context, 'Settings', '설정'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SettingsPage(desk, widget.settings),
              ),
            ),
          ),
          const SizedBox(width: 7),
        ],
      ),
      bottomNavigationBar: ime
          ? null
          : NavigationBar(
              selectedIndex: widget.tab,
              onDestinationSelected: widget.select,
              destinations: [
                for (var i = 0; i < icons.length; i++)
                  NavigationDestination(
                    icon: Icon(icons[i]),
                    label: tabLabel(context, i),
                  ),
              ],
            ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: ListenableBuilder(
              listenable: Listenable.merge([desk.status, desk.capabilities]),
              builder: (context, _) {
                if (!desk.connected) {
                  final status = desk.status.value;
                  return PageList(
                    children: [
                      EmptyPanel(
                        Icons.desktop_windows_outlined,
                        desk.paired
                            ? tr(context, 'PC connection', 'PC 연결')
                            : tr(context, 'Link your PC', 'PC 연결하기'),
                        desk.paired
                            ? tr(
                                context,
                                'Check that the Windows host is running on the same local network.',
                                'Windows 호스트가 같은 로컬 네트워크에서 실행 중인지 확인하세요.',
                              )
                            : tr(
                                context,
                                'Pair with the Windows host to control its music, audio and desktop.',
                                'Windows 호스트와 페어링해 음악, 볼륨 및 PC를 제어하세요.',
                              ),
                        action:
                            status == DeskStatus.connecting ||
                                status == DeskStatus.reconnecting
                            ? const LinearProgressIndicator()
                            : FilledButton.icon(
                                icon: const Icon(Icons.qr_code_scanner),
                                onPressed: pair,
                                label: Text(tr(context, 'Pair a PC', 'PC 페어링')),
                              ),
                      ),
                    ],
                  );
                }
                return switch (widget.tab) {
                  0 => _Home(desk, history, openSystem: () => widget.select(4)),
                  1 => RemoteView(
                    desk,
                    sensitivity: widget.settings.sensitivity,
                    reverse: widget.settings.reverse,
                    tap: widget.settings.tap,
                    haptic: widget.settings.haptic,
                    scrollSensitivity: widget.settings.scroll,
                  ),
                  2 => PageList(
                    children: desk.allows(2)
                        ? [MasterVolume(desk), Mixer(desk), OutputDevices(desk)]
                        : [restricted(context)],
                  ),
                  3 =>
                    desk.allows(16)
                        ? ActionsView(desk)
                        : PageList(children: [restricted(context)]),
                  _ =>
                    desk.allows(32)
                        ? Metrics(history)
                        : PageList(children: [restricted(context)]),
                };
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget restricted(BuildContext context) => EmptyPanel(
    Icons.lock_outline,
    tr(context, 'Permission required', '권한 필요'),
    tr(
      context,
      'Grant this device access from the Windows tray.',
      'Windows 트레이에서 이 기기에 권한을 부여하세요.',
    ),
  );
}

class _Home extends StatelessWidget {
  const _Home(this.desk, this.history, {required this.openSystem});
  final DeskConnection desk;
  final MetricHistory history;
  final VoidCallback openSystem;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      final wide = size.maxWidth >= 680;
      final music = MusicCard(desk);
      final volume = MasterVolume(desk, dial: wide, compact: true);
      Widget row(Widget a, Widget b, int first, int second) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: first, child: a),
          const SizedBox(width: 10),
          Expanded(flex: second, child: b),
        ],
      );
      return CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  if (wide && desk.allows(1) && desk.allows(2))
                    row(music, volume, 9, 3)
                  else ...[
                    if (desk.allows(1)) music,
                    if (desk.allows(2)) volume,
                  ],
                ],
              ),
            ),
          ),
          if (desk.allows(32))
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              sliver: SliverFillRemaining(
                hasScrollBody: false,
                child: HomeVitals(history, openSystem: openSystem),
              ),
            ),
        ],
      );
    },
  );
}
