import 'package:flutter/material.dart';

import '../data/app_db.dart';
import '../data/models.dart' as models;
import '../scan/frame_reading.dart';
import 'language.dart';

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
    _ygoAskVersion = _db.meta('ygo_ask_version') == '1';
    _mtgAskFoil = _db.meta(mtgAskFoilKey) == '1';
    _scanAuto = _db.meta('scan_automatik') != '0';
    _scanNoAsk = _db.meta(scanNoAskKey) == '1';
    _multiScan = _db.meta(multiScanKey) == '1';
    // Ohne Wahl bleibt die Vorgabe stehen; die App fragt beim Start.
    _language = AppLanguage.parse(_db.meta('app_language'));
    if (_language case final l?) appLanguage = l;
    // Wer die App schon vor der Frage nach den Spielen benutzt hat (die
    // Sprache steht fest), behält beide und wird nicht gefragt.
    _games = _parseGames(_db.meta('app_games')) ?? (_language != null ? Game.values : null);
    activeGames = _games ?? Game.values;
    _hideOtherGames = _db.meta('hide_other_games') != '0';
    hideOtherGames = _hideOtherGames;
    models.priceBasis = models.PriceBasis.parse(_db.meta(priceBasisKey));
  }

  static List<Game>? _parseGames(String? stored) {
    if (stored == null) return null;
    final names = stored.split(',');
    final games = [
      for (final g in Game.values)
        if (names.contains(g.name)) g,
    ];
    return games.isEmpty ? null : games;
  }

  /// Wonach die Bibliothek sortiert sein kann, mit der Beschriftung.
  static Map<String, String> get librarySorts => {
        'neu': tr('Neueste zuerst', 'Newest first'),
        'name': tr('Nach Name', 'By name'),
        'wert': tr('Wertvollste zuerst', 'Most valuable first'),
      };

  final AppDb _db;
  late ThemeMode _themeMode;
  late bool _album;
  late String _librarySort;
  late bool _dataHintDismissed;
  late bool _scanHighRes;
  late bool _ygoAskVersion;
  late bool _mtgAskFoil;
  late bool _scanAuto;
  late bool _scanNoAsk;
  late bool _multiScan;
  AppLanguage? _language;
  List<Game>? _games;
  late bool _hideOtherGames;

  /// Karten, Decks und Handel eines abgewählten Spiels sind ausgeblendet
  /// (Vorgabe). Aus: Sie bleiben sichtbar. Gelöscht wird in keinem Fall
  /// etwas. Alle Seiten lesen den Wert über [gameShown].
  bool get hidesOtherGames => _hideOtherGames;

  set hidesOtherGames(bool value) {
    if (value == _hideOtherGames) return;
    _hideOtherGames = value;
    hideOtherGames = value;
    _db.setMeta('hide_other_games', value ? '1' : '0');
    notifyListeners();
    rebuildAllWidgets();
  }

  /// Beim ersten Start wählt man nach der Sprache die Spiele.
  bool get gamesChosen => _games != null;

  /// Die Spiele, die man nutzt: Magic, Yu-Gi-Oh oder beide. Alle Seiten
  /// lesen sie über [activeGames]; ein Wechsel baut sie neu auf.
  List<Game> get games => activeGames;

  set games(List<Game> value) {
    final next = [
      for (final g in Game.values)
        if (value.contains(g)) g,
    ];
    if (next.isEmpty) return;
    final changed = _games == null || next.length != activeGames.length || !next.every(activeGames.contains);
    _games = next;
    activeGames = next;
    _db.setMeta('app_games', next.map((g) => g.name).join(','));
    notifyListeners();
    if (changed) rebuildAllWidgets();
  }

  /// Beim ersten Start wählt man die Sprache, bevor die App aufgeht.
  bool get languageChosen => _language != null;

  /// Sprache der Oberfläche. Ein Wechsel baut alle Seiten neu auf.
  AppLanguage get language => appLanguage;

  set language(AppLanguage value) {
    final changed = value != appLanguage;
    _language = value;
    appLanguage = value;
    _db.setMeta('app_language', value.name);
    notifyListeners();
    if (changed) rebuildAllWidgets();
  }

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

  static const String priceBasisKey = 'preisart';

  /// Welcher Preis von Cardmarket als Preis einer Karte gilt (seit 1.34.0,
  /// Vorgabe Trend; Stove am 19.12.2026: „bei settings was man als pres nimmt
  /// niedrigste oder trend“). Ein Wechsel baut alle Seiten neu auf, wie bei
  /// der Sprache: Jeder Preis und jede Summe rechnet danach mit der Wahl.
  /// Wer die Bibliothek hält, liest sie danach neu ein (`ScanSession.reload`),
  /// damit auch Sortierung und Verlauf folgen.
  models.PriceBasis get priceBasis => models.priceBasis;

  set priceBasis(models.PriceBasis value) {
    if (value == models.priceBasis) return;
    models.priceBasis = value;
    _db.setMeta(priceBasisKey, value == models.PriceBasis.trend ? null : value.name);
    notifyListeners();
    rebuildAllWidgets();
  }

  static const String scanSaverKey = 'scan_akku_sparen';

  /// „Akku sparen“ im Scan (seit 1.29.0, Vorgabe aus; Stove am 17.12.2026:
  /// „ein Akku-Sparmodus wäre auch gut“, „die Erkennung zieht massig Akku“):
  /// Der Scan liest seltener, die Kamera liefert halb so viele Bilder und
  /// ruht nach einer Weile ohne Karte (siehe `ScanPace`). Ohne den Schalter
  /// bleibt der Scan, wie er ist.
  bool get scanSaver => _db.meta(scanSaverKey) == '1';

  set scanSaver(bool value) {
    if (value == scanSaver) return;
    _db.setMeta(scanSaverKey, value ? '1' : null);
    notifyListeners();
  }

  /// Yu-Gi-Oh: Führt Cardmarket einen Druck in mehreren Versionen
  /// (Seltenheiten), fragt der Scan, welche es ist. Ohne Wahl (Vorgabe):
  /// Es gilt die günstigste. `YgoResolver` liest den Eintrag direkt.
  bool get ygoAskVersion => _ygoAskVersion;

  set ygoAskVersion(bool value) {
    if (value == _ygoAskVersion) return;
    _ygoAskVersion = value;
    _db.setMeta('ygo_ask_version', value ? '1' : '0');
    notifyListeners();
  }

  /// Magic: Gibt es eine gescannte Karte normal und als Foil, fragt der Scan,
  /// welches von beiden es ist. Ohne Wahl (Vorgabe): Sie gilt als normal.
  /// Karten, die es nur als Foil gibt, sind immer Foil.
  static const mtgAskFoilKey = 'mtg_ask_foil';

  bool get mtgAskFoil => _mtgAskFoil;

  set mtgAskFoil(bool value) {
    if (value == _mtgAskFoil) return;
    _mtgAskFoil = value;
    _db.setMeta(mtgAskFoilKey, value ? '1' : '0');
    notifyListeners();
  }

  /// Automatik im Scan (Vorgabe: an): Sicher erkannte Karten kommen sofort
  /// in die Bibliothek. Aus: Die App fragt bei jeder Karte. Derselbe Schalter
  /// steht im Scan als Doppelhaken; bis 1.13.2 galt er nur bis zum Ende der
  /// App.
  bool get scanAuto => _scanAuto;

  set scanAuto(bool value) {
    if (value == _scanAuto) return;
    _scanAuto = value;
    _db.setMeta('scan_automatik', value ? '1' : '0');
    notifyListeners();
  }

  static const String scanNoAskKey = 'scan_keine_rueckfragen';

  /// „Keine Rückfragen“ (seit 1.22.2, Vorgabe aus; Stove am 11.12.2026:
  /// „keine rückfragen modus beim scan das die wahrscheinlich richtige sofort
  /// genommen wird“): Mit „Sofort übernehmen“ kommt auch eine nicht sicher
  /// erkannte Karte ohne Rückfrage dazu, die wahrscheinlichste Version. Die
  /// anderen bleiben am Eintrag zum Wechseln. Gilt nur mit [scanAuto].
  bool get scanNoAsk => _scanNoAsk;

  set scanNoAsk(bool value) {
    if (value == _scanNoAsk) return;
    _scanNoAsk = value;
    _db.setMeta(scanNoAskKey, value ? '1' : '0');
    notifyListeners();
  }

  static const String scanOnlyKey = 'scan_nur_scannen';

  /// „Nur scannen“ (seit 1.28.0, Vorgabe aus; Stove am 17.12.2026: „deck
  /// einscannen ohne karten hinzuzufügen“ und „generell nen modus der nur
  /// scannt nicht direkt hinzufügt“): Gescannte Karten kommen nicht in die
  /// Bibliothek. Ist ein Deck das Ziel, stehen sie nur dort; sonst zeigt der
  /// Scan Karte und Preis, und „Hinzufügen“ legt sie von Hand ab. Der
  /// Schalter steht im Blatt „Scannen in“, wo man das Ziel wählt (Stove:
  /// „ja das klingt gut und default aus“), und in den Einstellungen.
  /// Gelesen wird immer der gespeicherte Stand: Das Blatt im Scan und die
  /// Seite „Mehrere Karten“ schreiben ihn auch ohne dieses Objekt.
  bool get scanOnly => _db.meta(scanOnlyKey) == '1';

  set scanOnly(bool value) {
    if (value == scanOnly) return;
    _db.setMeta(scanOnlyKey, value ? '1' : null);
    notifyListeners();
  }

  /// „Mehrere Karten“ im Scan (Vorgabe seit 1.21.3: aus). Ein Foto mit
  /// mehreren Karten erkennt öfter falsch als der Einzelscan, der genauso
  /// schnell ist (Stove, 09.12.2026). An: Der Knopf „Mehrere“ steht im
  /// Kamerabild.
  static const multiScanKey = 'multi_scan';

  bool get multiScan => _multiScan;

  set multiScan(bool value) {
    if (value == _multiScan) return;
    _multiScan = value;
    _db.setMeta(multiScanKey, value ? '1' : '0');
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
