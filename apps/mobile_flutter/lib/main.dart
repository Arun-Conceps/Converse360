// ignore: deprecated_member_use
import 'package:flutter/material.dart';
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
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // "System" follows the phone: repaint when the phone switches.
  @override
  void didChangePlatformBrightness() => setState(() {});

  @override
  Widget build(BuildContext context) {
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
      builder: (_, child) => DecoratedBox(
        decoration: BoxDecoration(gradient: kPageGradient),
        child: LockGate(child: child ?? const SizedBox.shrink()),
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
