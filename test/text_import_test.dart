import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/scan/frame_reading.dart';

CardCandidate card(int id, double? trend, {String name = 'Dark Magician', String? note, String? german}) => CardCandidate(
      game: Game.yugioh,
      name: name,
      germanName: german,
      setName: 'Set $id',
      cardmarketId: id,
      price: PriceInfo(trend: trend),
      note: note,
    );

ScanResult result(Confidence c, List<CardCandidate> cands) =>
    ScanResult(game: Game.yugioh, confidence: c, candidates: cands, summary: '');

void main() {
  test('Textliste: nimmt die günstigste Version, deren Zuordnung feststeht', () {
    final r = result(Confidence.auswahl, [
      card(1, 5),
      card(2, 0.5, note: 'Zuordnung des Sets unsicher'),
      card(3, 2),
    ]);
    expect(pickForTextImport(r, 'Dark Magician', null)!.cardmarketId, 3);
    // Die zuletzt gewählte Version geht vor.
    expect(pickForTextImport(r, 'Dark Magician', r.candidates.first)!.cardmarketId, 1);
  });

  test('Textliste: Karte mit vielen Drucken und unsicherer Set-Zuordnung zählt, wenn der Name genau stimmt', () {
    final r = result(Confidence.unsicher, [
      card(1, 5, german: 'Dunkler Magier'),
      card(2, 1, note: 'Zuordnung des Sets unsicher', german: 'Dunkler Magier'),
    ]);
    expect(pickForTextImport(r, 'dark magician', null)!.cardmarketId, 1);
    expect(pickForTextImport(r, 'Dunkler Magier', null)!.cardmarketId, 1);
    // Nur ähnlicher Name: kann eine andere Karte sein, also nicht gefunden.
    expect(pickForTextImport(r, 'Dark Magican Girl', null), isNull);
  });

  test('Textliste: ohne Treffer und ohne Preis', () {
    expect(pickForTextImport(result(Confidence.nichtGefunden, const []), 'x', null), isNull);
    expect(pickForTextImport(result(Confidence.auswahl, const []), 'x', null), isNull);
    final r = result(Confidence.auswahl, [card(1, null), card(2, null)]);
    expect(pickForTextImport(r, 'Dark Magician', null)!.cardmarketId, 1);
  });
}
