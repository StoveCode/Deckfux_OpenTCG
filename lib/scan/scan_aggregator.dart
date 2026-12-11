import 'dart:collection';

import '../core/text_norm.dart';
import 'frame_reading.dart';

/// Ein Wert mit der Zahl der Bilder, in denen er gelesen wurde.
class Voted<T> {
  const Voted(this.value, this.votes);
  final T value;
  final int votes;

  @override
  String toString() => '$value ($votes)';
}

/// Zusammenfassung der letzten Bilder.
class ScanSnapshot {
  const ScanSnapshot({
    required this.frames,
    required this.game,
    required this.names,
    this.collector,
    this.copyrightYear,
    this.setCode,
    this.langCode,
    this.passcode,
    this.ygoSetCode,
    this.ygoSetCodesSeen = const [],
    this.setCodesSeen = const [],
    this.raritiesSeen = const [],
    this.ygoCodeLines = const [],
    this.textLang,
    this.framesWithIdentifier = 0,
    this.framesWithName = 0,
    this.sinceFirstName = Duration.zero,
    this.sinceFirstIdentifier = Duration.zero,
    this.identifierSeen = false,
    this.codeTraceSeen = false,
    this.titleReadOnce = false,
    this.titleBeforeIdentifier = false,
  });

  /// Zahl der ausgewerteten Bilder im Fenster.
  final int frames;
  final Game? game;

  /// Gelesene Titel, häufigster zuerst.
  final List<Voted<String>> names;

  final Voted<CollectorInfo>? collector;
  final int? copyrightYear;
  final String? setCode;
  final String? langCode;
  final Voted<String>? passcode;
  final Voted<YgoSetCode>? ygoSetCode;

  /// Alle im Fenster gelesenen Druckcodes mit der Zahl ihrer Bilder, auch
  /// einmal gelesene. Der Druckcode ist klein und kommt oft nur in einem von
  /// zehn Bildern an. Für sich zählt ein einzelner Wert nicht, wohl aber,
  /// wenn er zu einem Druck der Karte passt, die der Kartencode bestimmt hat.
  final List<Voted<YgoSetCode>> ygoSetCodesSeen;

  /// Alle gelesenen Magic-Set-Kürzel mit der Zahl ihrer Bilder, auch die
  /// unter [LookupGate.minVotes] (seit 1.23.1). Das kleine Kürzel kommt oft
  /// nur ein- oder zweimal gleich an; passt es mit Nummer und Titel zu genau
  /// einem Druck, entscheidet es trotzdem (siehe MagicResolver).
  final List<Voted<String>> setCodesSeen;

  /// Gelesene Seltenheitsbuchstaben neben der Magic-Nummer mit der Zahl
  /// ihrer Bilder (seit 1.23.1), siehe [CollectorInfo.letter].
  final List<Voted<String>> raritiesSeen;

  /// Steht neben der Nummer meist ein T? So sind Spielsteine gekennzeichnet
  /// („T 0011“); sie tragen das Set-Kürzel ihres Sets (FRA), liegen in den
  /// Daten aber im Spielstein-Set (TFRA).
  bool get tokenMarked =>
      raritiesSeen.isNotEmpty &&
      raritiesSeen.first.value == 'T' &&
      (raritiesSeen.length == 1 || raritiesSeen[1].votes < raritiesSeen.first.votes);

  /// Kurze Zeilen, die wie ein Druckcode beginnen, aber nicht als Druckcode
  /// lesbar waren, mit der Zahl ihrer Bilder. Siehe [FrameReading.ygoCodeLines].
  final List<Voted<String>> ygoCodeLines;

  /// Sprache des Kartentexts (DE oder EN), wenn mindestens zwei Bilder sie
  /// übereinstimmend zeigen.
  final String? textLang;

  /// Bilder im Fenster, in denen eine Kennung (Nummer oder Code) gelesen wurde.
  final int framesWithIdentifier;
  final int framesWithName;

  /// Zeit, seit zum ersten Mal ein Titel gelesen wurde.
  final Duration sinceFirstName;

  /// Zeit, seit zum ersten Mal eine Kennung gelesen wurde, auch eine einzelne.
  final Duration sinceFirstIdentifier;

  /// Seit Beginn des Wartens wurde mindestens einmal eine Kennung gelesen,
  /// auch wenn sie inzwischen aus dem Fenster der letzten Bilder gefallen ist.
  final bool identifierSeen;

  /// Ob bei dieser Karte schon ein Bruchstück eines Yu-Gi-Oh-Druckcodes
  /// gelesen wurde, auch wenn es nicht mehr im Fenster liegt (seit 1.20.1).
  final bool codeTraceSeen;

  /// Der häufigste Titel kam wörtlich nur einmal an, seine übrigen Stimmen
  /// stammen von ähnlichen Lesungen (seit 1.20.1). Allein auf so einen Titel
  /// übernimmt der Scan nichts ohne Rückfrage: Ein einmal verlesener Titel
  /// kann der Name einer anderen Karte sein („WIND-UP RAT“ für Wind-Up Bat).
  final bool titleReadOnce;

  /// Der Titel kam nur in Bildern an, bevor die Kennung zu lesen war, und
  /// in keinem Bild seitdem (seit 1.21.6). Das ist beim Zoom auf die kleine
  /// Schrift üblich, kann aber auch der Titel der vorigen Karte sein, wenn
  /// der neue unscharf bleibt (Stoves Gebirge vom 09.12.2026, gelesen als
  /// „Zorn der Nachfahren“). Passt er nicht zur Kennung, zählt er dann
  /// nicht, wenn das Motiv die Karte der Kennung bestätigt.
  final bool titleBeforeIdentifier;

  String? get bestName => names.isEmpty ? null : names.first.value;

  /// Derselbe Stand mit festgelegtem Spiel: Im Modus „Auto“ ergibt sich das
  /// Spiel manchmal erst aus dem Titel (siehe CardLookup).
  ScanSnapshot withGame(Game game) => ScanSnapshot(
        frames: frames,
        game: game,
        names: names,
        collector: collector,
        copyrightYear: copyrightYear,
        setCode: setCode,
        langCode: langCode,
        passcode: passcode,
        ygoSetCode: ygoSetCode,
        ygoSetCodesSeen: ygoSetCodesSeen,
        setCodesSeen: setCodesSeen,
        raritiesSeen: raritiesSeen,
        ygoCodeLines: ygoCodeLines,
        textLang: textLang,
        framesWithIdentifier: framesWithIdentifier,
        framesWithName: framesWithName,
        sinceFirstName: sinceFirstName,
        sinceFirstIdentifier: sinceFirstIdentifier,
        identifierSeen: identifierSeen,
        codeTraceSeen: codeTraceSeen,
        titleReadOnce: titleReadOnce,
      );

  /// [r] ohne das, was zu dieser Karte gehört (seit 1.21.6). Nach einer
  /// Übernahme liegt die Karte oft noch kurz im Bild, während die nächste
  /// schon kommt; ihr Titel ging sonst an die nächste Karte (Stoves
  /// Scan-Protokoll vom 09.12.2026: „Arkanes Petschaft · Nr. 55“ sicher,
  /// danach „Arkanes Petschaft · Nr. 165“). Trägt [r] ihren Titel, gehört
  /// das ganze Bild zu ihr, außer es trägt auch eine andere Kennung; sonst
  /// fallen nur ihre Nummer mit Set, ihr Kartencode und ihr Druckcode weg.
  /// Gibt [r] selbst zurück, wenn nichts wegfällt.
  FrameReading strip(FrameReading r) {
    final read = r.name;
    // Eine andere Kennung im selben Bild: eine andere Karte mit ähnlichem
    // Titel (Harpie Lady 1 und 2). Dann bleibt ihr Titel.
    final otherId = (r.collector != null && collector != null && r.collector != collector!.value) ||
        (r.passcode != null && passcode != null && r.passcode != passcode!.value) ||
        (r.ygoSetCode != null && ygoSetCode != null && r.ygoSetCode!.shapeKey != ygoSetCode!.value.shapeKey);
    if (!otherId &&
        read != null &&
        names.indexed.any((e) => (e.$1 == 0 || e.$2.votes >= 2) && _sameCardTitle(read, e.$2.value))) {
      return FrameReading(game: r.game);
    }
    final dropNumber = r.collector != null && collector != null && r.collector == collector!.value && (r.setCode == null || r.setCode == setCode);
    final dropPass = r.passcode != null && r.passcode == passcode?.value;
    final dropCode = r.ygoSetCode != null && ygoSetCode != null && r.ygoSetCode!.shapeKey == ygoSetCode!.value.shapeKey;
    if (!dropNumber && !dropPass && !dropCode) return r;
    return FrameReading(
      game: r.game,
      name: r.name,
      collector: dropNumber ? null : r.collector,
      copyrightYear: r.copyrightYear,
      setCode: dropNumber ? null : r.setCode,
      langCode: r.langCode,
      passcode: dropPass ? null : r.passcode,
      ygoSetCode: dropCode ? null : r.ygoSetCode,
      ygoCodeLines: dropCode ? const [] : r.ygoCodeLines,
      textLang: r.textLang,
    );
  }

  /// Zwei Lesungen desselben Titels, auch wenn eine hinten mehr trägt
  /// („ROTER NOVA-DRACHE- BRENNENDE SELE V INSTERNIS“ mit dem Attribut
  /// dahinter, „… BRENNENDE SEELE VF“).
  static bool _sameCardTitle(String a, String b) {
    if (sameTitleRead(a, b)) return true;
    final x = normName(a), y = normName(b);
    final n = x.length < y.length ? x.length : y.length;
    return n >= 12 && nameSimilarity(x.substring(0, n), y.substring(0, n)) >= 0.85;
  }

  /// Derselbe Stand ohne Titel ([titleBeforeIdentifier]).
  ScanSnapshot withoutNames() => ScanSnapshot(
        frames: frames,
        game: game,
        names: const [],
        collector: collector,
        copyrightYear: copyrightYear,
        setCode: setCode,
        langCode: langCode,
        passcode: passcode,
        ygoSetCode: ygoSetCode,
        ygoSetCodesSeen: ygoSetCodesSeen,
        setCodesSeen: setCodesSeen,
        raritiesSeen: raritiesSeen,
        ygoCodeLines: ygoCodeLines,
        textLang: textLang,
        framesWithIdentifier: framesWithIdentifier,
        sinceFirstIdentifier: sinceFirstIdentifier,
        identifierSeen: identifierSeen,
        codeTraceSeen: codeTraceSeen,
      );

  /// Derselbe Stand mit [passcode] als Kartencode, für eine übers Bild
  /// gefundene Yu-Gi-Oh-Karte ([ArtHash]).
  ScanSnapshot withPasscode(String passcode) => ScanSnapshot(
        frames: frames,
        game: Game.yugioh,
        names: names,
        collector: collector,
        copyrightYear: copyrightYear,
        setCode: setCode,
        langCode: langCode,
        passcode: Voted(passcode, 1),
        ygoSetCode: ygoSetCode,
        ygoSetCodesSeen: ygoSetCodesSeen,
        setCodesSeen: setCodesSeen,
        raritiesSeen: raritiesSeen,
        ygoCodeLines: ygoCodeLines,
        textLang: textLang,
        framesWithIdentifier: framesWithIdentifier,
        framesWithName: framesWithName,
        sinceFirstName: sinceFirstName,
        sinceFirstIdentifier: sinceFirstIdentifier,
        identifierSeen: identifierSeen,
        codeTraceSeen: codeTraceSeen,
        titleReadOnce: titleReadOnce,
      );

  /// Derselbe Stand mit [code] als gelesenem Set-Kürzel: Es kam seltener als
  /// [LookupGate.minVotes]-mal an, passt aber mit Nummer und Titel zu genau
  /// einem Druck (MagicResolver).
  ScanSnapshot withSetCode(String code) => ScanSnapshot(
        frames: frames,
        game: game,
        names: names,
        collector: collector,
        copyrightYear: copyrightYear,
        setCode: code,
        langCode: langCode,
        passcode: passcode,
        ygoSetCode: ygoSetCode,
        ygoSetCodesSeen: ygoSetCodesSeen,
        setCodesSeen: setCodesSeen,
        raritiesSeen: raritiesSeen,
        ygoCodeLines: ygoCodeLines,
        textLang: textLang,
        framesWithIdentifier: framesWithIdentifier,
        framesWithName: framesWithName,
        sinceFirstName: sinceFirstName,
        sinceFirstIdentifier: sinceFirstIdentifier,
        identifierSeen: identifierSeen,
        codeTraceSeen: codeTraceSeen,
        titleReadOnce: titleReadOnce,
        titleBeforeIdentifier: titleBeforeIdentifier,
      );

  /// Stabiler Schlüssel: Ändert er sich nicht, liegt dieselbe Karte im Rahmen.
  String get signature => [
        game?.name ?? '-',
        bestName == null ? '-' : normName(bestName!),
        collector?.value.printed ?? '-',
        setCode ?? '-',
        passcode?.value ?? '-',
        ygoSetCode?.value.printed ?? '-',
      ].join('|');

  @override
  String toString() => 'ScanSnapshot($signature, frames: $frames)';
}

/// Sammelt die Ergebnisse mehrerer Kamerabilder und stimmt ab. Ein einzelnes
/// Bild reicht nicht: Im Fototest wurde zum Beispiel 119 statt 169 gelesen.
class ScanAggregator {
  ScanAggregator({this.window = 14, this.minVotes = 3, this.maxAge = const Duration(seconds: 5)});

  /// Zahl der Bilder, die in die Abstimmung eingehen.
  final int window;

  /// Kennungen (Nummer, Jahr, Set, Codes) zählen erst, wenn so viele Bilder
  /// übereinstimmen. Ein einmal gelesener Wert kann ein Lesefehler sein und
  /// darf nie zu einer Übernahme ohne Rückfrage führen.
  final int minVotes;

  /// Ältere Bilder stimmen nicht mehr mit. Die Grenze liegt knapp über der
  /// längsten Wartezeit auf eine Kennung ([LookupGate.extended]): Eine früh
  /// einmal gelesene Nummer zählt so noch mit, wenn sie kurz vor Ablauf
  /// bestätigt wird. Mit der hochauflösenden Kamera dauert ein Bild länger;
  /// ohne Grenze reichte das Fenster dann viele Sekunden zurück.
  final Duration maxAge;
  final Queue<FrameReading> _frames = Queue<FrameReading>();
  final Queue<DateTime> _times = Queue<DateTime>();

  int get length => _frames.length;

  DateTime? _firstNameAt;
  String? _clockName;
  int _otherName = 0;
  String? _lastOther;
  DateTime? _firstIdentifierAt;
  bool _codeTrace = false;
  DateTime? _lastAt;

  /// Nimmt das Ergebnis eines Bildes auf. [at] ist der Zeitpunkt des Bildes,
  /// in Tests frei wählbar.
  void add(FrameReading reading, {DateTime? at}) {
    final now = at ?? DateTime.now();
    _lastAt = now;
    final name = reading.name;
    if (name != null) {
      // Liegt plötzlich eine andere Karte im Rahmen, beginnt das Warten neu.
      // Sonst erbte sie die Wartezeit der vorigen Karte.
      if (_clockName != null && nameSimilarity(name, _clockName!) < 0.5 && !_sharesIdentifier(reading)) {
        // Zwei verschiedene Fehllesungen nacheinander sind keine neue Karte:
        // Der andere Titel muss sich gleichen (seit 1.20.1). Bei Folie
        // begann das Warten sonst immer wieder von vorn, und mit ihm fielen
        // die schon gelesenen Codes heraus (Stove: 12,7 s für eine Karte).
        _otherName = _otherName > 0 && nameSimilarity(name, _lastOther!) < 0.6 ? 1 : _otherName + 1;
        _lastOther = name;
        if (_otherName >= 2) {
          // Zweimal in Folge ein ganz anderer Titel: Das ist eine andere
          // Karte. Was von der vorigen gelesen wurde, zählt nicht mehr mit,
          // sonst trüge die neue Karte die Nummer der alten.
          while (_frames.length > _otherName - 1) {
            _frames.removeFirst();
            _times.removeFirst();
          }
          _firstNameAt = now;
          _firstIdentifierAt = null;
          _codeTrace = false;
          _clockName = name;
          _otherName = 0;
        }
      } else {
        _otherName = 0;
      }
      _firstNameAt ??= now;
      _clockName ??= name;
    }
    if (reading.collector != null ||
        reading.setCode != null ||
        reading.passcode != null ||
        reading.ygoSetCode != null) {
      _firstIdentifierAt ??= now;
    }
    if (reading.ygoCodeLines.isNotEmpty) _codeTrace = true;
    _frames.addLast(reading);
    _times.addLast(now);
    while (_frames.length > window || now.difference(_times.first) > maxAge) {
      _frames.removeFirst();
      _times.removeFirst();
    }
  }

  /// Trägt das Bild eine Kennung, die schon im Fenster steht (derselbe
  /// Druckcode, Kartencode oder dieselbe Nummer im selben Set)? Dann liegt
  /// dieselbe Karte da, wie anders der Titel auch gelesen wurde (seit 1.20.1).
  /// Bei Folie kamen sonst immer wieder zwei gleich verlesene Titelreste
  /// („HGITS“, „HGITL“) nacheinander an, die Wartezeit begann von vorn, und
  /// eine Karte mit 14-mal gelesenem Druckcode brauchte 12,9 s.
  bool _sharesIdentifier(FrameReading r) {
    final code = r.ygoSetCode, pass = r.passcode, number = r.collector, set = r.setCode;
    return _frames.any((f) =>
        (code != null && f.ygoSetCode == code) ||
        (pass != null && f.passcode == pass) ||
        (number != null && set != null && f.collector == number && f.setCode == set));
  }

  void reset() {
    _frames.clear();
    _times.clear();
    _firstNameAt = null;
    _firstIdentifierAt = null;
    _codeTrace = false;
    _lastAt = null;
    _clockName = null;
    _otherName = 0;
    _lastOther = null;
  }

  Duration _since(DateTime? start) =>
      start == null || _lastAt == null ? Duration.zero : _lastAt!.difference(start);

  ScanSnapshot snapshot({Game? forced}) {
    final games = <Game, int>{};
    for (final f in _frames) {
      if (f.game != null) games[f.game!] = (games[f.game!] ?? 0) + 1;
    }
    Game? game = forced;
    if (game == null && games.isNotEmpty) {
      final sorted = games.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      game = sorted.first.key;
    }

    // Titel: Schreibvarianten desselben Namens zählen zusammen.
    final byNorm = <String, Map<String, int>>{};
    var framesWithName = 0;
    for (final f in _frames) {
      final n = f.name;
      if (n == null) continue;
      framesWithName++;
      final key = normName(n);
      if (key.isEmpty) continue;
      final variants = byNorm.putIfAbsent(key, () => <String, int>{});
      variants[n] = (variants[n] ?? 0) + 1;
    }
    // Verlesene Schreibweisen desselben Titels zählen seit 1.20.1 ebenfalls
    // zusammen („RITTER DES UHRWERKS“, „RYTTER DES UHRWERAS“, „RITTER DES
    // UHRWERIS“): Bei Folie oder wenig Licht kam sonst kaum ein Titel dreimal
    // gleich an, und der Scan wartete, bis die Zeit ablief, oder ganz
    // vergeblich. Die häufigste Schreibweise steht für alle; die übrigen
    // bleiben mit ihren eigenen Stimmen dahinter, für die Suche nach dem
    // Titel.
    final groups = [
      for (final e in byNorm.entries) (key: e.key, variants: e.value, total: e.value.values.fold<int>(0, (a, b) => a + b)),
    ];
    final clusters = <List<({String key, Map<String, int> variants, int total})>>[];
    for (final g in [...groups]..sort((a, b) => b.total.compareTo(a.total))) {
      final home = clusters.where((c) => sameTitleRead(c.first.key, g.key)).firstOrNull;
      if (home == null) {
        clusters.add([g]);
      } else {
        home.add(g);
      }
    }
    final names = <Voted<String>>[];
    final readOnce = <String>{};
    for (final c in clusters) {
      final total = c.fold<int>(0, (n, g) => n + g.total);
      final firsts = [for (final g in c) MapEntry(g.variants.entries.reduce((a, b) => b.value > a.value ? b : a).key, g.total)];
      final best = firsts.reduce((a, b) => b.value > a.value ? b : a);
      if (best.value == 1 && total > 1) readOnce.add(best.key);
      names.add(Voted(best.key, total));
      for (final f in firsts) {
        if (f.key != best.key) names.add(Voted(f.key, f.value));
      }
    }
    names.sort((a, b) {
      final c = b.votes.compareTo(a.votes);
      return c != 0 ? c : b.value.length.compareTo(a.value.length);
    });

    var framesWithId = 0;
    int? firstId;
    var i = 0;
    for (final f in _frames) {
      if (f.collector != null || f.setCode != null || f.passcode != null || f.ygoSetCode != null) {
        framesWithId++;
        firstId ??= i;
      }
      i++;
    }
    // Kam der häufigste Titel nur vor der ersten Kennung an?
    var titleBefore = false;
    if (names.isNotEmpty && firstId != null) {
      final title = names.first.value;
      titleBefore = !_frames.skip(firstId).any((f) => f.name != null && sameTitleRead(f.name!, title));
    }

    return ScanSnapshot(
      frames: _frames.length,
      game: game,
      names: names,
      collector: _trusted(_frames.map((f) => f.collector)),
      copyrightYear: _trusted(_frames.map((f) => f.copyrightYear))?.value,
      setCode: _trusted(_frames.map((f) => f.setCode))?.value,
      langCode: _trusted(_frames.map((f) => f.langCode))?.value,
      passcode: _trusted(_frames.map((f) => f.passcode)),
      ygoSetCode: _trustedCode(_frames.map((f) => f.ygoSetCode)),
      ygoSetCodesSeen: _all(_frames.map((f) => f.ygoSetCode)),
      setCodesSeen: _all(_frames.map((f) => f.setCode)),
      raritiesSeen: _all(_frames.map((f) => f.collector?.letter)),
      ygoCodeLines: _all(_frames.expand((f) => f.ygoCodeLines)),
      textLang: switch (_top(_frames.map((f) => f.textLang))) {
        final t? when t.votes >= 2 => t.value,
        _ => null,
      },
      framesWithIdentifier: framesWithId,
      framesWithName: framesWithName,
      sinceFirstName: _since(_firstNameAt),
      sinceFirstIdentifier: _since(_firstIdentifierAt),
      identifierSeen: _firstIdentifierAt != null,
      codeTraceSeen: _codeTrace,
      titleReadOnce: names.isNotEmpty && readOnce.contains(names.first.value),
      titleBeforeIdentifier: titleBefore,
    );
  }

  Voted<T>? _trusted<T extends Object>(Iterable<T?> values) {
    final t = _top(values);
    return t != null && t.votes >= minVotes ? t : null;
  }

  /// Der Druckcode: Gleich aussehende Lesungen (RAOS-DE018, RA05-DE018,
  /// RAO5-DE018) stimmen seit 1.20.1 gemeinsam ab, die häufigste steht für
  /// alle. Vorher teilten sie sich die Stimmen, und ein Code auf Glitzer kam
  /// selten dreimal gleich an.
  Voted<YgoSetCode>? _trustedCode(Iterable<YgoSetCode?> values) {
    final byShape = <String, Map<YgoSetCode, int>>{};
    for (final v in values) {
      if (v == null) continue;
      final variants = byShape.putIfAbsent(v.shapeKey, () => <YgoSetCode, int>{});
      variants[v] = (variants[v] ?? 0) + 1;
    }
    Voted<YgoSetCode>? top;
    for (final variants in byShape.values) {
      final total = variants.values.fold<int>(0, (a, b) => a + b);
      if (top != null && total <= top.votes) continue;
      top = Voted(variants.entries.reduce((a, b) => b.value > a.value ? b : a).key, total);
    }
    return top != null && top.votes >= minVotes ? top : null;
  }

  /// Alle gelesenen Werte mit ihrer Zahl, häufigster zuerst.
  static List<Voted<T>> _all<T extends Object>(Iterable<T?> values) {
    final counts = <T, int>{};
    for (final v in values) {
      if (v != null) counts[v] = (counts[v] ?? 0) + 1;
    }
    return [for (final e in counts.entries) Voted(e.key, e.value)]..sort((a, b) => b.votes.compareTo(a.votes));
  }

  static Voted<T>? _top<T extends Object>(Iterable<T?> values) {
    final counts = <T, int>{};
    for (final v in values) {
      if (v != null) counts[v] = (counts[v] ?? 0) + 1;
    }
    if (counts.isEmpty) return null;
    final best = counts.entries.reduce((a, b) => b.value > a.value ? b : a);
    return Voted(best.key, best.value);
  }
}

/// Entscheidet, ob genug gelesen ist, um die Karte nachzuschlagen.
///
/// Der Titel ist groß und sofort lesbar, Sammlernummer und Codes sind klein
/// und brauchen ein scharfes Bild. Gewartet wird deshalb nach Zeit, nicht
/// nach der Zahl der Bilder: Ein schnelles Handy liest zehn Bilder pro
/// Sekunde, noch bevor die Kamera scharf gestellt hat.
class LookupGate {
  const LookupGate({
    this.minVotes = 3,
    this.patience = const Duration(milliseconds: 2500),
    this.extended = const Duration(milliseconds: 4500),
    this.second = const Duration(milliseconds: 1500),
    this.deadline = const Duration(milliseconds: 6500),
    this.giveUp = const Duration(seconds: 30),
  });

  /// So oft muss ein Wert übereinstimmend gelesen sein.
  final int minVotes;

  /// So lange wartet der Scan nach dem ersten Titel auf eine Kennung.
  final Duration patience;

  /// Wartezeit, wenn schon einmal eine Kennung gelesen wurde, sie aber noch
  /// nicht oft genug übereinstimmt, und für Karten ohne erkanntes Spiel.
  final Duration extended;

  /// Bei Yu-Gi-Oh: Zeit für die zweite Kennung, wenn die erste feststeht.
  final Duration second;

  /// Spätestens dann wird nachgeschlagen, auch wenn der Titel nur zweimal
  /// gleich ankam (seit 1.20.1): Bei Folie oder wenig Licht wartete der Scan
  /// sonst ohne Ende.
  final Duration deadline;

  /// Liegt die Karte so lange im Rahmen, ohne dass sie gefunden wurde, kommt
  /// „Nicht erkannt“ mit „Von Hand suchen“ (seit 1.22.2, Stove am
  /// 11.12.2026: „obergenze für von hand suchen dann bei 30 sec“). Vorher
  /// schlägt der Scan alle [deadline] still nach und zeigt nur eine
  /// Rückfrage mit Vorschlägen.
  final Duration giveUp;

  /// [withoutTitle]: Darf eine Magic-Karte ohne lesbaren Titel über Set und
  /// Nummer gesucht werden? Nicht, solange die eben behandelte Karte noch im
  /// Bild sein kann: Eine verlesene Nummer von ihr zeigte sonst auf eine
  /// andere Karte.
  bool ready(ScanSnapshot s, {bool withoutTitle = true}) {
    final name = s.names.isNotEmpty && s.names.first.votes >= minVotes;
    if (s.names.isNotEmpty && s.names.first.votes >= 2 && s.sinceFirstName >= deadline) return true;
    switch (s.game) {
      case Game.yugioh:
        final code = (s.passcode?.votes ?? 0) >= minVotes;
        final set = (s.ygoSetCode?.votes ?? 0) >= minVotes;
        if (code && set) return true;
        // Eine der beiden Kennungen steht: der anderen noch etwas Zeit geben.
        if (code || set) return s.sinceFirstIdentifier >= second;
        // Nur über den Titel sind Yu-Gi-Oh-Karten selten zu finden. Kam aber
        // nach [patience] nichts vom Kartencode oder Druckcode an, nicht
        // einmal ein Bruchstück, bringt weiteres Warten selten etwas: Dann
        // geht es los wie bei Magic (seit 1.20.1, vorher immer 4,5 s).
        return name && s.sinceFirstName >= (s.identifierSeen || s.codeTraceSeen ? extended : patience);
      case Game.magic:
        // Kein Titel lesbar (verwackelt, Folie): Set und Nummer reichen nach
        // der längeren Wartezeit, das Motiv muss sie dann bestätigen (seit
        // 1.21.6; vorher wartete der Scan ohne Ende).
        if (!name) {
          return withoutTitle &&
              s.names.isEmpty &&
              (s.collector?.votes ?? 0) >= minVotes &&
              s.setCode != null &&
              s.sinceFirstIdentifier >= extended;
        }
        if ((s.collector?.votes ?? 0) >= minVotes) return true;
        return s.sinceFirstName >= (s.identifierSeen ? extended : patience);
      case null:
        // Spiel nicht erkennbar: Kam eine Kennung oder ein Bruchstück an,
        // lohnt längeres Warten, sonst zählt der Titel nach derselben Zeit
        // wie im festen Modus (seit 1.20.1; vorher wartete „Auto“ bei einer
        // Magic-Karte ohne lesbare Nummer 4,5 s statt 2,5 s).
        return name && s.sinceFirstName >= (s.identifierSeen || s.codeTraceSeen ? extended : patience);
    }
  }
}

/// Zwei Lesungen desselben Titels, auch verlesen: nach [normName] zu vier
/// Fünfteln gleich. Kurze Titel (unter sechs Zeichen) müssen gleich sein,
/// sonst wären „Wald“ und „Wal“ einer.
bool sameTitleRead(String a, String b) {
  if (a == b) return true;
  final x = normName(a), y = normName(b);
  if (x.length < 6 || y.length < 6) return x == y;
  return nameSimilarity(x, y) >= 0.8;
}
