import 'dart:io';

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
    final sort = _db.meta('library_sort');
    _librarySort = librarySorts.containsKey(sort) ? sort! : 'neu';
    _dataHintDismissed = _db.meta('data_hint_dismissed') == '1';
    final high = _db.meta('scan_high_res');
    _scanHighRes = high == null ? scanHighResDefault : high == '1';
  }

  /// Auf dem iPhone ist die hohe Auflösung der Normalfall: Dort ist sie
  /// erprobt worden. Android-Geräte sind zu verschieden, da bleibt sie eine
  /// Wahl.
  static bool get scanHighResDefault => Platform.isIOS;

  /// Wonach die Bibliothek sortiert sein kann, mit der Beschriftung.
  static const librarySorts = {'neu': 'Neueste zuerst', 'name': 'Nach Name', 'wert': 'Wertvollste zuerst'};

  final AppDb _db;
  late ThemeMode _themeMode;
  late bool _album;
  late String _librarySort;
  late bool _dataHintDismissed;
  late bool _scanHighRes;

  /// Hell, dunkel oder wie das Gerät.
  ThemeMode get themeMode => _themeMode;

  set themeMode(ThemeMode mode) {
    if (mode == _themeMode) return;
    _themeMode = mode;
    _db.setMeta('theme_mode', mode.name);
    notifyListeners();
  }

  /// Schlüssel aus [librarySorts].
  String get librarySort => _librarySort;

  set librarySort(String value) {
    if (value == _librarySort || !librarySorts.containsKey(value)) return;
    _librarySort = value;
    _db.setMeta('library_sort', value);
    notifyListeners();
  }

  /// Der Hinweis auf dem Scan, dass Kartendaten fehlen, ist weggetippt.
  bool get dataHintDismissed => _dataHintDismissed;

  void dismissDataHint() {
    if (_dataHintDismissed) return;
    _dataHintDismissed = true;
    _db.setMeta('data_hint_dismissed', '1');
    notifyListeners();
  }

  /// Die Kamera liefert dem Scan Bilder in doppelter Auflösung (4K), damit
  /// die kleine Schrift (Sammlernummer, Druckcode) groß genug ankommt.
  bool get scanHighRes => _scanHighRes;

  set scanHighRes(bool value) {
    if (value == _scanHighRes) return;
    _scanHighRes = value;
    _db.setMeta('scan_high_res', value ? '1' : '0');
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
