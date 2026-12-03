// Die geteilte Webseite auf Englisch: Texte der Seite englisch, Daten gleich.
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/share/collection_share.dart';

void main() {
  tearDown(() => appLanguage = AppLanguage.de);

  test('Webseite auf Englisch, liest sich wieder ein', () {
    appLanguage = AppLanguage.en;
    final c = SharedCollection(owner: 'Alex', createdAt: DateTime(2026, 12, 2), entries: const [
      SharedEntry(
        card: CardCandidate(game: Game.magic, name: 'Lightning Bolt', germanName: 'Blitzschlag', setName: 'Magic 2010', setCode: 'M10'),
        quantity: 2,
      ),
    ]);
    final html = c.toHtml();
    expect(html, contains('<html lang="en">'));
    expect(html, contains("Alex's collection"));
    expect(html, contains('As of 2 Dec 2026 · 2 cards'));
    expect(html, isNot(contains('Sammlung von')));
    expect(c.fileName, 'Deckfux-collection-Alex.html');
    // Ohne den Datenblock darf nichts Deutsches übrig sein. Bezeichner im
    // Skript („kopieren“, „vorhanden“) sieht niemand, sie zählen nicht.
    final page = html.replaceAll(RegExp(r'<script id="deckfux-daten"[\s\S]*?</script>'), '');
    final german = RegExp(r'[äöüÄÖÜß]|\b(und|oder|nicht|keine?|Karten?|wählen|gewählt|Kopieren|Suche|suchen|Stand|'
        r'Alle|zusammen|Tippe|nur zum Ansehen)\b');
    final hits = german.allMatches(page).map((m) => page.substring((m.start - 30).clamp(0, page.length),
        (m.end + 30).clamp(0, page.length))).toList();
    expect(hits, isEmpty);
    final back = SharedCollection.parse(html);
    expect(back.cards, 2);
    expect(back.entries.single.card.germanName, 'Blitzschlag');
  });
}
