import 'dart:convert';

import '../core/language.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';

/// Der Wert der gewählten Karten einer geteilten Sammlung, als Zusatz hinter
/// „3 Karten gewählt“: mit dem Wort der gewählten Preisart.
String get sharedSumLabel => switch (priceBasis) {
      PriceBasis.trend => tr(', Trend zusammen ', ', Trend total '),
      PriceBasis.low => tr(', zusammen ab ', ', total from '),
    };

String sharedSumText(double value) => '$sharedSumLabel${formatEuro(value)}';

/// Eine Karte einer geteilten Sammlung: Version, Stückzahl und Zustand. Was
/// der Besitzer bezahlt hat, steht nicht darin.
class SharedEntry {
  const SharedEntry({
    required this.card,
    required this.quantity,
    this.condition = 'NM',
    this.language = 'EN',
    this.foil = false,
    this.rarity,
    this.unverified = false,
  });

  final CardCandidate card;
  final int quantity;
  final String condition;
  final String language;
  final bool foil;

  /// Seltenheit des Exemplars (Yu-Gi-Oh), wenn der Besitzer sie führt. Seit
  /// 1.24.0 in der Datei, damit sie beim Übernehmen in die eigene Bibliothek
  /// nicht verloren geht; ältere Dateien nennen sie nicht.
  final String? rarity;

  /// Die Version hat beim Besitzer noch niemand bestätigt („Version
  /// ungeprüft“). Wer die Karte übernimmt, sieht das auch.
  final bool unverified;

  SharedEntry withQuantity(int n) => SharedEntry(
        card: card,
        quantity: n,
        condition: condition,
        language: language,
        foil: foil,
        rarity: rarity,
        unverified: unverified,
      );

  /// Woran dasselbe Exemplar in zwei Ständen einer Sammlung wiederzuerkennen
  /// ist: Version, Zustand, Sprache, Foil und Seltenheit. Danach rechnet die
  /// App aus, was seit dem letzten Übernehmen dazugekommen ist.
  String get key => _key(product: true, rarity: true);

  /// Unter welchen Schlüsseln dasselbe Exemplar in einem älteren Stand
  /// gestanden haben kann: ohne Cardmarket-Produkt, ohne Seltenheit oder
  /// ohne beides. Beides kommt oft erst nach dem Scan dazu, das Produkt
  /// sogar von selbst ([ScanSession.mapMissingProducts]). Der Schlüssel ist
  /// danach ein anderer, die Karte dieselbe.
  List<String> get earlierKeys => [
        if (card.cardmarketId != null) _key(product: false, rarity: true),
        if (rarity != null) _key(product: true, rarity: false),
        if (card.cardmarketId != null && rarity != null) _key(product: false, rarity: false),
      ];

  String _key({required bool product, required bool rarity}) => [
        card.game.name,
        (product ? card.cardmarketId : null) ?? '${card.name}|${card.setName}|${card.collectorNumber ?? ''}',
        condition,
        language,
        isFoil ? 'foil' : '',
        (rarity ? this.rarity : null) ?? '',
      ].join('|');

  /// Die Karte, benannt in der Sprache des Exemplars.
  CardCandidate get shown => card.named(language);

  /// Wie in der Bibliothek: Ein Druck, den es nur als Foil gibt, ist Foil.
  bool get isFoil => foil || card.foilOnly;

  double? get unitValue => isFoil ? (card.price?.foilValue ?? card.price?.value) : card.price?.value;

  Map<String, dynamic> toJson() => {
        'card': {
          ...card.toJson(),
          // Beide Namen und der Preis, damit die Webseite suchen und zeigen kann.
          if (card.germanName != null) 'germanName': card.germanName,
          // Die Preise, wie Cardmarket sie nennt: Die Seite rechnet mit der
          // Preisart, die beim Teilen gewählt war, Deckfux beim Öffnen mit
          // der dort gewählten.
          if (card.price?.value != null || card.price?.trendFoil != null)
            'price': {
              if (card.price?.trendNormal != null) 'trend': card.price!.trendNormal,
              if (card.price?.low != null) 'low': card.price!.low,
              if (card.price?.trendFoil != null) 'trendFoil': card.price!.trendFoil,
              if (card.price?.lowFoilPrice != null) 'lowFoil': card.price!.lowFoilPrice,
            },
        },
        'quantity': quantity,
        'condition': condition,
        'language': language,
        if (isFoil) 'foil': true,
        if (rarity != null) 'rarity': rarity,
        if (unverified) 'versionOpen': true,
      };

  static SharedEntry? fromJson(Object? j) {
    if (j is! Map<String, dynamic> || j['card'] is! Map<String, dynamic>) return null;
    final quantity = (j['quantity'] as num?)?.toInt() ?? 1;
    if (quantity <= 0) return null;
    final c = j['card'] as Map<String, dynamic>;
    final p = c['price'];
    double? d(String k) => p is Map ? (p[k] as num?)?.toDouble() : null;
    final price = p is Map
        ? PriceInfo(trend: d('trend'), low: d('low'), trendFoil: d('trendFoil'), lowFoil: d('lowFoil'))
        : null;
    return SharedEntry(
      card: CardCandidate.fromJson(c, price: price).copyWith(germanName: c['germanName'] as String?),
      quantity: quantity,
      condition: j['condition'] as String? ?? 'NM',
      language: j['language'] as String? ?? 'EN',
      foil: j['foil'] == true,
      rarity: j['rarity'] is String && (j['rarity'] as String).trim().isNotEmpty ? (j['rarity'] as String).trim() : null,
      unverified: j['versionOpen'] == true,
    );
  }
}

/// Die Sammlung eines anderen, nur zum Ansehen. Sie kommt als eine Datei:
/// eine Webseite, die jeder im Browser öffnen kann, mit den Daten darin, die
/// Deckfux einlesen kann. Es gibt keinen Server; geteilt wird über WhatsApp,
/// Mail oder was das Handy anbietet.
class SharedCollection {
  const SharedCollection({this.id, required this.owner, this.part, required this.createdAt, required this.entries});

  /// Nummer in der Datenbank des Empfängers.
  final int? id;
  final String owner;

  /// Welcher Teil der Sammlung das ist, wenn nicht alles geteilt wurde:
  /// „Magic“, „Tauschordner“ oder „Magic · Tauschordner“. Null heißt: alles.
  /// So sieht der Empfänger, dass es ein Ausschnitt ist, und zwei Teile
  /// derselben Person ersetzen einander nicht.
  final String? part;
  final DateTime createdAt;
  final List<SharedEntry> entries;

  static const String format = 'deckfux-sammlung';

  /// Nummer des Formats. Nur erhöhen, wenn eine ältere App die Datei nicht
  /// mehr richtig lesen könnte: Sie weist jede höhere Nummer ab ([parse]).
  /// Ein Feld, das nur dazukommt, braucht keine neue Nummer.
  static const int version = 1;

  int get cards => entries.fold(0, (s, e) => s + e.quantity);

  factory SharedCollection.fromLibrary(String owner, Iterable<SessionEntry> library, {DateTime? now, String? part}) =>
      SharedCollection(
        owner: owner,
        part: part == null || part.trim().isEmpty ? null : part.trim(),
        createdAt: now ?? DateTime.now(),
        entries: [
          // Proxys sind keine Karten zum Tauschen oder Leihen.
          for (final e in library.where((e) => !e.proxy))
            SharedEntry(
              card: e.card,
              quantity: e.quantity,
              condition: e.condition,
              language: e.language,
              foil: e.foil,
              rarity: e.rarity,
              unverified: e.versionOpen,
            ),
        ],
      );

  Map<String, dynamic> toJson() => {
        'format': format,
        'version': version,
        'owner': owner,
        if (part != null) 'part': part,
        'createdAt': createdAt.toIso8601String(),
        'entries': [for (final e in entries) e.toJson()],
      };

  /// Liest eine geteilte Sammlung aus dem Inhalt einer Datei: der Webseite
  /// aus [toHtml] oder den Daten allein. Wirft [FormatException], wenn die
  /// Datei keine geteilte Sammlung ist.
  static SharedCollection parse(String text, {int? id}) {
    var json = text.trim();
    if (!json.startsWith('{')) {
      final start = json.indexOf(_dataOpen);
      final end = start < 0 ? -1 : json.indexOf('</script>', start);
      if (start < 0 || end < 0) {
        throw FormatException(tr('Das ist keine geteilte Deckfux-Sammlung.', 'This is not a shared Deckfux collection.'));
      }
      json = json.substring(start + _dataOpen.length, end);
    }
    final Object? data;
    try {
      data = jsonDecode(json);
    } catch (_) {
      throw FormatException(tr('Die Datei ist beschädigt.', 'The file is damaged.'));
    }
    if (data is! Map<String, dynamic> || data['format'] != format) {
      throw FormatException(tr('Das ist keine geteilte Deckfux-Sammlung.', 'This is not a shared Deckfux collection.'));
    }
    // Eine Datei aus einem späteren Format läse diese App falsch oder nur
    // halb. Das muss sie heute schon merken: Nachträglich lernt es keine App,
    // die schon installiert ist.
    final v = data['version'];
    if (v is num && v > version) {
      throw FormatException(tr(
        'Die Datei stammt aus einer neueren Deckfux-Version. Aktualisiere die App.',
        'This file comes from a newer Deckfux version. Update the app.',
      ));
    }
    try {
      final entries = [
        for (final e in (data['entries'] as List?) ?? const []) ?SharedEntry.fromJson(e),
      ];
      return SharedCollection(
        id: id,
        owner: (data['owner'] as String?)?.trim().isNotEmpty == true
            ? (data['owner'] as String).trim()
            : tr('Unbekannt', 'Unknown'),
        part: partOf(data),
        createdAt: DateTime.tryParse(data['createdAt'] as String? ?? '') ?? DateTime.now(),
        entries: entries,
      );
    } catch (_) {
      // Ein Feld von anderer Art als erwartet: kein Dart-Fehler als Meldung.
      throw FormatException(tr('Die Datei ist beschädigt.', 'The file is damaged.'));
    }
  }

  /// Der Teil aus den Daten einer Datei, null für die ganze Sammlung.
  static String? partOf(Map<String, dynamic> data) {
    final part = data['part'];
    return part is String && part.trim().isNotEmpty ? part.trim() : null;
  }

  static const String _dataOpen = '<script id="deckfux-daten" type="application/json">';

  /// Dateiname ohne Zeichen, die ein Dateisystem stören. Ein Teil der
  /// Sammlung steht mit im Namen, damit zwei Dateien nicht gleich heißen.
  String get fileName {
    String clean(String t) => t.replaceAll(RegExp(r'[^A-Za-z0-9ÄÖÜäöüß_-]+'), '-').replaceAll(RegExp('-+'), '-').replaceAll(RegExp(r'^-|-$'), ''); // l10n-ok
    final who = clean(owner);
    final what = clean(part ?? '');
    final tail = [who.isEmpty ? tr('geteilt', 'shared') : who, if (what.isNotEmpty) what].join('-');
    return tr('Deckfux-Sammlung-$tail.html', 'Deckfux-collection-$tail.html');
  }

  /// Die Webseite: Suche, Filter nach Spiel, Karten auswählen und als Liste
  /// kopieren. Die Texte der Seite folgen der Sprache der App beim Erzeugen;
  /// die Daten darin sind in jeder Sprache gleich.
  ///
  /// [thumbs] sind kleine Bilder der Karten (JPEG als Base64, je Bildadresse),
  /// siehe `ShareThumbs`. Sie stehen in der Datei selbst: Die Dateivorschau
  /// von iPhone und Android lädt nichts aus dem Netz und führt keine Skripte
  /// aus, eingebettete Bilder zeigt sie. Ohne [thumbs] verweist die Seite auf
  /// die Bildadresse; das sieht nur, wer sie in einem Browser öffnet. Ein
  /// Tippen auf das Bild öffnet es groß, aus dem Netz.
  String toHtml({Map<String, String> thumbs = const {}}) {
    // "</" im Text würde den Skriptblock beenden; als "<\/" ist es gültiges JSON.
    final data = jsonEncode(toJson()).replaceAll('</', r'<\/');
    final day = formatDate(createdAt);
    // Texte für das Skript der Seite.
    final texts = jsonEncode({
      'en': appLanguage == AppLanguage.en,
      'vorhanden': tr('× vorhanden', '× available'),
      'weniger': tr('Eine weniger', 'One fewer'),
      'mehr': tr('Eine mehr', 'One more'),
      'eineGewaehlt': tr(' Karte gewählt', ' card selected'),
      'mehrereGewaehlt': tr(' Karten gewählt', ' cards selected'),
      'trend': sharedSumLabel,
      // Die Seite rechnet mit dem niedrigsten Preis, wenn er gewählt ist.
      'ab': priceBasis == PriceBasis.low,
      'tipp': tr('Tippe auf + bei den Karten, die du brauchst.', 'Tap + on the cards you need.'),
      'kopiertAn': tr('Liste kopiert. Schick sie an {name}.', 'List copied. Send it to {name}.'),
      'kopiert': tr('Liste kopiert.', 'List copied.'),
      'fehler': tr('Kopieren ging nicht.', 'Could not copy.'),
    }).replaceAll('</', r'<\/');
    // Der Filter nach Spiel kommt ohne Skript aus: versteckte Auswahlknöpfe,
    // den Rest macht das Stylesheet. Bei nur einem Spiel gibt es nichts zu wählen.
    final games = [
      for (final g in Game.values)
        if (entries.any((e) => e.card.game == g)) g,
    ];
    final choice = StringBuffer();
    final chips = StringBuffer();
    if (games.length > 1) {
      choice.write('<input class="wahl" type="radio" name="spiel" id="g-jedes" checked>');
      chips.write('<div class="chips"><label class="chip" for="g-jedes">${_escape(tr('Alle', 'All'))}</label>');
      for (final g in games) {
        choice.write('<input class="wahl" type="radio" name="spiel" id="g-${g.name}">');
        chips.write('<label class="chip" for="g-${g.name}">${_escape(g.label)}</label>');
      }
      chips.write('</div>');
    }
    final values = <String, String>{
      'SPRACHE': appLanguage.name,
      'ANSEHEN': _escape(tr('nur zum Ansehen', 'view only')),
      'SUCHE': _escape(tr('Name suchen, deutsch oder englisch', 'Search name, German or English')),
      'TIPP': _escape(tr('Tippe auf + bei den Karten, die du brauchst.', 'Tap + on the cards you need.')),
      'KOPIEREN': _escape(tr('Auswahl kopieren', 'Copy selection')),
      'KEINE': _escape(tr('Keine Karte gefunden.', 'No cards found.')),
      'OHNE': _escape(tr(
        'Vorschau ohne Suche. Im Browser oder in der App Deckfux (über „Teilen“) kannst du suchen und Karten auswählen.',
        'Preview without search. In a browser or in the Deckfux app (via Share) you can search and select cards.',
      )),
      'SCHLIESSEN': _escape(tr('Bild schließen', 'Close image')),
      'TEXTE': texts,
      'TITEL': _escape(tr('Sammlung von $owner', "$owner's collection")),
      'TEIL': part == null ? '' : '<div class="teil">${_escape(part!)}</div>',
      'STAND': _escape(tr(
        'Stand $day · $cards ${cards == 1 ? 'Karte' : 'Karten'}',
        'As of $day · ${cards == 1 ? '1 card' : '$cards cards'}',
      )),
      'WAHL': choice.toString(),
      'CHIPS': chips.toString(),
      'LISTE': _staticList(thumbs),
      'DATEN': data,
    };
    // In einem Durchgang: Was der Nutzer geschrieben hat (Name, Ordner), wird
    // eingesetzt und danach nicht noch einmal nach Platzhaltern durchsucht.
    return _template.replaceAllMapped(RegExp(r'\{\{([A-Z]+)\}\}'), (m) => values[m[1]] ?? '');
  }

  /// Die Liste steht fest in der Seite: So ist sie auch dort zu sehen, wo
  /// keine Skripte laufen (Dateivorschau von iPhone und Android). Mit Skript
  /// kommen Suche und Auswahl dazu; die Zeilen bleiben dieselben. Jede Zeile
  /// trägt die Stelle ihres Eintrags in den Daten und ihr Spiel.
  String _staticList(Map<String, String> thumbs) {
    final sorted = entries.indexed.toList()
      ..sort((a, b) => a.$2.shown.displayName.toLowerCase().compareTo(b.$2.shown.displayName.toLowerCase()));
    final large = _escape(tr('Bild groß zeigen', 'Show large image'));
    final out = StringBuffer();
    for (final (i, e) in sorted) {
      final c = e.shown;
      final url = c.imageUrl;
      final String img;
      if (url == null) {
        img = '<div class="platzhalter"></div>';
      } else {
        final thumb = thumbs[url];
        final src = thumb == null ? _escape(url) : 'data:image/jpeg;base64,$thumb';
        img = '<a class="bild" href="${_escape(largeImageUrl(url))}" target="_blank" rel="noopener" '
            'aria-label="$large"><img loading="lazy" alt="" src="$src"></a>';
      }
      final set = [
        c.setName,
        ?c.setCode,
        if ((c.collectorNumber ?? '').isNotEmpty) tr('Nr. ${c.collectorNumber}', 'No. ${c.collectorNumber}'),
      ].where((t) => t.isNotEmpty).join(' · ');
      final facts = [
        tr('${e.quantity}× vorhanden', '${e.quantity}× available'),
        ?e.rarity,
        e.condition,
        e.language,
        if (e.isFoil) 'Foil',
        if (e.unitValue != null) formatEuro(e.unitValue),
        // Wie in der App: Wer ohne sie nach der Karte fragt, soll wissen,
        // dass den Druck noch niemand bestätigt hat.
        if (e.unverified) tr('Version ungeprüft', 'Version unverified'),
      ].join(' · ');
      out.write('<div class="karte" data-i="$i" data-g="${c.game.name}">$img'
          '<div class="info"><div class="name">${_escape(c.displayName)}</div>');
      if (c.otherName != null) out.write('<div class="klein">${_escape(c.otherName!)}</div>');
      out.write('<div class="klein">${_escape(set)}</div><div class="klein">${_escape(facts)}</div></div></div>\n');
    }
    return out.toString();
  }

  /// Adresse des großen Bilds zu einer kleinen Bildadresse der App: bei
  /// Scryfall „large“ statt „small“, bei YGOPRODeck das volle Bild. Jede
  /// andere Adresse bleibt, wie sie ist.
  static String largeImageUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    if (uri.host == 'cards.scryfall.io' && uri.path.startsWith('/small/')) {
      return uri.replace(path: uri.path.replaceFirst('/small/', '/large/')).toString();
    }
    if (uri.host == 'images.ygoprodeck.com' && uri.path.contains('/cards_small/')) {
      return uri.replace(path: uri.path.replaceFirst('/cards_small/', '/cards/')).toString();
    }
    return url;
  }

  static String _escape(String s) =>
      s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');
}

/// Text für eine Auswahl aus einer geteilten Sammlung, eine Karte pro Zeile:
/// „2 Lightning Bolt (Magic 2010)“. So nimmt ihn auch Cardmarket.
String selectionText(Iterable<(SharedEntry, int)> picked) => [
      for (final (e, n) in picked)
        if (n > 0) '$n ${e.card.name}${e.card.setName.isEmpty ? '' : ' (${e.card.setName})'}',
    ].join('\n');

String gameLabelOf(SharedEntry e) => e.card.game.label;

// Alle sichtbaren Texte kommen über Platzhalter ({{…}}) und das Objekt
// texte aus [SharedCollection.toHtml], in der Sprache beim Erzeugen.
//
// Die Seite ist ohne Skript vollständig: Liste mit Bildern, Filter nach
// Spiel (Auswahlknöpfe und Stylesheet), Bild groß über einen Link. Mit
// Skript kommen Suche, Auswahl mit Kopieren und das große Bild auf der
// Seite dazu: erst das kleine vergrößert, dann das aus dem Netz, sobald es
// da ist. Im Text der Vorlage selbst steht nichts Deutsches (auch kein
// Kommentar), die Seite gibt es auch auf Englisch.
const String _template = r'''<!doctype html>
<html lang="{{SPRACHE}}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<meta name="format-detection" content="telephone=no">
<title>{{TITEL}}</title>
<style>
:root{--grund:#F6F3EA;--flaeche:#FFFFFF;--text:#17201D;--leise:#4E5A55;--linie:#CFCBBD;--gruen:#0E5A49;--gruen-hell:#C4EBDD;--gruen-text:#FFFFFF}
@media (prefers-color-scheme: dark){:root{--grund:#0F1614;--flaeche:#18211E;--text:#EDE9DF;--leise:#A9B5AF;--linie:#2F3B36;--gruen:#6FE3C1;--gruen-hell:#14493D;--gruen-text:#00382B}}
*{box-sizing:border-box}
[hidden]{display:none!important}
body{margin:0;background:var(--grund);color:var(--text);font:16px/1.4 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}
header{position:sticky;top:0;z-index:2;background:var(--grund);padding:16px 16px 12px;border-bottom:1px solid var(--linie)}
h1{margin:0;font:700 24px/1.2 "Zilla Slab",Georgia,serif}
.teil{font-weight:600;margin-top:2px}
.stand{color:var(--leise);font-size:14px;margin-top:2px}
.starr{color:var(--leise);font-size:13px;margin-top:6px}
html.js .starr,html:not(.js) .skript{display:none}
input[type=search]{width:100%;margin-top:12px;padding:10px 12px;border:1px solid var(--linie);border-radius:12px;background:var(--flaeche);color:var(--text);font-size:16px}
.wahl{position:fixed;top:0;left:0;opacity:0;pointer-events:none}
.chips{display:flex;gap:8px;margin-top:10px;overflow-x:auto}
.chip{border:1px solid var(--linie);color:var(--text);border-radius:8px;padding:6px 12px;font-size:14px;white-space:nowrap;cursor:pointer}
#g-jedes:checked~header label[for=g-jedes],#g-magic:checked~header label[for=g-magic],#g-yugioh:checked~header label[for=g-yugioh]{background:var(--gruen-hell);border-color:var(--gruen-hell);font-weight:600}
#g-magic:checked~main .karte:not([data-g=magic]),#g-yugioh:checked~main .karte:not([data-g=yugioh]){display:none}
main{padding:8px 16px 120px;max-width:760px;margin:0 auto}
html:not(.js) main{padding-bottom:24px}
.karte{display:flex;gap:12px;align-items:center;background:var(--flaeche);border-radius:12px;padding:8px;margin:8px 0;border:1px solid var(--linie)}
.karte.weg{display:none}
.karte.gewaehlt{border-color:var(--gruen);box-shadow:inset 0 0 0 1px var(--gruen)}
.bild{flex:none;display:block;line-height:0}
.karte img,.karte .platzhalter{display:block;width:56px;height:78px;border-radius:3px;object-fit:cover;flex:none;background:var(--linie)}
.info{flex:1;min-width:0}
.name{font-weight:600;overflow:hidden;text-overflow:ellipsis}
.klein{color:var(--leise);font-size:13px}
.zahl{display:flex;align-items:center;gap:4px;flex:none}
.zahl button{width:36px;height:36px;border-radius:18px;border:1px solid var(--linie);background:transparent;color:var(--text);font-size:20px;line-height:1}
.zahl span{min-width:22px;text-align:center;font-weight:600}
.nichts{color:var(--leise);text-align:center;padding:32px 0}
footer{position:fixed;left:0;right:0;bottom:0;background:var(--flaeche);border-top:1px solid var(--linie);padding:12px 16px calc(12px + env(safe-area-inset-bottom));display:flex;gap:12px;align-items:center}
footer .summe{flex:1;font-size:14px;color:var(--leise)}
footer button{border:0;border-radius:12px;padding:12px 16px;font-size:16px;font-weight:600;background:var(--gruen);color:var(--gruen-text)}
footer button:disabled{opacity:.4}
.hinweis{position:fixed;left:50%;bottom:88px;transform:translateX(-50%);background:var(--text);color:var(--grund);padding:10px 14px;border-radius:12px;font-size:14px;display:none}
.gross{position:fixed;top:0;right:0;bottom:0;left:0;z-index:5;display:flex;align-items:center;justify-content:center;padding:24px;background:rgba(0,0,0,.82);border:0;width:100%;cursor:zoom-out}
.gross img{width:420px;max-width:100%;max-height:100%;object-fit:contain;border-radius:14px}
</style>
</head>
<body>
{{WAHL}}
<header>
<h1>{{TITEL}}</h1>
{{TEIL}}
<div class="stand">{{STAND}} · {{ANSEHEN}}</div>
<div class="starr">{{OHNE}}</div>
<input type="search" id="suche" class="skript" placeholder="{{SUCHE}}" autocomplete="off">
{{CHIPS}}
</header>
<main id="liste">{{LISTE}}<div class="nichts" id="nichts" hidden>{{KEINE}}</div></main>
<footer class="skript"><div class="summe" id="summe">{{TIPP}}</div><button id="kopieren" disabled>{{KOPIEREN}}</button></footer>
<div class="hinweis" id="hinweis"></div>
<button class="gross" id="gross" aria-label="{{SCHLIESSEN}}" hidden><img alt=""></button>
<script id="deckfux-daten" type="application/json">{{DATEN}}</script>
<script>
(function(){
var d=document;d.documentElement.classList.add('js');
var texte={{TEXTE}};
var daten=JSON.parse(d.getElementById('deckfux-daten').textContent);
var liste=d.getElementById('liste'),suche=d.getElementById('suche'),nichts=d.getElementById('nichts'),gross=d.getElementById('gross');
var karten=[],wahl={};
function euro(v){if(v==null)return'';var s=v.toFixed(2);return texte.en?'€'+s:s.replace('.',',')+' €';}
function preis(e){var p=e.card.price||{};var n=p.trend,f=p.trendFoil;if(texte.ab){if(p.low>0&&!(n==null&&f>0))n=p.low;if(p.lowFoil>0)f=p.lowFoil;}var v=e.foil?(f!=null?f:n):n;return v==null?null:v;}
function knopf(t,l){var b=d.createElement('button');b.type='button';b.textContent=t;b.setAttribute('aria-label',l);return b;}
function summe(){
 var stueck=0,wert=0;karten.forEach(function(k){var n=wahl[k.i]||0;if(!n)return;stueck+=n;var p=preis(k.e);if(p)wert+=p*n;});
 d.getElementById('summe').textContent=stueck?(stueck+(stueck===1?texte.eineGewaehlt:texte.mehrereGewaehlt)+(wert?texte.trend+euro(wert):'')):texte.tipp;
 d.getElementById('kopieren').disabled=!stueck;
}
function setze(k,n){
 n=Math.max(0,Math.min(n,k.e.quantity));
 if(n)wahl[k.i]=n;else delete wahl[k.i];
 k.minus.hidden=k.anzeige.hidden=!n;k.anzeige.textContent=n||'';
 if(n)k.z.classList.add('gewaehlt');else k.z.classList.remove('gewaehlt');
 summe();
}
Array.prototype.forEach.call(liste.querySelectorAll('.karte'),function(z){
 var i=parseInt(z.getAttribute('data-i'),10),e=daten.entries[i];if(!e)return;
 var c=e.card,de=c.printedName||c.germanName||'';
 var k={i:i,z:z,e:e,suche:((c.name||'')+' '+de+' '+(c.setName||'')+' '+(c.setCode||'')).toLowerCase()};
 var zahl=d.createElement('div');zahl.className='zahl';
 k.minus=knopf('−',texte.weniger);k.anzeige=d.createElement('span');k.plus=knopf('+',texte.mehr);
 k.minus.hidden=k.anzeige.hidden=true;
 k.minus.onclick=function(){setze(k,(wahl[i]||0)-1);};
 k.plus.onclick=function(){setze(k,(wahl[i]||0)+1);};
 zahl.appendChild(k.minus);zahl.appendChild(k.anzeige);zahl.appendChild(k.plus);z.appendChild(zahl);
 karten.push(k);
});
function spiel(){var w=d.querySelector('.wahl:checked');return w&&w.id!=='g-jedes'?w.id.slice(2):null;}
function filtern(){
 var q=suche.value.trim().toLowerCase(),g=spiel(),n=0;
 karten.forEach(function(k){var ok=!q||k.suche.indexOf(q)>=0;if(ok)k.z.classList.remove('weg');else k.z.classList.add('weg');if(ok&&(!g||k.e.card.game===g))n++;});
 nichts.hidden=n>0;
}
suche.oninput=filtern;
Array.prototype.forEach.call(d.querySelectorAll('.wahl'),function(w){w.onchange=filtern;});
liste.addEventListener('click',function(ev){
 var a=ev.target;while(a&&a!==liste&&!(a.tagName==='A'&&a.className==='bild'))a=a.parentNode;
 if(!a||a===liste)return;
 ev.preventDefault();
 var klein=a.querySelector('img'),bild=gross.querySelector('img'),url=a.href;
 bild.src=klein?klein.src:url;gross.setAttribute('data-url',url);gross.hidden=false;
 var voll=new Image();voll.onload=function(){if(!gross.hidden&&gross.getAttribute('data-url')===url)bild.src=url;};voll.src=url;
});
gross.onclick=function(){gross.hidden=true;};
d.addEventListener('keydown',function(ev){if(ev.key==='Escape')gross.hidden=true;});
function text(){return karten.filter(function(k){return wahl[k.i];}).map(function(k){var c=k.e.card;return wahl[k.i]+' '+c.name+(c.setName?' ('+c.setName+')':'');}).join('\n');}
function hinweis(t){var h=d.getElementById('hinweis');h.textContent=t;h.style.display='block';setTimeout(function(){h.style.display='none';},2500);}
function ersatz(t){var f=d.createElement('textarea');f.value=t;d.body.appendChild(f);f.select();try{d.execCommand('copy');hinweis(texte.kopiert);}catch(e){hinweis(texte.fehler);}d.body.removeChild(f);}
d.getElementById('kopieren').onclick=function(){
 var t=text();
 if(navigator.clipboard&&navigator.clipboard.writeText){navigator.clipboard.writeText(t).then(function(){hinweis(texte.kopiertAn.split('{name}').join(daten.owner));},function(){ersatz(t);});}else{ersatz(t);}
};
summe();filtern();
})();
</script>
</body>
</html>
''';
