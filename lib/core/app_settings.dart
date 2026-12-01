import 'package:flutter/material.dart';

import '../data/app_db.dart';

/// Was der Nutzer an der App eingestellt hat. Liegt in der Tabelle `meta`.
class AppSettings extends ChangeNotifier {
  AppSettings(this._db) {
    _themeMode = switch (_db.meta('theme_mode')) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    _album = _db.meta('library_album') == '1';
  }

  final AppDb _db;
  late ThemeMode _themeMode;
  late bool _album;

  /// Hell, dunkel oder wie das Gerät.
  ThemeMode get themeMode => _themeMode;

  set themeMode(ThemeMode mode) {
    if (mode == _themeMode) return;
    _themeMode = mode;
    _db.setMeta('theme_mode', mode.name);
    notifyListeners();
  }

  /// Die Bibliothek zeigt die Karten als Album statt als Liste.
  bool get album => _album;

  set album(bool value) {
    if (value == _album) return;
    _album = value;
    _db.setMeta('library_album', value ? '1' : '0');
    notifyListeners();
  }
}
