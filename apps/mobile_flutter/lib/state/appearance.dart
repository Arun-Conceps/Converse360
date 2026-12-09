import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/theme.dart';

const _key = 'c360.theme';

/// Read once in main() before the first frame, so a dark-mode user never
/// sees a flash of the light theme.
ThemeMode initialThemeMode = ThemeMode.light;

Future<void> loadThemeMode() async {
  final p = await SharedPreferences.getInstance();
  initialThemeMode = switch (p.getString(_key)) {
    'dark' => ThemeMode.dark,
    'system' => ThemeMode.system,
    // Nothing chosen yet: light, the look everyone has had so far.
    _ => ThemeMode.light,
  };
}

/// Light / Dark / System — per phone, remembered.
class Appearance extends Notifier<ThemeMode> {
  @override
  ThemeMode build() => initialThemeMode;

  Future<void> set(ThemeMode m) async {
    state = m;
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, m.name);
  }
}

final appearanceProvider =
    NotifierProvider<Appearance, ThemeMode>(Appearance.new);

/// Whether the dark palette applies, given the choice and the phone setting.
bool resolveDark(ThemeMode m, Brightness platform) => switch (m) {
      ThemeMode.dark => true,
      ThemeMode.light => false,
      ThemeMode.system => platform == Brightness.dark,
    };

/// Colours are read from [C] directly by most widgets, so a theme change
/// alone would not repaint them: mark the whole tree for rebuild.
void rebuildEverything(BuildContext context) {
  void walk(Element e) {
    e.markNeedsBuild();
    e.visitChildren(walk);
  }

  (context as Element).visitChildren(walk);
}

/// Applies the palette for [dark]. Returns true when it changed.
bool applyPalette(bool dark) {
  if (C.dark == dark) return false;
  C.dark = dark;
  return true;
}
