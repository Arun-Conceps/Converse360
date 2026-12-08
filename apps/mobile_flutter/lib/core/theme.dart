import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Tokens lifted from mobile-app-prototype.html (light mode only for v1).
class C {
  static const bg = Color(0xFFF1F4F2);
  static const surface = Color(0xFFFFFFFF);
  static const surface2 = Color(0xFFEAF0ED);
  static const line = Color(0xFFDBE3DF);
  static const fg = Color(0xFF12201A);
  static const muted = Color(0xFF5D6F66);
  static const accent = Color(0xFF0B7A5C);
  static const accentSoft = Color(0xFFD9F0E7);
  static const out = Color(0xFFD4F1E3);
  static const warn = Color(0xFFA15C00);
  static const warnSoft = Color(0xFFFBEAD0);
  static const bad = Color(0xFFB3261E);
  static const badSoft = Color(0xFFF9DEDC);
}

/// The one brand gradient for hero cards (Deals summary, More header).
const kBrandGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xFF0B7A5C), Color(0xFF0E9F76)],
);

/// The page backdrop: a warm cream wash at the top fading through mint to a
/// soft blue at the bottom, instead of a flat grey. White cards sit on it.
const kPageGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xFFFFF3D3), Color(0xFFF1F8F2), Color(0xFFE3ECFA)],
  stops: [0, 0.45, 1],
);

/// Edge of the floating nav bar: the same three hues, stronger.
const kNavEdgeGradient = LinearGradient(
  colors: [Color(0xFFF5DC8E), Color(0xFFA9DCC6), Color(0xFFAFC6F2)],
);

/// Paints [kPageGradient] behind EVERY route, so each screen gets the shade
/// with no per-screen code and a pushed page still covers the one beneath
/// (scaffolds are transparent; this box is what makes a page opaque).
class _ShadedPages extends PageTransitionsBuilder {
  const _ShadedPages();
  static const _platform = PageTransitionsTheme();
  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return _platform.buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      DecoratedBox(
        decoration: const BoxDecoration(gradient: kPageGradient),
        child: child,
      ),
    );
  }
}

/// Spec section 4: 44pt minimum touch targets.
const double kHit = 44;

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: C.accent)
      .copyWith(primary: C.accent, surface: C.surface);
  OutlineInputBorder border() => OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: const BorderSide(color: C.line),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.transparent,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: _ShadedPages(),
        TargetPlatform.iOS: _ShadedPages(),
        TargetPlatform.windows: _ShadedPages(),
        TargetPlatform.macOS: _ShadedPages(),
        TargetPlatform.linux: _ShadedPages(),
      },
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: C.surface,
      surfaceTintColor: Colors.transparent,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: C.surface,
      surfaceTintColor: Colors.transparent,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      // Explicit: on a transparent bar Flutter guesses "dark background" and
      // turns the clock, battery and signal icons WHITE on our light shade.
      systemOverlayStyle: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark, // Android: black icons
        statusBarBrightness: Brightness.light, // iOS: black icons
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      foregroundColor: C.fg,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: TextStyle(
        fontSize: 19,
        fontWeight: FontWeight.w700,
        color: C.fg,
      ),
    ),
    // Selected tab: filled icon on a green pill, green bold label. The rest stay
    // muted, so where you are is the only coloured thing in the bar.
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: C.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      height: 70,
      indicatorColor: C.accent,
      indicatorShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
      ),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          size: 23,
          color: s.contains(WidgetState.selected) ? Colors.white : C.muted,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontSize: 12,
          fontWeight: s.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
          color: s.contains(WidgetState.selected) ? C.accent : C.muted,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: C.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: border(),
      enabledBorder: border(),
    ),
    dividerTheme: const DividerThemeData(color: C.line, space: 1, thickness: 1),
  );
}
