// ignore: deprecated_member_use
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/config.dart';
import 'core/http_client.dart';
import 'core/secure_storage.dart';
import 'core/theme.dart';
import 'router.dart';
import 'state/appearance.dart';
import 'screens/lock_gate.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Draw under Android's gesture bar with no white scrim, so the floating nav
  // bar sits on the page rather than on a separate strip.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarContrastEnforced: false,
    systemNavigationBarIconBrightness: Brightness.dark,
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
  ));
  if (!Config.isSet) {
    runApp(const _MissingConfig());
    return;
  }
  await Supabase.initialize(
    url: Config.supabaseUrl,
    publishableKey: Config.supabaseAnonKey,
    authOptions: FlutterAuthClientOptions(localStorage: SecureSessionStorage()),
    httpClient: appHttpClient,
  );
  await loadThemeMode();
  runApp(const ProviderScope(retry: noAutoRetry, child: ConverseApp()));
}

class ConverseApp extends ConsumerStatefulWidget {
  const ConverseApp({super.key});
  @override
  ConsumerState<ConverseApp> createState() => _ConverseAppState();
}

class _ConverseAppState extends ConsumerState<ConverseApp>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  // Light <-> dark is a CROSS-FADE: the old screen is captured as a picture,
  // everything switches palette underneath in one frame, and the picture
  // fades away. Switching in place flickered: Material's theme animated on
  // its own clock while colours read from [C] changed a frame later, so for
  // a moment the screen was half one theme and half the other.
  final _boundary = GlobalKey();
  late final _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  )..addStatusListener((s) {
      if (s == AnimationStatus.dismissed && _snapshot != null) {
        setState(() {
          _snapshot?.dispose();
          _snapshot = null;
        });
      }
    });
  ui.Image? _snapshot;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _fade.dispose();
    _snapshot?.dispose();
    super.dispose();
  }

  /// Captures the current screen so the switch can fade from it.
  void _captureForFade() {
    // This state sits ABOVE MaterialApp, so there is no MediaQuery here:
    // read reduced motion and the pixel ratio from the platform / view.
    final platform = WidgetsBinding.instance.platformDispatcher;
    if (platform.accessibilityFeatures.disableAnimations) return;
    final ro = _boundary.currentContext?.findRenderObject();
    if (ro is! RenderRepaintBoundary || ro.debugNeedsPaint) return;
    try {
      final img = ro.toImageSync(pixelRatio: View.of(context).devicePixelRatio);
      _snapshot?.dispose();
      _snapshot = img;
      _fade.value = 1;
      _fade.reverse();
    } catch (_) {
      // No picture, no fade: the switch still happens, just instantly.
    }
  }

  // "System" follows the phone: repaint when the phone switches.
  @override
  void didChangePlatformBrightness() {
    if (ref.read(appearanceProvider) == ThemeMode.system) _captureForFade();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // Fires BEFORE the rebuild that applies the new palette, while the old
    // screen is still on the glass.
    ref.listen(appearanceProvider, (prev, next) {
      final platform =
          WidgetsBinding.instance.platformDispatcher.platformBrightness;
      if (prev != null &&
          resolveDark(prev, platform) != resolveDark(next, platform)) {
        _captureForFade();
      }
    });
    final mode = ref.watch(appearanceProvider);
    final platform =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    if (applyPalette(resolveDark(mode, platform))) {
      // Most widgets read C directly; repaint all of them next frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) rebuildEverything(context);
      });
    }
    return MaterialApp.router(
      title: 'Converse360',
      theme: buildTheme(),
      // No lerp: the cross-fade below does the transition, and a theme that
      // animates separately from [C] is exactly the flicker it replaces.
      themeAnimationDuration: Duration.zero,
      routerConfig: ref.watch(routerProvider),
      debugShowCheckedModeBanner: false,
      // C2-10: Indian English, so a date typed into a picker is dd/mm/yyyy —
      // the order every date in the app is shown in. Without it Material
      // fell back to en_US and asked for mm/dd/yyyy.
      locale: const Locale('en', 'IN'),
      supportedLocales: const [Locale('en', 'IN'), Locale('en', 'US')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      // The shaded backdrop is painted ONCE, behind every route: scaffolds
      // are transparent. Doing it in the page-transition theme alone is not
      // enough — go_router may build pages that never consult that theme,
      // and then every screen showed the black window behind it.
      builder: (_, child) => Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            key: _boundary,
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: kPageGradient),
              child: LockGate(child: child ?? const SizedBox.shrink()),
            ),
          ),
          if (_snapshot != null)
            IgnorePointer(
              child: FadeTransition(
                opacity: CurvedAnimation(
                    parent: _fade, curve: Curves.easeInOutCubic),
                child: RawImage(image: _snapshot, fit: BoxFit.fill),
              ),
            ),
        ],
      ),
    );
  }
}

class _MissingConfig extends StatelessWidget {
  const _MissingConfig();
  @override
  Widget build(BuildContext context) => const MaterialApp(
    home: Scaffold(
      body: Padding(
        padding: EdgeInsets.all(24),
        child: Center(
          child: Text(
            'Missing configuration.\n\nRun with:\nflutter run --dart-define-from-file=env.json\n\n(copy env.example.json to env.json)',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ),
  );
}
