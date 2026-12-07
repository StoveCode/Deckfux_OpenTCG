import '../core/language.dart';
import '../core/text_norm.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';

/// Austausch mit anderen Sammlungs-Apps über CSV-Dateien.
///
/// Gelesen wird nach den Namen der Spalten in der Kopfzeile, nicht nach
/// ihrer Reihenfolge: So passt ein Leser auf alle drei Apps und auf Tabellen
/// aus anderer Quelle. Woher die Spaltennamen und Werte belegt sind:
///
/// - ManaBox: Anleitung „Import and export the collection“ auf manabox.app
///   (Spalten beim Einlesen), dazu die Kopfzeile einer echten Exportdatei
///   aus einem Forenbeitrag und der Leser in MTG Desktop Companion
///   (`ManaBoxExport.java`, Werte für Foil und Zustand).
/// - Dragon Shield: die Leser in MTG Desktop Companion
///   (`DragonShieldExport.java`) und in „DragonShield-to-Moxfield“
///   (`convert.py`): erste Zeile nennt das Trennzeichen, am Ende steht eine
///   Zeile ohne Stückzahl.
/// - Delver Lens: Die App lässt beim Export Spalten und Trennzeichen wählen.
///   Die Namen der Spalten stammen aus MTG Desktop Companion
///   (`DelverLensExport.java`).
///
/// Eine eigene Exportdatei aus einer der drei Apps lag beim Bau nicht vor.
enum CsvSource {
  manaBox('ManaBox'),
  dragonShield('Dragon Shield'),
  delverLens('Delver Lens'),
  other(null);

  const CsvSource(this.label);

  /// Name der App; null bei einer Tabelle unbekannter Herkunft.
  final String? label;
}

/// Eine CSV-Datei als Tabelle: Kopfzeile und Zeilen, jede mit der Nummer
/// ihrer Zeile in der Datei.
class CsvTable {
  CsvTable(this.header, this.rows);

  final List<String> header;
  final List<(int, List<String>)> rows;

  static final RegExp _sepLine = RegExp(r'^"?sep=(.)"?$');

  /// Zerlegt [text]. Das Trennzeichen nennt die Datei selbst (`sep=,` in der
  /// ersten Zeile, so bei Dragon Shield), sonst entscheidet die Kopfzeile
  /// zwischen Komma, Semikolon und Tabulator.
  static CsvTable parse(String text) {
    var body = text.startsWith('﻿') ? text.substring(1) : text;
    String? sep;
    var firstLine = 1;
    final end = body.indexOf('\n');
    final first = (end < 0 ? body : body.substring(0, end)).trim();
    final named = _sepLine.firstMatch(first);
    if (named != null) {
      sep = named[1];
      body = end < 0 ? '' : body.substring(end + 1);
      firstLine = 2;
    }
    sep ??= _guessSeparator(body);
    final all = _split(body, sep, firstLine);
    if (all.isEmpty) return CsvTable(const [], const []);
    return CsvTable(all.first.$2, all.sublist(1));
  }

  static String _guessSeparator(String body) {
    final end = body.indexOf('\n');
    final head = end < 0 ? body : body.substring(0, end);
    var best = ',';
    var most = 0;
    for (final s in const [',', ';', '\t']) {
      var n = 0, quoted = false;
      for (var i = 0; i < head.length; i++) {
        if (head[i] == '"') quoted = !quoted;
        if (!quoted && head[i] == s) n++;
      }
      if (n > most) {
        most = n;
        best = s;
      }
    }
    return best;
  }

  /// Felder in Anführungszeichen dürfen Trennzeichen und Zeilenumbrüche
  /// enthalten; ein doppeltes Anführungszeichen steht für eines.
  static List<(int, List<String>)> _split(String body, String sep, int firstLine) {
    final out = <(int, List<String>)>[];
    var row = <String>[];
    final cell = StringBuffer();
    var quoted = false, wasQuoted = false;
    var line = firstLine, rowLine = firstLine;
    void endCell() {
      row.add(wasQuoted ? cell.toString() : cell.toString().trim());
      cell.clear();
      wasQuoted = false;
    }

    void endRow() {
      endCell();
      if (row.any((c) => c.isNotEmpty)) out.add((rowLine, row));
      row = <String>[];
    }

    for (var i = 0; i < body.length; i++) {
      final c = body[i];
      if (quoted) {
        if (c == '"') {
          if (i + 1 < body.length && body[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            quoted = false;
          }
        } else {
          if (c == '\n') line++;
          cell.write(c);
        }
      } else if (c == '"' && cell.toString().trim().isEmpty) {
        cell.clear();
        quoted = true;
        wasQuoted = true;
      } else if (c == sep) {
        endCell();
      } else if (c == '\n') {
        endRow();
        line++;
        rowLine = line;
      } else if (c != '\r') {
        cell.write(c);
      }
    }
    endRow();
    return out;
  }
}

/// Eine Zeile der Datei: eine Kartenversion mit Stückzahl und Angaben zum
/// Exemplar, schon in den Begriffen dieser App.
class CsvCard {
  const CsvCard({
    required this.line,
    required this.name,
    this.setCode,
    this.setName,
    this.number,
    this.quantity = 1,
    this.foil = false,
    this.condition = 'NM',
    this.language = 'EN',
    this.buyPrice,
    this.folder,
    this.scryfallId,
  });

  final int line;
  final String name;
  final String? setCode, setName, number, folder, scryfallId;
  final int quantity;
  final bool foil;
  final String condition, language;

  /// Einkaufspreis pro Stück, nur wenn die Datei ihn in Euro nennt.
  final double? buyPrice;

  /// Dieselbe Zeile mit Namen, Set und Nummer aus den Kartendaten, wenn die
  /// Datei nur die Kennung des Drucks nennt.
  CsvCard withPrint({required String name, String? setCode, String? number}) => CsvCard(
        line: line,
        name: name,
        setCode: setCode ?? this.setCode,
        setName: setName,
        number: number ?? this.number,
        quantity: quantity,
        foil: foil,
        condition: condition,
        language: language,
        buyPrice: buyPrice,
        folder: folder,
        scryfallId: scryfallId,
      );
}

/// Der Inhalt einer CSV-Datei aus einer anderen App.
class CsvFile {
  CsvFile(this.source, this.cards, {this.wishRows = 0});

  final CsvSource source;
  final List<CsvCard> cards;

  /// Zeilen aus Wunschlisten (ManaBox „list“): Karten, die man nicht besitzt.
  final int wishRows;

  int get copies => cards.fold(0, (s, c) => s + c.quantity);

  /// Das Spiel der Datei, soweit es feststeht: ManaBox und Delver Lens
  /// kennen nur Magic. Sonst verrät es ein Druckcode wie „LOB-EN001“.
  Game? get game {
    if (source == CsvSource.manaBox || source == CsvSource.delverLens) return Game.magic;
    if (cards.any((c) => c.scryfallId != null)) return Game.magic;
    final ygo = cards.where((c) => _ygoCode.hasMatch(c.number ?? '') || _ygoCode.hasMatch(c.setCode ?? '')).length;
    return ygo * 2 > cards.length ? Game.yugioh : null;
  }

  static final RegExp _ygoCode = RegExp(r'^[A-Za-z0-9]{2,5}-[A-Za-z]{0,3}\d{2,4}$');

  static String _key(String header) => header.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');

  /// Liest eine CSV-Datei. Wirft eine [FormatException], wenn sich in der
  /// Kopfzeile keine Spalte für die Karte findet.
  static CsvFile read(String text) {
    final table = CsvTable.parse(text);
    final index = <String, int>{};
    for (var i = 0; i < table.header.length; i++) {
      index.putIfAbsent(_key(table.header[i]), () => i);
    }
    int? col(List<String> names) {
      for (final n in names) {
        final i = index[n];
        if (i != null) return i;
      }
      return null;
    }

    final name = col(const ['name', 'cardname', 'card']);
    final setCode = col(const ['setcode', 'editioncode', 'set']);
    final setName = col(const ['setname', 'edition', 'editionname', 'expansion']);
    final number = col(const ['collectornumber', 'collectorsnumber', 'cardnumber', 'number']);
    final quantity = col(const ['quantity', 'qty', 'count', 'amount', 'quantityx']);
    final foil = col(const ['foil', 'printing', 'finish']);
    final condition = col(const ['condition']);
    final language = col(const ['language', 'lang']);
    final price = col(const ['purchaseprice', 'pricebought']);
    final currency = col(const ['purchasepricecurrency', 'purchasecurrency']);
    final folder = col(const ['bindername', 'foldername', 'listname']);
    final binderType = col(const ['bindertype']);
    final scryfall = col(const ['scryfallid']);
    if (name == null && scryfall == null) {
      throw FormatException(tr(
        'In der ersten Zeile fehlt eine Spalte mit dem Kartennamen („Name“ oder „Card Name“).',
        'The first line has no column with the card name (“Name” or “Card Name”).',
      ));
    }
    final source = index.containsKey('manaboxid') || binderType != null || currency != null
        ? CsvSource.manaBox
        : index.containsKey('tradequantity') || (index.containsKey('printing') && index.containsKey('cardnumber'))
            ? CsvSource.dragonShield
            : index.containsKey('editioncode') ||
                    index.containsKey('collectorsnumber') ||
                    index.containsKey('listname') ||
                    index.containsKey('quantityx')
                ? CsvSource.delverLens
                : CsvSource.other;

    final cards = <CsvCard>[];
    var wishRows = 0;
    for (final (line, row) in table.rows) {
      String? at(int? i) {
        if (i == null || i >= row.length) return null;
        final v = row[i].trim();
        return v.isEmpty ? null : v;
      }

      final cardName = at(name);
      final id = at(scryfall)?.toLowerCase();
      // Dragon Shield hängt eine Zeile ohne Karte an.
      if (cardName == null && id == null) continue;
      final count = quantity == null ? 1 : int.tryParse(RegExp(r'\d+').firstMatch(at(quantity) ?? '')?[0] ?? '');
      if (count == null || count <= 0) continue;
      if (at(binderType)?.toLowerCase() == 'list') {
        wishRows++;
        continue;
      }
      // Eine Spalte „Set“ kann das Kürzel oder den Namen tragen.
      var code = at(setCode);
      var setLabel = at(setName);
      if (code != null && (code.length > 8 || code.contains(' ')) && !_ygoCode.hasMatch(code)) {
        setLabel ??= code;
        code = null;
      }
      final money = currency == null || at(currency)?.toUpperCase() != 'EUR' ? null : _number(at(price));
      cards.add(CsvCard(
        line: line,
        name: cardName ?? '',
        setCode: code?.toUpperCase(),
        setName: setLabel,
        number: at(number),
        quantity: count.clamp(1, 9999),
        foil: _isFoil(at(foil)),
        condition: _condition(at(condition)),
        language: _language(at(language)),
        buyPrice: money != null && money > 0 ? money : null,
        folder: at(folder),
        scryfallId: id,
      ));
    }
    return CsvFile(source, cards, wishRows: wishRows);
  }

  static double? _number(String? raw) {
    if (raw == null) return null;
    final m = RegExp(r'\d+(?:[.,]\d+)?').firstMatch(raw);
    return m == null ? null : double.tryParse(m[0]!.replaceAll(',', '.'));
  }

  static bool _isFoil(String? raw) {
    final v = (raw ?? '').toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    if (v.isEmpty || v.startsWith('non') || v == 'normal' || v == 'false' || v == '0' || v == 'no') return false;
    return v.contains('foil') || v == 'etched' || v == 'true' || v == '1' || v == 'yes';
  }

  /// Zustand in der Stufung von Cardmarket. ManaBox und Dragon Shield nutzen
  /// dieselben sieben Stufen; die vier Stufen von Delver Lens (und
  /// TCGplayer) liegen dazwischen.
  static String _condition(String? raw) {
    final v = (raw ?? '').toLowerCase().replaceAll(RegExp('[^a-z]'), '');
    return const {
          'mint': 'MT', 'm': 'MT', 'mt': 'MT',
          'nearmint': 'NM', 'nm': 'NM',
          'excellent': 'EX', 'ex': 'EX',
          'good': 'GD', 'gd': 'GD',
          'lightplayed': 'LP', 'lp': 'LP',
          'played': 'PL', 'pl': 'PL',
          'poor': 'PO', 'po': 'PO',
          'slightlyplayed': 'EX', 'lightlyplayed': 'EX', 'sp': 'EX',
          'moderatelyplayed': 'GD', 'moderatlyplayed': 'GD', 'mp': 'GD',
          'heavilyplayed': 'PL', 'hp': 'PL',
          'damaged': 'PO', 'dmg': 'PO',
        }[v] ??
        'NM';
  }

  static const Map<String, String> _languages = {
    'en': 'EN', 'english': 'EN',
    'de': 'DE', 'german': 'DE', 'deutsch': 'DE',
    'fr': 'FR', 'french': 'FR',
    'it': 'IT', 'italian': 'IT',
    'es': 'ES', 'sp': 'ES', 'spanish': 'ES', // l10n-ok
    'pt': 'PT', 'portuguese': 'PT',
    'ja': 'JP', 'jp': 'JP', 'japanese': 'JP',
    'ko': 'KR', 'kr': 'KR', 'korean': 'KR',
  };

  /// Sprache des Exemplars; was die App nicht führt, gilt als englisch.
  static String _language(String? raw) => _languages[(raw ?? '').toLowerCase().trim()] ?? 'EN';
}

/// Die Version, die zu einer Zeile der Datei gehört.
class CsvMatch {
  const CsvMatch(this.row, this.card, {this.alternatives = const [], this.versionOpen = false});

  final CsvCard row;
  final CardCandidate card;

  /// Weitere Versionen, wenn die Datei den Druck nicht festlegt.
  final List<CardCandidate> alternatives;

  /// Die App hat die Version vorbelegt; in der Bibliothek trägt der Eintrag
  /// dann den Hinweis „Version offen“.
  final bool versionOpen;
}

String _numberKey(String raw) {
  final v = raw.split('/').first.trim().toLowerCase().replaceFirst(RegExp('^0+(?=.)'), '');
  return v;
}

/// Druckcode ohne Sprachkürzel: „LOB-EN001“, „LOB-DE001“ und „LOB-001“
/// meinen dieselbe Karte im selben Set.
String _ygoKey(String code) {
  final m = RegExp(r'^([A-Za-z0-9]+)-[A-Za-z]*(\d+)$').firstMatch(code.trim());
  return m == null ? code.trim().toUpperCase() : '${m[1]!.toUpperCase()}-${m[2]}';
}

/// Sucht unter den Versionen einer Karte ([result], Suche über den Namen)
/// die aus der Zeile [row]: erst über Set-Kürzel und Nummer, dann über das
/// Kürzel, dann über den Namen des Sets. Nennt die Datei kein Set, gilt
/// [fallback] (die Wahl wie bei einer Textliste), und die Version bleibt
/// offen. Null heißt: nicht gefunden.
CsvMatch? matchCsvCard(CsvCard row, ScanResult result, CardCandidate? Function() fallback) {
  final all = result.candidates;
  if (all.isEmpty || result.confidence == Confidence.nichtGefunden) return null;
  CsvMatch among(List<CardCandidate> hits) => CsvMatch(
        row,
        hits.first,
        alternatives: hits.length > 1 ? hits : const [],
        versionOpen: hits.length > 1,
      );
  if (result.game == Game.yugioh) {
    final printed = [row.number, row.setCode].whereType<String>().where((c) => c.contains('-')).firstOrNull;
    if (printed != null) {
      final hits = all.where((c) => c.setCode != null && _ygoKey(c.setCode!) == _ygoKey(printed)).toList();
      if (hits.isNotEmpty) return among(hits);
    }
    final prefix = row.setCode?.split('-').first.toUpperCase();
    if (prefix != null) {
      final hits = all.where((c) => c.setCode?.split('-').first.toUpperCase() == prefix).toList();
      if (hits.isNotEmpty) return among(hits);
    }
  } else if (row.setCode != null) {
    final inSet = all.where((c) => c.setCode?.toUpperCase() == row.setCode).toList();
    if (row.number != null) {
      final exact = inSet.where((c) => c.collectorNumber != null && _numberKey(c.collectorNumber!) == _numberKey(row.number!));
      if (exact.isNotEmpty) return among(exact.toList());
    }
    if (inSet.isNotEmpty) return among(inSet);
  }
  if (row.setName != null) {
    final wanted = normName(row.setName!);
    final hits = all.where((c) => normName(c.setName) == wanted).toList();
    if (hits.isNotEmpty) return among(hits);
  }
  final picked = fallback();
  if (picked == null) return null;
  return CsvMatch(row, picked, alternatives: all.length > 1 ? all : const [], versionOpen: all.length > 1);
}

/// Schreibt die Bibliothek als CSV-Datei für eine andere App.
class CsvExport {
  static String _cell(Object? value) {
    final s = value?.toString() ?? '';
    return s.contains(RegExp('[",\n\r]')) ? '"${s.replaceAll('"', '""')}"' : s;
  }

  static String _rows(Iterable<List<Object?>> rows) => rows.map((r) => r.map(_cell).join(',')).join('\r\n');

  static String _money(double? v) => v == null ? '' : v.toStringAsFixed(2);

  /// Die Spalten, die ManaBox laut eigener Anleitung einliest. ManaBox führt
  /// nur Magic: Karten anderer Spiele bleiben draußen. [scryfallId] liefert
  /// die Kennung des Drucks, wenn die Kartendaten auf dem Gerät liegen;
  /// mit ihr findet ManaBox die Version sicher.
  static String manaBox(Iterable<SessionEntry> entries, {String? Function(CardCandidate card)? scryfallId}) {
    const conditions = {
      'MT': 'mint', 'NM': 'near_mint', 'EX': 'excellent', 'GD': 'good', 'LP': 'light_played', 'PL': 'played', 'PO': 'poor',
    };
    // Kürzel, wie ManaBox sie schreibt.
    const languages = {'EN': 'en', 'DE': 'de', 'FR': 'fr', 'IT': 'it', 'ES': 'es', 'PT': 'pt', 'JP': 'ja', 'KR': 'ko'}; // l10n-ok
    return _rows([
      const [
        'Name', 'Set code', 'Set name', 'Collector number', 'Foil', 'Quantity', 'Scryfall ID', 'Purchase price', // l10n-ok
        'Condition', 'Language', 'Purchase price currency',
      ],
      for (final e in entries)
        if (e.card.game == Game.magic)
          [
            e.card.name,
            e.card.setCode ?? '',
            e.card.setName,
            e.card.collectorNumber ?? '',
            e.isFoil ? 'foil' : 'normal',
            e.quantity,
            scryfallId?.call(e.card) ?? '',
            _money(e.buyPrice),
            conditions[e.condition] ?? 'near_mint',
            languages[e.language] ?? 'en',
            e.buyPrice == null ? '' : 'EUR',
          ],
    ]);
  }

  /// Der Aufbau einer Exportdatei von Dragon Shield: erste Zeile mit dem
  /// Trennzeichen, dann die Spalten der Sammlung. [folderName] nennt den
  /// Ordner eines Eintrags; ohne Ordner steht „Deckfux“.
  static String dragonShield(Iterable<SessionEntry> entries, {String? Function(SessionEntry entry)? folderName}) {
    const conditions = {
      'MT': 'Mint', 'NM': 'NearMint', 'EX': 'Excellent', 'GD': 'Good', 'LP': 'LightPlayed', 'PL': 'Played', 'PO': 'Poor',
    };
    const languages = {
      'EN': 'English', 'DE': 'German', 'FR': 'French', 'IT': 'Italian', 'ES': 'Spanish', 'PT': 'Portuguese',
      'JP': 'Japanese', 'KR': 'Korean',
    };
    String two(int n) => n.toString().padLeft(2, '0');
    final body = _rows([
      const [
        'Folder Name', 'Quantity', 'Trade Quantity', 'Card Name', 'Set Code', 'Set Name', 'Card Number', // l10n-ok
        'Condition', 'Printing', 'Language', 'Price Bought', 'Date Bought',
      ],
      for (final e in entries)
        [
          folderName?.call(e) ?? 'Deckfux',
          e.quantity,
          0,
          e.card.name,
          // Bei Yu-Gi-Oh ist der Druckcode die Nummer, sein Anfang das Set.
          e.card.game == Game.yugioh ? (e.card.setCode?.split('-').first ?? '') : (e.card.setCode ?? ''),
          e.card.setName,
          e.card.game == Game.yugioh ? (e.card.setCode ?? '') : (e.card.collectorNumber ?? ''),
          conditions[e.condition] ?? 'NearMint',
          e.isFoil ? 'Foil' : 'Normal',
          languages[e.language] ?? 'English',
          e.buyPrice == null ? '0.00' : _money(e.buyPrice),
          '${two(e.addedAt.month)}/${two(e.addedAt.day)}/${e.addedAt.year}',
        ],
    ]);
    return '"sep=,"\r\n$body';
  }

  /// Dateiname mit App und Tag: „Deckfux-ManaBox-2026-12-07.csv“.
  static String fileName(CsvSource target, [DateTime? now]) {
    final d = now ?? DateTime.now();
    final day = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    return 'Deckfux-${(target.label ?? 'CSV').replaceAll(' ', '')}-$day.csv';
  }
}
