import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Colour tokens. Getters, not constants: they follow the light / dark
/// choice ([C.dark], set from the Appearance setting before the app builds).
class C {
  static bool dark = false;
  static Color _p(int light, int night) => Color(dark ? night : light);

  static Color get bg => _p(0xFFF1F4F2, 0xFF0E1513);
  static Color get surface => _p(0xFFFFFFFF, 0xFF18211E);
  static Color get surface2 => _p(0xFFEAF0ED, 0xFF222D29);
  static Color get line => _p(0xFFDBE3DF, 0xFF2D3A35);
  static Color get border => _p(0xFFE4E8EE, 0xFF2D3A35);
  static Color get fg => _p(0xFF12201A, 0xFFE7EFEB);
  static Color get muted => _p(0xFF5D6F66, 0xFF9DB0A7);
  static Color get accent => _p(0xFF0B7A5C, 0xFF34C795);
  static Color get accentSoft => _p(0xFFD9F0E7, 0xFF16382C);
  /// Text/icons ON an accent fill. Dark mode's accent is a light green, so
  /// white on it fails contrast (QA-27); near-black passes.
  static Color get onAccent => _p(0xFFFFFFFF, 0xFF062018);
  static Color get out => _p(0xFFD4F1E3, 0xFF124232);
  static Color get warn => _p(0xFFA15C00, 0xFFF0A541);
  static Color get warnSoft => _p(0xFFFBEAD0, 0xFF3A2B12);
  static Color get bad => _p(0xFFB3261E, 0xFFF2867E);
  static Color get badSoft => _p(0xFFF9DEDC, 0xFF3E1C1A);
}

/// The one brand gradient for hero cards (Deals summary, More header).
const kBrandGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xFF0B7A5C), Color(0xFF0E9F76)],
);

/// The page backdrop: a warm cream wash at the top fading through mint to a
/// soft blue at the bottom, instead of a flat grey. White cards sit on it.
LinearGradient get kPageGradient => LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: C.dark
          ? const [Color(0xFF1B1A12), Color(0xFF0F1714), Color(0xFF0E1522)]
          : const [Color(0xFFFFF3D3), Color(0xFFF1F8F2), Color(0xFFE3ECFA)],
      stops: const [0, 0.45, 1],
    );

/// Edge of the floating nav bar: the same three hues, stronger.
LinearGradient get kNavEdgeGradient => LinearGradient(
      colors: C.dark
          ? const [Color(0xFF6B5A22), Color(0xFF2E6B55), Color(0xFF34497A)]
          : const [Color(0xFFF5DC8E), Color(0xFFA9DCC6), Color(0xFFAFC6F2)],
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
        decoration: BoxDecoration(gradient: kPageGradient),
        child: child,
      ),
    );
  }
}

/// Shown where a figure has no value. QA-23: a lone em dash, drawn by the
/// phone's system font at the KPI tiles' heavy weight, read as a thick black
/// bar. Words do not.
const kNoValue = 'N/A';


/// Spec section 4: 44pt minimum touch targets.
const double kHit = 44;

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: C.accent,
    brightness: C.dark ? Brightness.dark : Brightness.light,
  ).copyWith(primary: C.accent, surface: C.surface, onSurface: C.fg);
  OutlineInputBorder border() => OutlineInputBorder(
    borderRadius: BorderRadius.circular(10),
    borderSide: BorderSide(color: C.line),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: C.dark ? Brightness.dark : Brightness.light,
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
    // Any indicator not replaced by AppLoader (ui/polish.dart) still matches.
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: C.accent,
      linearTrackColor: C.accentSoft,
      circularTrackColor: C.accentSoft,
      strokeCap: StrokeCap.round,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: C.surface,
      surfaceTintColor: Colors.transparent,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: C.surface,
      surfaceTintColor: Colors.transparent,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      // Explicit: on a transparent bar Flutter guesses "dark background" and
      // turns the clock, battery and signal icons WHITE on our light shade.
      systemOverlayStyle: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        // Android: black icons on light, white on dark.
        statusBarIconBrightness: C.dark ? Brightness.light : Brightness.dark,
        statusBarBrightness: C.dark ? Brightness.dark : Brightness.light, // iOS
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness:
            C.dark ? Brightness.light : Brightness.dark,
      ),
      foregroundColor: C.fg,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: TextStyle(
        fontSize: 19,
        fontWeight: FontWeight.w600,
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
              ? FontWeight.w600
              : FontWeight.w600,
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
    dividerTheme: DividerThemeData(color: C.line, space: 1, thickness: 1),
  );
}
