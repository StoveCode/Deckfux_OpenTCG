/// Textvereinheitlichung für den Abgleich von Kartennamen.
///
/// `normName` entspricht der Funktion `norm` aus Schritt 1A (ygolib.py):
/// Akzente entfernen, klein schreiben, Anführungszeichen streichen,
/// Bindestriche und alle übrigen Sonderzeichen zu Leerzeichen.
library;

const Map<String, String> _fold = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ā': 'a', 'ă': 'a', 'ą': 'a', // l10n-ok
  'ç': 'c', 'ć': 'c', 'č': 'c',
  'ď': 'd',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ē': 'e', 'ė': 'e', 'ę': 'e', 'ě': 'e',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ī': 'i', 'į': 'i',
  'ñ': 'n', 'ń': 'n', 'ň': 'n',
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ō': 'o', 'ő': 'o', // l10n-ok
  'ř': 'r',
  'ś': 's', 'š': 's', 'ş': 's',
  'ť': 't',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ū': 'u', 'ů': 'u', 'ű': 'u', // l10n-ok
  'ý': 'y', 'ÿ': 'y',
  'ź': 'z', 'ż': 'z', 'ž': 'z',
};

final RegExp _quotes = RegExp('[‘’“”„«»\'"`]');
final RegExp _dashes = RegExp('[‐-―\\-]');
final RegExp _nonAlnum = RegExp('[^a-z0-9 ]');
final RegExp _spaces = RegExp(r'\s+');

/// Entfernt Akzente (ä -> a, é -> e). Das ß bleibt stehen und wird in
/// [normName] wie in Schritt 1A zu einem Leerzeichen.
String foldAccents(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    final c = String.fromCharCode(r);
    b.write(_fold[c] ?? c);
  }
  return b.toString();
}

String normName(String s) {
  var t = foldAccents(s.toLowerCase());
  t = t.replaceAll(_quotes, '');
  t = t.replaceAll(_dashes, ' ');
  t = t.replaceAll(_nonAlnum, ' ');
  return t.replaceAll(_spaces, ' ').trim();
}

/// Cardmarket- und YGOPRODeck-Namen für Yu-Gi-Oh (ygomap.cname):
/// Zusatz "(Skill Card)" und Sternsymbole entfallen vor dem Vergleich.
String normYgoName(String s) {
  var t = s.replaceAll(RegExp(r'\s*\((Skill Card|Skill|Skills)\)\s*$'), '');
  t = t.replaceAll('★', '').replaceAll('☆', '');
  return normName(t);
}

/// Editierabstand (Levenshtein) mit optionaler Obergrenze.
final RegExp _entity = RegExp(r'&(#[xX][0-9a-fA-F]{1,6}|#[0-9]{1,7}|[a-zA-Z]{2,6});');
const Map<String, String> _namedEntities = {'amp': '&', 'quot': '"', 'apos': "'", 'lt': '<', 'gt': '>', 'nbsp': ' '};

/// Macht aus HTML-Zeichenfolgen wieder Text: "&amp;#80;" wird zu "P",
/// "&amp;" zu "&". Yugipedia liefert manche Namen doppelt verpackt, darum
/// mehrere Durchgänge. Unbekannte Folgen bleiben stehen.
String decodeHtmlEntities(String s) {
  var text = s;
  for (var pass = 0; pass < 3 && text.contains('&'); pass++) {
    final next = text.replaceAllMapped(_entity, (m) {
      final body = m.group(1)!;
      if (!body.startsWith('#')) return _namedEntities[body] ?? m.group(0)!;
      final hex = body[1] == 'x' || body[1] == 'X';
      final code = int.tryParse(body.substring(hex ? 2 : 1), radix: hex ? 16 : 10);
      final valid = code != null && code > 0 && code <= 0x10FFFF && (code < 0xD800 || code > 0xDFFF);
      return valid ? String.fromCharCode(code) : m.group(0)!;
    });
    if (next == text) break;
    text = next;
  }
  return text;
}

/// YGOPRODeck schreibt einzelne Set-Namen mit HTML-Zeichen („Legendary
/// 5D&apos;s Decks“). Macht daraus in den `card_sets` einer Karte Text,
/// bevor die App die Namen speichert, zeigt oder vergleicht.
void decodeYgoSetNames(Map<String, dynamic> card) {
  final sets = card['card_sets'];
  if (sets is! List) return;
  for (final s in sets) {
    if (s is! Map) continue;
    final name = s['set_name'];
    if (name is String && name.contains('&')) s['set_name'] = decodeHtmlEntities(name);
  }
}

int editDistance(String a, String b, {int? max}) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  if (max != null && (a.length - b.length).abs() > max) return max + 1;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  var cur = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    cur[0] = i;
    var rowMin = cur[0];
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      var v = prev[j] + 1;
      if (cur[j - 1] + 1 < v) v = cur[j - 1] + 1;
      if (prev[j - 1] + cost < v) v = prev[j - 1] + cost;
      cur[j] = v;
      if (v < rowMin) rowMin = v;
    }
    if (max != null && rowMin > max) return max + 1;
    final t = prev;
    prev = cur;
    cur = t;
  }
  return prev[b.length];
}

/// Kleinster Abstand von [a] zu einem Anfang von [b], der mindestens
/// [minLength] Zeichen lang ist: wie [editDistance], nur darf von [b] das
/// Ende fehlen (ein abgeschnitten gelesener Titel). Über [max] wird früh
/// abgebrochen und [max] + 1 geliefert. Rückgabe: (Abstand, Länge des
/// Anfangs von [b]).
(int, int) prefixEditDistance(String a, String b, {required int max, int minLength = 0}) {
  if (a.isEmpty) return (0, 0);
  var prev = List<int>.generate(b.length + 1, (i) => i);
  var cur = List<int>.filled(b.length + 1, 0);
  for (var i = 1; i <= a.length; i++) {
    cur[0] = i;
    var rowMin = cur[0];
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      var v = prev[j] + 1;
      if (cur[j - 1] + 1 < v) v = cur[j - 1] + 1;
      if (prev[j - 1] + cost < v) v = prev[j - 1] + cost;
      cur[j] = v;
      if (v < rowMin) rowMin = v;
    }
    if (rowMin > max) return (max + 1, 0);
    final t = prev;
    prev = cur;
    cur = t;
  }
  var best = max + 1, at = 0;
  for (var j = minLength; j <= b.length; j++) {
    if (prev[j] < best) {
      best = prev[j];
      at = j;
    }
  }
  return (best, at);
}

/// Ähnlichkeit zweier Namen zwischen 0 und 1 nach [normName].
double nameSimilarity(String a, String b) {
  final x = normName(a), y = normName(b);
  if (x.isEmpty || y.isEmpty) return 0;
  final longest = x.length > y.length ? x.length : y.length;
  return 1 - editDistance(x, y) / longest;
}

const Set<String> _germanSmallWords = {
  'der', 'die', 'das', 'des', 'dem', 'den', 'von', 'vom', 'und', 'mit', 'im', 'in', 'aus', 'zum', 'zur', 'auf', // l10n-ok
  'am', 'an', 'für', 'zu', 'ohne', 'unter', 'über', 'bei', 'vor', 'nach', // l10n-ok
};

/// Mögliche Schreibweisen eines Titels, den die Texterkennung in
/// Großbuchstaben liefert (Yu-Gi-Oh-Titel sind in Kapitälchen gesetzt).
/// Quellen wie Yugipedia finden Namen nur in richtiger Groß- und
/// Kleinschreibung: "KETTEN DES ROTDRACHEN-ERZUNTERWELTLERS" wird zu
/// "Ketten des Rotdrachen-Erzunterweltlers".
List<String> germanTitleVariants(String read) {
  final text = read.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (text.isEmpty) return const [];
  String cap(String part) {
    final lower = part.toLowerCase();
    final i = lower.indexOf(RegExp('[a-zà-ÿ]'));
    return i < 0 ? lower : lower.substring(0, i) + lower[i].toUpperCase() + lower.substring(i + 1);
  }

  String title(bool keepSmallWordsLower) {
    final words = text.split(' ');
    return [
      for (var w = 0; w < words.length; w++)
        keepSmallWordsLower && w > 0 && _germanSmallWords.contains(words[w].toLowerCase())
            ? words[w].toLowerCase()
            : words[w].split('-').map(cap).join('-'),
    ].join(' ');
  }

  final out = <String>[];
  for (final v in [if (text != text.toUpperCase()) text, title(true), title(false)]) {
    if (!out.contains(v)) out.add(v);
  }
  return out;
}
