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
    // Bis 0.9.8 hieß der Schlüssel scan_high_res und war auf dem iPhone
    // an. Auf Stoves iPhone 14 Pro wurde das Handy damit heiß und das Bild
    // ruckelte; seit 0.9.9 ist 4K eine Wahl und beginnt für alle bei aus.
    _scanHighRes = _db.meta('scan_4k') == '1';
    _ygoAskRarity = _db.meta('ygo_ask_rarity') != '0';
  }

  /// Wonach die Bibliothek sortiert sein kann, mit der Beschriftung.
  static const librarySorts = {'neu': 'Neueste zuerst', 'name': 'Nach Name', 'wert': 'Wertvollste zuerst'};

  final AppDb _db;
  late ThemeMode _themeMode;
  late bool _album;
  late String _librarySort;
  late bool _dataHintDismissed;
  late bool _scanHighRes;
  late bool _ygoAskRarity;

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
  /// sehr kleine Schrift groß genug ankommt. Das kostet Akku und macht das
  /// Handy warm, darum ist es eine Wahl.
  bool get scanHighRes => _scanHighRes;

  set scanHighRes(bool value) {
    if (value == _scanHighRes) return;
    _scanHighRes = value;
    _db.setMeta('scan_4k', value ? '1' : '0');
    notifyListeners();
  }

  /// Bei Yu-Gi-Oh fragt der Scan nach der Seltenheit, wenn es einen Druck in
  /// mehreren gibt. Sie steht nicht auf der Karte. Aus: Der Scan nimmt die
  /// häufigste, ohne zu fragen. `YgoResolver` liest den Wert direkt.
  bool get ygoAskRarity => _ygoAskRarity;

  set ygoAskRarity(bool value) {
    if (value == _ygoAskRarity) return;
    _ygoAskRarity = value;
    _db.setMeta('ygo_ask_rarity', value ? '1' : '0');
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
