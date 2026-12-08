// Den Druckcode einer Karte mit offener Version nah fotografieren: Gelesen
// wird mit den Drucken der Karte als Vorgabe (Stove am 08.12.2026).
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/print_code_screen.dart';

void main() {
  CardCandidate ruf(String code, {String set = 'Set'}) =>
      CardCandidate(game: Game.yugioh, name: 'Call of the Haunted', setName: set, setCode: code);

  final cands = [
    ruf('YS15-DED20'),
    ruf('STAX-DE014'),
    ruf('BP02-DE171'),
    ruf('BP03-DE187'),
    ruf('RA03-DE108'),
    ruf('RA05-DE076'),
    // Dieselbe Nummer in zwei Versionen bei Cardmarket.
    ruf('RA05-DE076'),
  ];

  test('sauber gelesen oder mit einem Lesefehler: der Druck', () {
    expect(PrintCodeScreen.match(cands, ['RA05-DE076']), 'RA05#076');
    expect(PrintCodeScreen.match(cands, ['1. Auflage', 'KA05-DE076']), 'RA05#076');
    expect(PrintCodeScreen.match(cands, ['BP02-DE17I']), 'BP02#171');
  });

  test('fremder Text oder ein Code, der zu zwei Drucken passt: nichts', () {
    expect(PrintCodeScreen.match(cands, ['Aktiviere diese Karte']), isNull);
    expect(PrintCodeScreen.match(cands, ['RA0']), isNull);
  });

  test('der Knopf nur bei Yu-Gi-Oh mit mehr als einem Druck', () {
    expect(PrintCodeScreen.helps(cands), isTrue);
    expect(PrintCodeScreen.helps([ruf('RA05-DE076'), ruf('RA05-DE076')]), isFalse);
    expect(PrintCodeScreen.helps(const []), isFalse);
    final magic = [
      const CardCandidate(game: Game.magic, name: 'Karn', setName: 'A', setCode: 'DMU'),
      const CardCandidate(game: Game.magic, name: 'Karn', setName: 'B', setCode: 'BRO'),
    ];
    expect(PrintCodeScreen.helps(magic), isFalse);
  });
}
