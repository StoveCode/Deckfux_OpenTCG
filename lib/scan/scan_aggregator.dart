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
    this.ygoCodeLines = const [],
    this.textLang,
    this.framesWithIdentifier = 0,
    this.framesWithName = 0,
    this.sinceFirstName = Duration.zero,
    this.sinceFirstIdentifier = Duration.zero,
    this.identifierSeen = false,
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

  String? get bestName => names.isEmpty ? null : names.first.value;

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
  DateTime? _firstIdentifierAt;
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
      if (_clockName != null && nameSimilarity(name, _clockName!) < 0.5) {
        _otherName++;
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
    _frames.addLast(reading);
    _times.addLast(now);
    while (_frames.length > window || now.difference(_times.first) > maxAge) {
      _frames.removeFirst();
      _times.removeFirst();
    }
  }

  void reset() {
    _frames.clear();
    _times.clear();
    _firstNameAt = null;
    _firstIdentifierAt = null;
    _lastAt = null;
    _clockName = null;
    _otherName = 0;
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
    final names = <Voted<String>>[];
    for (final variants in byNorm.values) {
      final total = variants.values.fold<int>(0, (a, b) => a + b);
      final best = variants.entries.reduce((a, b) => b.value > a.value ? b : a).key;
      names.add(Voted(best, total));
    }
    names.sort((a, b) {
      final c = b.votes.compareTo(a.votes);
      return c != 0 ? c : b.value.length.compareTo(a.value.length);
    });

    var framesWithId = 0;
    for (final f in _frames) {
      if (f.collector != null || f.setCode != null || f.passcode != null || f.ygoSetCode != null) {
        framesWithId++;
      }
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
      ygoSetCode: _trusted(_frames.map((f) => f.ygoSetCode)),
      ygoSetCodesSeen: _all(_frames.map((f) => f.ygoSetCode)),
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
    );
  }

  Voted<T>? _trusted<T extends Object>(Iterable<T?> values) {
    final t = _top(values);
    return t != null && t.votes >= minVotes ? t : null;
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

  bool ready(ScanSnapshot s) {
    final name = s.names.isNotEmpty && s.names.first.votes >= minVotes;
    switch (s.game) {
      case Game.yugioh:
        final code = (s.passcode?.votes ?? 0) >= minVotes;
        final set = (s.ygoSetCode?.votes ?? 0) >= minVotes;
        if (code && set) return true;
        // Eine der beiden Kennungen steht: der anderen noch etwas Zeit geben.
        if (code || set) return s.sinceFirstIdentifier >= second;
        // Nur über den Titel sind Yu-Gi-Oh-Karten selten zu finden.
        return name && s.sinceFirstName >= extended;
      case Game.magic:
        if (!name) return false;
        if ((s.collector?.votes ?? 0) >= minVotes) return true;
        return s.sinceFirstName >= (s.identifierSeen ? extended : patience);
      case null:
        // Spiel nicht erkennbar: Nach längerem Warten zählt der Titel allein.
        return name && s.sinceFirstName >= extended;
    }
  }
}
