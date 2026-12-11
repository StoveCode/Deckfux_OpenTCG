import 'dart:math' as math;

import 'frame_reading.dart';

/// Liest aus den Textzeilen eines Bildes die Merkmale, über die eine Karte
/// gefunden wird: Titel, Sammlernummer und Jahr (Magic), Druckcode und
/// achtstelliger Kartencode (Yu-Gi-Oh).
///
/// Die Zeilen müssen bereits auf den Kartenrahmen bezogen sein, siehe
/// [OcrLine]. Text außerhalb des Rahmens gehört nicht in die Liste.
class SignalParser {
  const SignalParser._();

  // --- Yu-Gi-Oh -----------------------------------------------------------

  static const _ygoLangs = 'EN|DE|FR|IT|SP|PT|JP|JA|KR|AE|E|G|F|I|S|P';

  /// Druckcode wie MAMS-DE028, LOB-G001, SDK-001 oder BOSH-ENSE1.
  static final RegExp _linkRating = RegExp(r'^L[I1L]NK$'); // l10n-ok

  /// Druckcode ohne Strich, allein in der Zeile: RA05DE054.
  static final RegExp _ygoSetGlued = RegExp(r'^([A-Z0-9]{3,4})(EN|DE|FR|IT|SP|PT)([0-9OILSBZT]{3})$');

  static final RegExp _ygoSet = RegExp(
    '(?<![A-Z0-9])([A-Z0-9]{2,5}) ?[-‐-―_] ?($_ygoLangs)? ?([A-Z]{0,2}[0-9OILSBZT]{2,3}|$_ygoSpecial[0-9I])(?![A-Z0-9])',
  );

  /// Nummernteil von Sondereditionen: zwei Buchstaben und eine Ziffer, etwa
  /// SE1 in BOSH-ENSE1 oder SP1 in BLVO-DESP1. Die Liste stammt aus den
  /// Druckcodes von YGOPRODeck und yaml-yugi (552 von 73.625 Codes).
  static const _ygoSpecial = '(?:SE|SP|DE|AS|BS|SV|PP|CS|AE|GV|PL|SS)';

  static final RegExp _passcode = RegExp(r'(?<![0-9A-Za-z])([0-9OoIlSBZ]{8})(?![0-9A-Za-z])');

  /// Kurze Zeile, die mit einem Set-Kürzel beginnen könnte: "MAMS O6".
  static final RegExp _ygoCodeLine = RegExp(r'^[A-Z0-9]{3,5}[^A-Z0-9]{0,3}[A-Z0-9 ]{0,8}$');
  static final RegExp _notAlnumEdge = RegExp(r'^[^A-Z0-9]+|[^A-Z0-9]+$');
  /// ATK/DEF/LINK-Zeile. DEF zählt nur am Anfang oder vor dem Schrägstrich:
  /// Deutsche Speed-Duel-Codes tragen es im Sprachteil (SBC1-DEF10, ohne
  /// Strich gelesen „SBC1DEF10“).
  static final RegExp _notCodeWord = RegExp(r'ATK|^DEF|DEF ?/|L[I1]NK'); // l10n-ok

  /// Ein Wort aus sieben Buchstaben. Mit höchstens einer Ziffer daneben ist
  /// das Kartentext („BESCHWORE 1“); ein Druckcode trägt seine Nummer, auch
  /// wenn auf Folie Ziffern und Strich als Buchstaben ankommen
  /// („BAUSPDE120“ für RA05-DE120, „BOSHEDED85“ für BOSH-DE085).
  static final RegExp _textWord = RegExp('[A-Z]{7}');
  static final RegExp _digit = RegExp('[0-9]');

  /// Merkmale im Kartentext von Yu-Gi-Oh: die Typzeile in eckigen Klammern
  /// („[HEXER/EFFEKT]“, „[SPELLCASTER/TUNER/EFFECT]“, auch nur halb
  /// gelesen), Monster, Beschwörung, Extra Deck. Magic kennt diese Wörter im
  /// Regeltext nicht.
  static final List<RegExp> _ygoCues = [
    RegExp(r'\[[A-ZÄÖÜ]{3,} ?/|[A-ZÄÖÜ]{3,} ?/ ?[A-ZÄÖÜ]{3,} ?\]'), // l10n-ok
    RegExp('MONSTER'), // l10n-ok
    RegExp('BESCHW[OÖ0]R|SUMMON'), // l10n-ok
    RegExp('EXTRA ?DECK'), // l10n-ok
  ];

  /// Merkmale im Kartentext von Magic: Kreatur, Bibliothek, Schlachtfeld,
  /// Mana, tappen. Yu-Gi-Oh kennt diese Wörter im Kartentext nicht.
  static final List<RegExp> _mtgCues = [
    RegExp('KREATUR|CREATURE'), // l10n-ok
    RegExp('BIBLIOTHEK|LIBRARY'), // l10n-ok
    RegExp('SCHLACHTFELD|BATTLEFIELD'), // l10n-ok
    RegExp(r'(?<![A-Z])MANA(?![A-Z])'), // l10n-ok
    RegExp('ENTTAPP|UNTAP|(?<![A-Z])TAPPE'), // l10n-ok
  ];

  /// Wie viele der Merkmale [cues] im Text stehen, höchstens zwei: So viel
  /// wiegt auch eine Kennung. Gegen Nummer, Druckcode oder Copyright des
  /// anderen Spiels allein reicht das nicht.
  static int _cues(String text, List<RegExp> cues) => math.min(2, cues.where((c) => c.hasMatch(text)).length);

  /// Häufige Wörter deutscher und englischer Kartentexte.
  static final RegExp _germanWords = RegExp(
    r'\b(du|kannst|und|oder|der|die|das|eine[nrms]?|diese[rsmn]?|karte|spielzug|gegner|friedhof|wähle|' // l10n-ok
    r'während|wenn|nicht|von|auf|dein(e[nrms]?)?|wird|einmal|pro|beschwören|beschworen|spezialbeschwörung|' // l10n-ok
    r'kontrolliert|zerstöre|zerstört|ziehe)\b', // l10n-ok
    caseSensitive: false,
  );
  static final RegExp _englishWords = RegExp(
    r'\b(you|can|and|or|the|this|card|turn|opponent|graveyard|target|during|if|not|from|your|once|per|'
    r'when|while|that|its|summon|summoned|controls?|destroy|destroyed|draw|cannot)\b',
    caseSensitive: false,
  );

  // --- Magic --------------------------------------------------------------

  static final RegExp _pair = RegExp(r'(?<![0-9])([0-9]{1,4}) ?/ ?([0-9]{1,4})(?![0-9])');
  static final RegExp _yearRange =
      RegExp('(?<![0-9])(?:19|20)[0-9]{2} ?[-‐-―~_.]? ?((?:19|20)[0-9]{2})(?![0-9])');
  static final RegExp _yearSingle = RegExp('(?:©|\\(c\\)|&) ?((?:19|20)[0-9]{2})(?![0-9])');

  /// Die Copyright-Zeile älterer Karten verlesen (seit 1.22.2): „CI993-2010“,
  /// „1993-201O“, „993-2009“. Der Anfang ist immer 1993, das Ende das Jahr
  /// des Drucks; O und I/l stehen dort für 0 und 1.
  static final RegExp _yearRangeLoose =
      RegExp('(?<![0-9])[1Il|]?9[9O0]3 ?[-‐-―~_.] ?(2[0O][0-9OIl][0-9OIl])(?![0-9A-Za-z])');
  static const _mtgLangs = 'EN|DE|FR|IT|ES|SP|PT|JA|JP|KO|KR|RU|ZHS|ZHT|CS|CT|PH';

  /// Set-Kürzel mit Sprache auf neuen Karten, zum Beispiel "DOM • DE".
  static final RegExp _setLang = RegExp(
    '(?<![A-Z0-9])([A-Z0-9]{3,5}) ?[•·∙*.\\-‐-―] ?($_mtgLangs)(?![A-Z])',
  );

  /// Die Set-Zeile, wie die Texterkennung sie auch liefert (seit 1.23.1,
  /// Stoves „Dämmerung der Weißen Sonne“ vom 11.12.2026: FRC und ONE tragen
  /// beide die Nummer 38): Der kleine Punkt fehlt („FRC DE“), wird zu einem
  /// Buchstaben („FRC e DE“) oder einem anderen Zeichen („FRC + DE“), oder
  /// der Zeichnername hängt ohne Pinselzeichen am Sprachkürzel („FRC •
  /// DEJULIAN“). Nur am Anfang der Zeile und nur in Großbuchstaben wie
  /// gedruckt: Kartentext in gemischter Schreibung („und es“) zählt nicht.
  ///
  /// Ohne Trennzeichen muss das Sprachkürzel für sich stehen: „RON SPENCER“
  /// ist ein Zeichner, kein Set RON auf Spanisch.
  static final RegExp _setLangLoose = RegExp(
    '^[^A-Za-z0-9]*([A-Z0-9]{3,5})'
    '(?: ?[^A-Za-z0-9 ] ?($_mtgLangs)(?![a-z0-9])|(?: [oec] | )($_mtgLangs)(?![A-Za-z0-9]))',
  );

  /// Seltenheit mit Nummer ohne Gesamtzahl auf Karten ab 2023, zum Beispiel "U 0123".
  static final RegExp _rarityNumber = RegExp(r'^[^A-Za-z0-9]*([CURMLTSP]) ([0-9]{3,4})(?![0-9/‐-―-])');
  static final RegExp _context = RegExp(r'wizards|coast|llc|©|\(c\)', caseSensitive: false);
  static final RegExp _wizards = RegExp(r'wizards|coast|\bllc\b', caseSensitive: false);

  /// Copyright-Zeile mit einem einzelnen Jahr, an deren Ende die Nummer ohne
  /// Gesamtzahl steht: "™ & © 2021 Wizards of the Coast 465". So drucken
  /// neue Karten im alten Rahmen (Retro-Rahmen). Vor der Nummer steht ein
  /// Wort, keine zweite Zahl.
  static final RegExp _copyrightNumber =
      RegExp(r'(?<![0-9])(20[0-9]{2})(?![0-9]).*[A-Za-z.,]\s*([0-9]{1,4})[^A-Za-z0-9]*$');

  /// Nur eine Nummer, ein bis drei Stellen: "290", "008".
  static final RegExp _bareNumber = RegExp(r'^[^A-Za-z0-9]*([0-9OoQ]{1,3})[^A-Za-z0-9]*$');

  /// Vierstellige Nummer mit führender Null, mit oder ohne Buchstaben davor.
  static final RegExp _paddedNumber = RegExp(r'^[^A-Za-z0-9]*(?:([A-Z]) ?)?([0OoQ][0-9OoQ]{3})(?![0-9/A-Za-z])');

  /// Nummer, dann Seltenheit, nichts weiter: "210 M".
  static final RegExp _numberRarity = RegExp(r'^[^A-Za-z0-9]*([0-9]{1,3}) ?([CURMLTSP])[^A-Za-z0-9]*$');

  static final RegExp _typeLine = RegExp(
    r'^\W*(Kreatur|Creature|Standardland|Basic Land|Land|Hexerei|Sorcery|Spontanzauber|Instant|' // l10n-ok
    r'Verzauberung|Enchantment|Artefakt|Artifact|Planeswalker|Legend\w+ (Kreatur|Creature))\b', // l10n-ok
  );
  static final RegExp _word = RegExp('[A-Za-zÀ-ɏ]{2,}');
  static final RegExp _letter = RegExp('[A-Za-zÀ-ɏ]');

  /// Letztes Wort eines Namens aus Buchstaben und Ziffern, das mit einem
  /// Buchstaben beginnt („B2B“ in Kewl-Empfang B2B, „e4“ in Angelechy
  /// Opening to e4, Stoves Binderseiten vom 08.12.2026). Manakosten
  /// beginnen mit der Zahl („2B“), die fallen weiter weg.
  static final RegExp _nameTail = RegExp(r'^[A-Za-zÀ-ɏ][A-Za-zÀ-ɏ0-9]*[0-9][A-Za-zÀ-ɏ0-9]*$');
  static final RegExp _edge = RegExp('^[^A-Za-z0-9À-ɏ]+|[^A-Za-z0-9À-ɏ!?]+\$');

  /// Wertet die Zeilen eines Bildes aus. Mit [forced] ist das Spiel fest
  /// vorgegeben, sonst wird es an den Merkmalen erkannt.
  ///
  /// [hint] ist das Spiel, das die Bilder davor ergaben (Modus „Auto“).
  /// Verrät dieses Bild allein das Spiel nicht, liefert es trotzdem, was zu
  /// ihm gehört: bei Yu-Gi-Oh Bruchstücke des Druckcodes und die Sprache
  /// des Kartentexts. Das Spiel des Bildes bleibt dabei offen, es stimmt
  /// nicht mit ab. Seit 1.20.1; vorher las „Auto“ aus solchen Bildern nur
  /// den Titel und blieb hinter dem festen Modus zurück.
  static FrameReading parse(List<OcrLine> lines, {Game? forced, Game? hint}) {
    if (lines.isEmpty) return const FrameReading();

    final passcode = forced == Game.magic ? null : _findPasscode(lines);
    final ygoSet = forced == Game.magic ? null : _findYgoSet(lines);
    final bottom = lines.where((l) => l.cy > 0.80).toList()..sort((a, b) => a.cy.compareTo(b.cy));
    final collector = forced == Game.yugioh ? null : _findCollector(bottom);
    final setLang = forced == Game.yugioh ? null : _findSetLang(bottom);
    final year = forced == Game.yugioh ? null : _findYear(bottom);

    final all = lines.map((l) => l.text).join('\n');
    final upper = all.toUpperCase();
    var ygoScore = (passcode != null ? 2 : 0) + (ygoSet != null ? 2 : 0);
    if (upper.contains('KONAMI')) ygoScore += 2;
    if (upper.contains('ATK/') || upper.contains('DEF/')) ygoScore += 1;
    var mtgScore = (collector != null ? 2 : 0) + (setLang != null ? 2 : 0);
    if (upper.contains('WIZARDS')) mtgScore += 2;
    // Die Typzeile in der Kartenmitte verrät Magic auch dann, wenn die kleine
    // Copyright-Zeile nicht lesbar war.
    if (lines.any((l) => l.cy > 0.45 && l.cy < 0.70 && _typeLine.hasMatch(l.text))) mtgScore += 1;
    // Wörter des Kartentexts, die es nur in einem der beiden Spiele gibt
    // (seit 1.20.1). Auf Binderkarten sind Druckcode und Nummer oft nicht
    // lesbar; das Spiel blieb in „Auto“ dann offen, und der Scan las und
    // suchte schlechter als im festen Modus (Stove am 09.12.2026: „auto soll
    // automatisch erkennen ob es yugi oder magic ist“). Der Titel zählt nicht
    // mit: Namen nehmen solche Wörter auch im anderen Spiel auf.
    final text = lines.where((l) => l.cy > 0.2).map((l) => l.text).join('\n').toUpperCase();
    ygoScore += _cues(text, _ygoCues);
    mtgScore += _cues(text, _mtgCues);

    Game? game = forced;
    if (game == null) {
      if (ygoScore > mtgScore) {
        game = Game.yugioh;
      } else if (mtgScore > ygoScore) {
        game = Game.magic;
      }
    }

    final name = _findTitle(lines);
    final kind = game ?? hint;

    if (kind == Game.yugioh) {
      return FrameReading(
        game: game,
        name: name,
        passcode: passcode,
        ygoSetCode: ygoSet,
        ygoCodeLines: ygoSet != null && !ygoSet.glued ? const [] : _findYgoCodeLines(lines),
        textLang: _textLang(lines),
      );
    }
    if (kind == Game.magic) {
      return FrameReading(
        game: game,
        name: name,
        collector: collector,
        copyrightYear: year,
        setCode: setLang?.$1,
        langCode: setLang?.$2,
      );
    }
    // Spiel noch offen: Der Titel zählt trotzdem schon mit, dazu Bruchstücke
    // dort, wo bei Yu-Gi-Oh der Druckcode steht (rechts unter dem Bild).
    // Dann wartet „Auto“ auf den Druckcode so lange wie der feste Modus,
    // statt nach 2,5 s nur mit dem Titel zu suchen (seit 1.20.1). Zeilen des
    // Kartentexts beginnen links und zählen nicht.
    return FrameReading(
      name: name,
      ygoCodeLines: _findYgoCodeLines([
        for (final l in lines)
          if (l.cy > 0.66 && l.cy < 0.79 && l.left > 0.45) l,
      ]),
    );
  }

  // --- Titel --------------------------------------------------------------

  static String? _findTitle(List<OcrLine> lines) {
    // Die Titelzeile ist der oberste Text der Karte. Rechts oben stehen
    // Manakosten (Magic) oder das Attribut (Yu-Gi-Oh), die gehören nicht dazu.
    final top = lines
        .where((l) => l.cy < 0.16 && l.left < 0.78 && _word.hasMatch(l.text) && !_isYgoTypeLine(l))
        .toList()
      ..sort((a, b) => a.top.compareTo(b.top));
    if (top.isEmpty) return null;
    final first = top.first;
    final row = top.where((l) => (l.cy - first.cy).abs() < 0.025).toList()
      ..sort((a, b) => a.left.compareTo(b.left));
    return cleanName(row.map((l) => l.text).join(' '));
  }

  /// Die Typzeile einer Yu-Gi-Oh-Zauber- oder Fallenkarte („[ZAUBERKARTE]“,
  /// „[SPELL CARD]“), rechts unter dem Titel. Ist der Titel selbst unlesbar
  /// (Gold- oder Silberfolie), wäre sie sonst die oberste Zeile und würde
  /// als Titel genommen („ISPL CARD“, Stoves Binderseite vom 08.12.2026).
  /// Ein Titel beginnt links; die Typzeile steht in der rechten Hälfte.
  static bool _isYgoTypeLine(OcrLine l) =>
      l.left > 0.3 && l.text.length <= 24 && _ygoTypeWord.hasMatch(l.text.toUpperCase());

  static final RegExp _ygoTypeWord = RegExp(r'(CARD|KARTE)'); // l10n-ok

  /// Entfernt Reste von Manasymbolen und Rahmenkanten am Anfang und Ende.
  static String? cleanName(String raw) {
    final tokens = raw.trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    while (tokens.isNotEmpty && !_word.hasMatch(tokens.last) && !_nameTail.hasMatch(tokens.last)) {
      tokens.removeLast();
    }
    while (tokens.isNotEmpty && !_letter.hasMatch(tokens.first)) {
      tokens.removeAt(0);
    }
    if (tokens.isEmpty) return null;
    final name = tokens.join(' ').replaceAll(_edge, '').trim();
    return name.length < 3 ? null : name;
  }

  // --- Yu-Gi-Oh -----------------------------------------------------------

  /// Unten links steht eine Ziffernfolge, aber kein lesbarer Kartencode
  /// („3068112Hbdition“ für 13068112, eine Ziffer verloren und an „1st
  /// Edition“ geklebt). Dann lohnt es, die Stelle noch einmal anders
  /// aufbereitet zu lesen (seit 1.20.1).
  static bool passcodeBroken(List<OcrLine> lines) =>
      _findPasscode(lines) == null &&
      lines.any((l) => l.cy > 0.86 && l.left < 0.45 && _digitRun.hasMatch(l.text));
  static final RegExp _digitRun = RegExp('[0-9]{5,}');

  static String? _findPasscode(List<OcrLine> lines) {
    // Der Kartencode steht unten links.
    final cands = lines.where((l) => l.cy > 0.86 && l.left < 0.45).toList()
      ..sort((a, b) => a.left.compareTo(b.left));
    for (final l in cands) {
      // Die Copyright-Zeile einer Magic-Karte, zusammengezogen gelesen
      // ("19932009 Wizards of the Coast"), ist kein Kartencode.
      if (_wizards.hasMatch(l.text)) continue;
      for (final m in _passcode.allMatches(l.text)) {
        final raw = m.group(1)!;
        final digits = RegExp('[0-9]').allMatches(raw).length;
        if (digits < 6) continue;
        return _toDigits(raw);
      }
    }
    return null;
  }

  static YgoSetCode? _findYgoSet(List<OcrLine> lines) {
    for (final l in lines) {
      final text = l.text.toUpperCase().trim();
      for (final m in _ygoSet.allMatches(text)) {
        final prefix = m.group(1)!;
        final lang = m.group(2) ?? '';
        var tail = m.group(3)!;
        // Der Druckcode steht allein in seiner Zeile. In Fließtext zählt ein
        // Treffer nur mit zweistelligem Sprachteil.
        if (text.length > 16 && lang.length < 2) continue;
        if (!RegExp('[A-Z]').hasMatch(prefix)) continue;
        // Set-Kürzel haben drei oder vier Zeichen; zwei nur mit Sprachteil
        // (DB-EN53), fünf nur, wenn ein Zeichen davor mitgelesen wurde, und
        // dann auch mit Sprachteil. Sonst ist es ein Name mit Bindestrich,
        // etwa der Zeichner auf einer Magic-Karte („GRANT-WE57“ aus Lars
        // Grant-West): Im Modus „Auto“ hielt der Scan die Karte dafür für
        // Yu-Gi-Oh (seit 1.20.1 nicht mehr).
        if ((prefix.length == 2 || prefix.length == 5) && lang.length < 2) continue;
        // Die Link-Zahl der Link-Monster („LINK-2“), mit einem Zeichen
        // daneben gelesen („LINK-23“), ist kein Druckcode. Kein Set heißt so
        // (Stoves Binderseite vom 08.12.2026, Platinfarbener Apparat).
        if (_linkRating.hasMatch(prefix)) continue;
        if (RegExp('^$_ygoSpecial[0-9I]\$').hasMatch(tail)) {
          // Sonderedition: Die Buchstaben gehören zur Nummer.
          tail = tail.substring(0, 2) + _toDigits(tail.substring(2));
        } else if (RegExp(r'^[0-9O][0-9OILSBZT]{2}$').hasMatch(tail)) {
          // Die Folienschrift lässt eine 7 wie ein T aussehen (MAMS-DEOTT).
          tail = _toDigits(tail.replaceAll('T', '7'));
        } else if (RegExp(r'^[A-Z][0-9]{2}$').hasMatch(tail)) {
          // Speed-Duel-Codes wie SGX1-ENB01: Der Buchstabe gehört zur Nummer.
        } else {
          final head = tail.replaceAll(RegExp(r'[0-9OILSBZT]+$'), '');
          tail = head + _toDigits(tail.substring(head.length).replaceAll('T', '7'));
        }
        if (!RegExp('[0-9]').hasMatch(tail)) continue;
        // Die Nummer im Druckcode hat höchstens drei Stellen. Vier Ziffern
        // heißen: Ein Zeichen daneben wurde mitgelesen.
        if (RegExp(r'^[0-9]{4,}$').hasMatch(tail)) continue;
        return YgoSetCode(prefix, lang, tail);
      }
      // Der Strich zwischen Set-Kürzel und Sprache ist dünn und fehlt im
      // Gelesenen oft, auf glitzerndem Grund fast immer („RA05DEOS4“, Stoves
      // Binderseite vom 08.12.2026). Steht nur so ein Wort in der Zeile, zählt
      // es: mit zweistelliger Sprache und mindestens einer Ziffer in der
      // Nummer. Das Nachschlagen nimmt ihn nur, wenn es den Code kennt
      // (Kewl Tune B2B: „WA95DE042“ statt BLZD-DE042), sonst zählt die Zeile
      // wie bisher als Bruchstück.
      final glued = _ygoSetGlued.firstMatch(text.replaceAll(' ', ''));
      if (glued != null) {
        final prefix = glued.group(1)!, tail = glued.group(3)!;
        if (RegExp('[A-Z]').hasMatch(prefix) && !_linkRating.hasMatch(prefix) && RegExp('[0-9]').hasMatch(tail)) {
          return YgoSetCode(prefix, glued.group(2)!, _toDigits(tail.replaceAll('T', '7')), glued: true);
        }
      }
    }
    return null;
  }

  /// Zeilen unter dem Bild, die mit einem Set-Kürzel beginnen könnten und
  /// eine Ziffer tragen. Höchstens vier je Bild.
  static List<String> _findYgoCodeLines(List<OcrLine> lines) {
    final out = <String>[];
    for (final l in lines) {
      if (l.cy < 0.55) continue;
      final text = l.text.toUpperCase().replaceAll(_notAlnumEdge, '');
      if (text.length < 5 || text.length > 14 || !_ygoCodeLine.hasMatch(text)) continue;
      if (!RegExp('[A-Z]').hasMatch(text) || !RegExp('[0-9]').hasMatch(text)) continue;
      // Kein Druckcode (seit 1.20.1): ATK/DEF/LINK-Zeile, der Kartencode
      // mit „1. Auflage“ daneben („4021008 UIGE“, das Set-Kürzel trägt in den
      // ersten vier Zeichen immer einen Buchstaben) und Wörter des
      // Kartentexts („BESCHWORE 1“). Sie hielten den Scan sonst für eine
      // Karte mit halb gelesenem Druckcode, und er wartete länger.
      if (_notCodeWord.hasMatch(text)) continue;
      if (_textWord.hasMatch(text) && _digit.allMatches(text).length < 2) continue;
      if (_editionLine(text)) continue;
      final flat = text.replaceAll(' ', '');
      if (!RegExp('[A-Z]').hasMatch(flat.substring(0, math.min(4, flat.length)))) continue;
      if (!out.contains(text)) out.add(text);
      if (out.length == 4) break;
    }
    return out;
  }

  /// „1. AUFLAGE“ oder „1ST EDITION“ neben dem Kartencode, auch verlesen
  /// und mit Ziffern des Kartencodes davor („11AUFIAGE“, „PE0524HANFAGE“,
  /// „H0S2NNANFLAGL“, Stoves Mikanko-Versprechen vom 09.12.2026): kein
  /// Druckcode (seit 1.21.3). Sonst wartete der Scan auf einen Druckcode, der
  /// nur „verlesen“ schien.
  static bool _editionLine(String text) {
    for (final m in RegExp('[A-Z]{6,}').allMatches(text)) {
      for (final word in const ['AUFLAGE', 'EDITION']) {
        if (_nearIn(word, m.group(0)!) <= 2) return true;
      }
    }
    return false;
  }

  /// Kleinster Editierabstand von [pattern] zu einem Stück von [text].
  static int _nearIn(String pattern, String text) {
    var prev = List<int>.filled(text.length + 1, 0);
    for (var i = 1; i <= pattern.length; i++) {
      final cur = List<int>.filled(text.length + 1, i);
      for (var j = 1; j <= text.length; j++) {
        final same = pattern.codeUnitAt(i - 1) == text.codeUnitAt(j - 1);
        cur[j] = math.min(math.min(prev[j] + 1, cur[j - 1] + 1), prev[j - 1] + (same ? 0 : 1));
      }
      prev = cur;
    }
    return prev.reduce(math.min);
  }

  /// Sprache des Kartentexts in der unteren Kartenhälfte. Zählt nur, wenn
  /// mindestens vier Wörter einer Sprache lesbar waren und doppelt so viele
  /// wie von der anderen.
  static String? _textLang(List<OcrLine> lines) {
    var german = 0, english = 0;
    for (final l in lines) {
      if (l.cy < 0.55) continue;
      german += _germanWords.allMatches(l.text).length;
      english += _englishWords.allMatches(l.text).length;
    }
    if (german >= 4 && german >= 2 * english) return 'DE';
    if (english >= 4 && english >= 2 * german) return 'EN';
    return null;
  }

  static String _toDigits(String s) => s
      .replaceAll(RegExp('[Oo]'), '0')
      .replaceAll(RegExp('[IlL]'), '1')
      .replaceAll('S', '5')
      .replaceAll('B', '8')
      .replaceAll('Z', '2');

  // --- Magic --------------------------------------------------------------

  static CollectorInfo? _findCollector(List<OcrLine> bottom) {
    // 1. Alte Karten: Nummer und Gesamtzahl stehen am Ende der Copyright-Zeile.
    //    Die oberste passende Zeile gehört zur Karte im Rahmen, tiefere zu
    //    Karten, die darunter hervorschauen.
    for (final l in bottom) {
      if (!_context.hasMatch(l.text)) continue;
      final m = _lastPair(l.text, minTotal: 1);
      if (m != null) return m;
    }
    // 2. Karten ab 2015: "123/280 U" am Zeilenanfang.
    for (final l in bottom) {
      final m = RegExp(r'^[^A-Za-z0-9]*([0-9]{1,4}) ?/ ?([0-9]{1,4}) ([CURMLTSP])(?![A-Za-z])').firstMatch(l.text);
      if (m != null) return CollectorInfo(_trimZeros(m.group(1)!), int.parse(m.group(2)!), m.group(3));
    }
    // Neue Karten im alten Rahmen (Retro, gedruckt ab 2015): Die Nummer steht
    // ohne Gesamtzahl am Ende der Copyright-Zeile, die nur ein Jahr nennt.
    // Alte Karten nennen dort eine Jahresspanne oder Nummer/Gesamtzahl.
    for (final l in bottom) {
      if (!_context.hasMatch(l.text) || _yearRange.hasMatch(l.text) || _pair.hasMatch(l.text)) continue;
      final m = _copyrightNumber.firstMatch(l.text);
      if (m != null && int.parse(m.group(1)!) >= 2015 && int.parse(m.group(2)!) > 0 && m.group(2) != m.group(1)) {
        return CollectorInfo(_trimZeros(m.group(2)!));
      }
      // Dieselbe Nummer, von der Texterkennung als eigene Zeile abgetrennt:
      // rechts neben der Copyright-Zeile, auf gleicher Höhe.
      if (_singleNewYear(l.text)) {
        for (final n in bottom) {
          if (identical(n, l) || (n.cy - l.cy).abs() > 0.015 || n.left < l.right - 0.03 || n.left > 0.8) continue;
          final digits = _bare(n.text);
          if (digits != null) return CollectorInfo(_trimZeros(digits));
        }
      }
    }
    // 3. Karten ab 2023: "U 0123" ohne Gesamtzahl. Nicht in der
    //    Copyright-Zeile: Wird © als C gelesen, sähe "& C 1993-2011" sonst
    //    wie Seltenheit und Nummer aus.
    for (final l in bottom) {
      if (_context.hasMatch(l.text)) continue;
      final m = _rarityNumber.firstMatch(l.text);
      if (m != null && l.left < 0.5) return CollectorInfo(_trimZeros(m.group(2)!), null, m.group(1));
    }
    // Dieselbe Zeile, wie die Texterkennung sie bei hoher Auflösung oft
    // liefert: ohne Leerzeichen ("R0087"), mit O statt 0 ("R OO87"), mit
    // verlesenem Buchstaben davor oder die vier Ziffern allein, weil der
    // Buchstabe als eigene Zeile abgetrennt wurde. Vier Stellen mit führender
    // Null sind keine Jahreszahl und keine Stärke.
    for (final l in bottom) {
      if (l.cy < 0.88 || l.left > 0.45) continue;
      final m = _paddedNumber.firstMatch(l.text.trim());
      if (m == null) continue;
      final digits = m.group(2)!.replaceAll(RegExp('[OoQ]'), '0');
      if (digits.startsWith('0') && int.parse(digits) > 0) return CollectorInfo(_trimZeros(digits), null, m.group(1));
    }
    // Commander-Karten bis 2022: "210 M", Nummer und Seltenheit ohne
    // Gesamtzahl, links unten als eigene Zeile.
    for (final l in bottom) {
      if (l.cy < 0.88 || l.left > 0.45) continue;
      final m = _numberRarity.firstMatch(l.text.trim());
      if (m != null && int.parse(m.group(1)!) > 0) return CollectorInfo(_trimZeros(m.group(1)!), null, m.group(2));
    }
    // 4. Nummer steht als eigene Zeile da. Stärke/Widerstandskraft (4/4)
    //    scheidet über die Mindestgröße der Gesamtzahl aus.
    for (final l in bottom) {
      final m = _lastPair(l.text, minTotal: 30);
      if (m != null) return m;
    }
    // 5. Nur die Nummer, unten links in der oberen der zwei Zeilen ("290",
    //    "008"): Showcase-, randlose und Commander-Karten im Rahmen ab 2015
    //    drucken keine Gesamtzahl, und der Seltenheitsbuchstabe daneben kommt
    //    oft als eigene Zeile an. Die Stelle ist an 310 Karten gemessen
    //    (kartenlayouts.json, Muster m15): links bis 0,21, Höhe 0,93 bis
    //    0,95. Darunter (ab 0,957) steht bei Yu-Gi-Oh der Kartencode.
    for (final l in bottom) {
      if (l.left > 0.21 || l.right > 0.32 || l.cy < 0.915 || l.cy > 0.957) continue;
      final digits = _bare(l.text);
      if (digits != null) return CollectorInfo(_trimZeros(digits));
    }
    return null;
  }

  /// Ziffern einer Zeile, die nur aus einer ein- bis dreistelligen Nummer
  /// besteht. O und Q zählen als Null, wenn auch eine echte Ziffer dabei ist.
  static String? _bare(String text) {
    final m = _bareNumber.firstMatch(text.trim());
    if (m == null || !RegExp('[0-9]').hasMatch(m.group(1)!)) return null;
    final digits = m.group(1)!.replaceAll(RegExp('[OoQ]'), '0');
    return int.parse(digits) > 0 ? digits : null;
  }

  /// Nennt die Copyright-Zeile ein einzelnes Jahr ab 2015 und sonst keine Zahl?
  static bool _singleNewYear(String text) {
    final numbers = RegExp('[0-9]+').allMatches(text).map((m) => m.group(0)!).toList();
    return numbers.length == 1 && numbers.single.length == 4 && int.parse(numbers.single) >= 2015 && int.parse(numbers.single) < 2100;
  }

  static CollectorInfo? _lastPair(String text, {required int minTotal}) {
    CollectorInfo? found;
    for (final m in _pair.allMatches(text)) {
      final total = int.parse(m.group(2)!);
      final number = int.parse(m.group(1)!);
      if (total < minTotal || number == 0) continue;
      found = CollectorInfo(_trimZeros(m.group(1)!), total);
    }
    return found;
  }

  static String _trimZeros(String s) {
    final t = s.replaceFirst(RegExp('^0+'), '');
    return t.isEmpty ? '0' : t;
  }

  static (String, String)? _findSetLang(List<OcrLine> bottom) {
    for (final l in bottom) {
      final m = _setLang.firstMatch(l.text.toUpperCase());
      if (m != null && RegExp('[A-Z]').hasMatch(m.group(1)!)) {
        return (m.group(1)!, m.group(2)!);
      }
    }
    for (final l in bottom) {
      final m = _setLangLoose.firstMatch(l.text.trim());
      if (m != null && RegExp('[A-Z]').hasMatch(m.group(1)!)) {
        return (m.group(1)!, m.group(2) ?? m.group(3)!);
      }
    }
    return null;
  }

  static int? _findYear(List<OcrLine> bottom) {
    for (final l in bottom) {
      final r = _yearRange.firstMatch(l.text);
      if (r != null) return int.parse(r.group(1)!);
    }
    // Vor dem einzelnen Jahr: In „&1993-201O“ ist 1993 nur der Anfang.
    for (final l in bottom) {
      final r = _yearRangeLoose.firstMatch(l.text);
      if (r == null) continue;
      final year = int.parse(r.group(1)!.replaceAll('O', '0').replaceAll(RegExp('[Il]'), '1'));
      // Ältere Karten tragen die Spanne bis 2014, seither nur ein Jahr.
      if (year >= 2003 && year <= 2015) return year;
    }
    for (final l in bottom) {
      if (!_context.hasMatch(l.text)) continue;
      final s = _yearSingle.firstMatch(l.text);
      if (s != null) return int.parse(s.group(1)!);
    }
    return null;
  }
}
