import 'dart:convert';

import '../core/language.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';

/// Eine Karte einer geteilten Sammlung: Version, Stückzahl und Zustand. Was
/// der Besitzer bezahlt hat, steht nicht darin.
class SharedEntry {
  const SharedEntry({
    required this.card,
    required this.quantity,
    this.condition = 'NM',
    this.language = 'EN',
    this.foil = false,
  });

  final CardCandidate card;
  final int quantity;
  final String condition;
  final String language;
  final bool foil;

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
          if (card.price?.value != null || card.price?.trendFoil != null)
            'price': {
              if (card.price?.normalValue != null) 'trend': card.price!.normalValue,
              if (card.price?.low != null) 'low': card.price!.low,
              if (card.price?.trendFoil != null) 'trendFoil': card.price!.trendFoil,
            },
        },
        'quantity': quantity,
        'condition': condition,
        'language': language,
        if (isFoil) 'foil': true,
      };

  static SharedEntry? fromJson(Object? j) {
    if (j is! Map<String, dynamic> || j['card'] is! Map<String, dynamic>) return null;
    final quantity = (j['quantity'] as num?)?.toInt() ?? 1;
    if (quantity <= 0) return null;
    final c = j['card'] as Map<String, dynamic>;
    final p = c['price'];
    double? d(String k) => p is Map ? (p[k] as num?)?.toDouble() : null;
    final price = p is Map ? PriceInfo(trend: d('trend'), low: d('low'), trendFoil: d('trendFoil')) : null;
    return SharedEntry(
      card: CardCandidate.fromJson(c, price: price).copyWith(germanName: c['germanName'] as String?),
      quantity: quantity,
      condition: j['condition'] as String? ?? 'NM',
      language: j['language'] as String? ?? 'EN',
      foil: j['foil'] == true,
    );
  }
}

/// Die Sammlung eines anderen, nur zum Ansehen. Sie kommt als eine Datei:
/// eine Webseite, die jeder im Browser öffnen kann, mit den Daten darin, die
/// Deckfux einlesen kann. Es gibt keinen Server; geteilt wird über WhatsApp,
/// Mail oder was das Handy anbietet.
class SharedCollection {
  const SharedCollection({this.id, required this.owner, required this.createdAt, required this.entries});

  /// Nummer in der Datenbank des Empfängers.
  final int? id;
  final String owner;
  final DateTime createdAt;
  final List<SharedEntry> entries;

  static const String format = 'deckfux-sammlung';

  int get cards => entries.fold(0, (s, e) => s + e.quantity);

  factory SharedCollection.fromLibrary(String owner, Iterable<SessionEntry> library, {DateTime? now}) =>
      SharedCollection(
        owner: owner,
        createdAt: now ?? DateTime.now(),
        entries: [
          // Proxys sind keine Karten zum Tauschen oder Leihen.
          for (final e in library.where((e) => !e.proxy))
            SharedEntry(card: e.card, quantity: e.quantity, condition: e.condition, language: e.language, foil: e.foil),
        ],
      );

  Map<String, dynamic> toJson() => {
        'format': format,
        'version': 1,
        'owner': owner,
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
    final entries = [
      for (final e in (data['entries'] as List?) ?? const []) ?SharedEntry.fromJson(e),
    ];
    return SharedCollection(
      id: id,
      owner: (data['owner'] as String?)?.trim().isNotEmpty == true
          ? (data['owner'] as String).trim()
          : tr('Unbekannt', 'Unknown'),
      createdAt: DateTime.tryParse(data['createdAt'] as String? ?? '') ?? DateTime.now(),
      entries: entries,
    );
  }

  static const String _dataOpen = '<script id="deckfux-daten" type="application/json">';

  /// Dateiname ohne Zeichen, die ein Dateisystem stören.
  String get fileName {
    final who = owner.replaceAll(RegExp(r'[^A-Za-z0-9ÄÖÜäöüß_-]+'), '-').replaceAll(RegExp('-+'), '-'); // l10n-ok
    return tr(
      'Deckfux-Sammlung-${who.isEmpty ? 'geteilt' : who}.html',
      'Deckfux-collection-${who.isEmpty ? 'shared' : who}.html',
    );
  }

  /// Die Webseite: Suche, Filter nach Spiel, Karten auswählen und als Liste
  /// kopieren. Alles steht in der Datei, nur die Kartenbilder lädt der
  /// Browser aus dem Netz. Die Texte der Seite folgen der Sprache der App
  /// beim Erzeugen; die Daten darin sind in jeder Sprache gleich.
  String toHtml() {
    // "</" im Text würde den Skriptblock beenden; als "<\/" ist es gültiges JSON.
    final data = jsonEncode(toJson()).replaceAll('</', r'<\/');
    final day = formatDate(createdAt);
    // Texte für das Skript der Seite.
    final texts = jsonEncode({
      'en': appLanguage == AppLanguage.en,
      'sprache': appLanguage.name,
      'alleSpiele': tr('Alle', 'All'),
      'keinTreffer': tr('Keine Karte gefunden.', 'No cards found.'),
      'nr': tr('Nr. ', 'No. '),
      'vorhanden': tr('× vorhanden', '× available'),
      'weniger': tr('Eine weniger', 'One fewer'),
      'mehr': tr('Eine mehr', 'One more'),
      'eineGewaehlt': tr(' Karte gewählt', ' card selected'),
      'mehrereGewaehlt': tr(' Karten gewählt', ' cards selected'),
      'trend': tr(', Trend zusammen ', ', Trend total '),
      'tipp': tr('Tippe auf + bei den Karten, die du brauchst.', 'Tap + on the cards you need.'),
      'kopiertAn': tr('Liste kopiert. Schick sie an {name}.', 'List copied. Send it to {name}.'),
      'kopiert': tr('Liste kopiert.', 'List copied.'),
      'fehler': tr('Kopieren ging nicht.', 'Could not copy.'),
    }).replaceAll('</', r'<\/');
    // Feste Texte zuerst, dann was vom Nutzer kommt.
    return _template
        .replaceAll('{{SPRACHE}}', appLanguage.name)
        .replaceAll('{{ANSEHEN}}', _escape(tr('nur zum Ansehen', 'view only')))
        .replaceAll('{{SUCHE}}', _escape(tr('Name suchen, deutsch oder englisch', 'Search name, German or English')))
        .replaceAll('{{TIPP}}', _escape(tr('Tippe auf + bei den Karten, die du brauchst.', 'Tap + on the cards you need.')))
        .replaceAll('{{KOPIEREN}}', _escape(tr('Auswahl kopieren', 'Copy selection')))
        .replaceAll('{{TEXTE}}', texts)
        .replaceAll('{{TITEL}}', _escape(tr('Sammlung von $owner', "$owner's collection")))
        .replaceAll(
          '{{STAND}}',
          _escape(tr(
            'Stand $day · $cards ${cards == 1 ? 'Karte' : 'Karten'}',
            'As of $day · ${cards == 1 ? '1 card' : '$cards cards'}',
          )),
        )
        .replaceAll('{{LISTE}}', _staticList())
        .replaceAll('{{DATEN}}', data);
  }

  /// Die Liste fest in der Seite: So ist sie auch dort zu sehen, wo die
  /// Vorschau keine Skripte ausführt (etwa die Dateivorschau auf dem iPhone).
  /// Mit Skript ersetzt die Seite sie durch die Liste mit Suche und Auswahl.
  String _staticList() {
    final sorted = [...entries]
      ..sort((a, b) => a.shown.displayName.toLowerCase().compareTo(b.shown.displayName.toLowerCase()));
    final out = StringBuffer();
    for (final e in sorted) {
      final c = e.shown;
      final img =
          c.imageUrl == null ? '<div class="platzhalter"></div>' : '<img loading="lazy" alt="" src="${_escape(c.imageUrl!)}">';
      final set = [c.setName, ?c.setCode].where((t) => t.isNotEmpty).join(' · ');
      final facts = [
        tr('${e.quantity}× vorhanden', '${e.quantity}× available'),
        e.condition,
        e.language,
        if (e.isFoil) 'Foil',
        if (e.unitValue != null) formatEuro(e.unitValue),
      ].join(' · ');
      out.write('<div class="karte">$img<div class="info"><div class="name">${_escape(c.displayName)}</div>');
      if (c.otherName != null) out.write('<div class="klein">${_escape(c.otherName!)}</div>');
      out.write('<div class="klein">${_escape(set)}</div><div class="klein">${_escape(facts)}</div></div></div>\n');
    }
    return out.toString();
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
const String _template = r'''<!doctype html>
<html lang="{{SPRACHE}}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{{TITEL}}</title>
<style>
:root{--grund:#F6F3EA;--flaeche:#FFFFFF;--text:#17201D;--leise:#4E5A55;--linie:#CFCBBD;--gruen:#0E5A49;--gruen-hell:#C4EBDD;--gruen-text:#FFFFFF}
@media (prefers-color-scheme: dark){:root{--grund:#0F1614;--flaeche:#18211E;--text:#EDE9DF;--leise:#A9B5AF;--linie:#2F3B36;--gruen:#6FE3C1;--gruen-hell:#14493D;--gruen-text:#00382B}}
*{box-sizing:border-box}
body{margin:0;background:var(--grund);color:var(--text);font:16px/1.4 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}
header{position:sticky;top:0;z-index:2;background:var(--grund);padding:16px 16px 8px;border-bottom:1px solid var(--linie)}
h1{margin:0;font:700 24px/1.2 "Zilla Slab",Georgia,serif}
.stand{color:var(--leise);font-size:14px;margin:2px 0 12px}
input[type=search]{width:100%;padding:10px 12px;border:1px solid var(--linie);border-radius:12px;background:var(--flaeche);color:var(--text);font-size:16px}
.chips{display:flex;gap:8px;margin-top:10px;overflow-x:auto}
.chip{border:1px solid var(--linie);background:transparent;color:var(--text);border-radius:8px;padding:6px 12px;font-size:14px;white-space:nowrap}
.chip[aria-pressed=true]{background:var(--gruen-hell);border-color:var(--gruen-hell);font-weight:600}
main{padding:8px 16px 120px;max-width:760px;margin:0 auto}
.karte{display:flex;gap:12px;align-items:center;background:var(--flaeche);border-radius:12px;padding:8px;margin:8px 0;border:1px solid var(--linie)}
.karte.gewaehlt{border-color:var(--gruen);box-shadow:inset 0 0 0 1px var(--gruen)}
.karte img,.karte .platzhalter{width:48px;height:67px;border-radius:3px;object-fit:cover;flex:none;background:var(--linie)}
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
html:not(.js) .skript{display:none}
.hinweis{position:fixed;left:50%;bottom:88px;transform:translateX(-50%);background:var(--text);color:var(--grund);padding:10px 14px;border-radius:12px;font-size:14px;display:none}
</style>
</head>
<body>
<header>
<h1>{{TITEL}}</h1>
<div class="stand">{{STAND}} · {{ANSEHEN}}</div>
<input type="search" id="suche" class="skript" placeholder="{{SUCHE}}" autocomplete="off">
<div class="chips skript" id="spiele"></div>
</header>
<main id="liste">{{LISTE}}</main>
<footer class="skript"><div class="summe" id="summe">{{TIPP}}</div><button id="kopieren" disabled>{{KOPIEREN}}</button></footer>
<div class="hinweis" id="hinweis"></div>
<script id="deckfux-daten" type="application/json">{{DATEN}}</script>
<script>
(function(){
document.documentElement.classList.add('js');
var texte={{TEXTE}};
var daten=JSON.parse(document.getElementById('deckfux-daten').textContent);
var spielName={magic:'Magic',yugioh:'Yu-Gi-Oh'};
var karten=daten.entries.map(function(e,i){var c=e.card;var de=c.printedName||c.germanName||'';return{i:i,e:e,c:c,de:de,
 suche:((c.name||'')+' '+de+' '+(c.setName||'')+' '+(c.setCode||'')).toLowerCase()};});
var wahl={},spiel=null;
function euro(v){if(v==null)return'';var s=v.toFixed(2);return texte.en?'€'+s:s.replace('.',',')+' €';}
function preis(e){var p=e.card.price||{};var v=e.foil?(p.trendFoil!=null?p.trendFoil:p.trend):p.trend;return v==null?null:v;}
var spiele={};karten.forEach(function(k){spiele[k.c.game]=true;});
var chips=document.getElementById('spiele');
function chip(wert,text){var b=document.createElement('button');b.className='chip';b.textContent=text;b.onclick=function(){spiel=wert;zeigen();};b.dataset.wert=wert||'';chips.appendChild(b);}
chip(null,texte.alleSpiele);Object.keys(spiele).forEach(function(g){chip(g,spielName[g]||g);});
if(Object.keys(spiele).length<2)chips.style.display='none';
function zeigen(){
 var q=document.getElementById('suche').value.trim().toLowerCase();
 Array.prototype.forEach.call(chips.children,function(b){b.setAttribute('aria-pressed',String((b.dataset.wert||null)===spiel));});
 var liste=document.getElementById('liste');liste.innerHTML='';
 var treffer=karten.filter(function(k){return(!spiel||k.c.game===spiel)&&(!q||k.suche.indexOf(q)>=0);});
 function titelVon(k){return(k.e.language==='DE'&&k.de)?k.de:k.c.name;}
 treffer.sort(function(a,b){return titelVon(a).localeCompare(titelVon(b),texte.sprache);});
 if(!treffer.length){var d=document.createElement('div');d.className='nichts';d.textContent=texte.keinTreffer;liste.appendChild(d);}
 treffer.forEach(function(k){
  var n=wahl[k.i]||0,e=k.e,c=k.c;
  var div=document.createElement('div');div.className='karte'+(n?' gewaehlt':'');
  var bild;if(c.imageUrl){bild=document.createElement('img');bild.loading='lazy';bild.src=c.imageUrl;bild.alt='';bild.onerror=function(){this.removeAttribute('src');this.className='platzhalter';};}else{bild=document.createElement('div');bild.className='platzhalter';}
  div.appendChild(bild);
  var info=document.createElement('div');info.className='info';
  var titel=document.createElement('div');titel.className='name';titel.textContent=(e.language==='DE'&&k.de)?k.de:c.name;info.appendChild(titel);
  var anders=(e.language==='DE'&&k.de)?c.name:k.de;
  if(anders&&anders!==titel.textContent){var a=document.createElement('div');a.className='klein';a.textContent=anders;info.appendChild(a);}
  var zeile=[c.setName,c.setCode,c.collectorNumber?(texte.nr+c.collectorNumber):null].filter(Boolean).join(' · ');
  var z=document.createElement('div');z.className='klein';z.textContent=zeile;info.appendChild(z);
  var z2=document.createElement('div');z2.className='klein';
  z2.textContent=[e.quantity+texte.vorhanden,e.condition,e.language,e.foil?'Foil':null,euro(preis(e))].filter(Boolean).join(' · ');info.appendChild(z2);
  div.appendChild(info);
  var zahl=document.createElement('div');zahl.className='zahl';
  var minus=document.createElement('button');minus.textContent='−';minus.setAttribute('aria-label',texte.weniger);
  var anzeige=document.createElement('span');anzeige.textContent=n||'';
  var plus=document.createElement('button');plus.textContent='+';plus.setAttribute('aria-label',texte.mehr);
  minus.onclick=function(){if(wahl[k.i]){wahl[k.i]--;if(!wahl[k.i])delete wahl[k.i];zeigen();}};
  plus.onclick=function(){var m=wahl[k.i]||0;if(m<e.quantity){wahl[k.i]=m+1;zeigen();}};
  if(n)zahl.appendChild(minus);if(n)zahl.appendChild(anzeige);zahl.appendChild(plus);
  div.appendChild(zahl);liste.appendChild(div);
 });
 var stueck=0,wert=0;Object.keys(wahl).forEach(function(i){stueck+=wahl[i];var p=preis(karten[i].e);if(p)wert+=p*wahl[i];});
 document.getElementById('summe').textContent=stueck?(stueck+(stueck===1?texte.eineGewaehlt:texte.mehrereGewaehlt)+(wert?texte.trend+euro(wert):'')):texte.tipp;
 document.getElementById('kopieren').disabled=!stueck;
}
function text(){return Object.keys(wahl).map(function(i){var c=karten[i].c;return wahl[i]+' '+c.name+(c.setName?' ('+c.setName+')':'');}).join('\n');}
function hinweis(t){var h=document.getElementById('hinweis');h.textContent=t;h.style.display='block';setTimeout(function(){h.style.display='none';},2500);}
document.getElementById('kopieren').onclick=function(){
 var t=text();
 if(navigator.clipboard&&navigator.clipboard.writeText){navigator.clipboard.writeText(t).then(function(){hinweis(texte.kopiertAn.split('{name}').join(daten.owner));},function(){ersatz(t);});}else{ersatz(t);}
};
function ersatz(t){var f=document.createElement('textarea');f.value=t;document.body.appendChild(f);f.select();try{document.execCommand('copy');hinweis(texte.kopiert);}catch(e){hinweis(texte.fehler);}document.body.removeChild(f);}
document.getElementById('suche').oninput=zeigen;
zeigen();
})();
</script>
</body>
</html>
''';
