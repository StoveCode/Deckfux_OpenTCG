// Wer Commander sein kann: nachgebaut nach „is:commander“ von Scryfall,
// und die Suche, die Scryfall selbst fragt.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/magic_colors.dart';
import 'package:tcg_collector/trade/commander_picker.dart';

Map<String, dynamic> card(String type, {String text = '', String? power, String commander = 'legal'}) => {
      'name': 'X',
      'type_line': type,
      'oracle_text': text,
      'power': ?power,
      'legalities': {'commander': commander},
    };

void main() {
  test('Commander sein können legendäre Kreaturen, Hintergründe, Fahrzeuge mit Stärke und „can be your commander“', () {
    expect(MagicColors.canLead(card('Legendary Creature — Goblin Warrior')), isTrue);
    expect(MagicColors.canLead(card('Legendary Enchantment — Background')), isTrue);
    expect(MagicColors.canLead(card('Legendary Artifact — Vehicle', power: '4')), isTrue);
    expect(
      MagicColors.canLead(card('Legendary Planeswalker — Jace', text: 'Jace, Multiverse Architect can be your commander.')),
      isTrue,
      reason: 'Jace aus dem Precon von Reality Fracture',
    );
    expect(MagicColors.canLead(card('Legendary Planeswalker — Jace')), isFalse, reason: 'ohne den Satz nicht');
    expect(MagicColors.canLead(card('Legendary Artifact')), isFalse);
    expect(MagicColors.canLead(card('Creature — Goblin')), isFalse);
    expect(MagicColors.canLead(card('Legendary Creature — Dragon', commander: 'banned')), isFalse);
    // Doppelseitig: Es zählt die Vorderseite.
    expect(
      MagicColors.canLead({
        'name': "Jace, Vryn's Prodigy // Jace, Telepath Unbound",
        'legalities': {'commander': 'legal'},
        'card_faces': [
          {'type_line': 'Legendary Creature — Human Wizard', 'oracle_text': ''},
          {'type_line': 'Legendary Planeswalker — Jace', 'oracle_text': ''},
        ],
      }),
      isTrue,
    );
  });

  test('Commander-Suche fragt Scryfall mit is:commander, nimmt deutsche Treffer als Namen mit', () async {
    Uri? asked;
    final search = CommanderSearch(ApiClient(
      client: MockClient((req) async {
        asked = req.url;
        return http.Response(
            jsonEncode({
              'data': [
                {
                  'name': 'Jace, Multiverse Architect',
                  'image_uris': {'normal': 'https://img/jace.jpg'},
                },
              ],
            }),
            200);
      }),
    ));
    final hits = await search.find('jace', alsoNames: ['Krenko, Mob Boss']);
    expect(asked!.queryParameters['q'], 'is:commander (jace or !"Krenko, Mob Boss")');
    expect(hits!.single.name, 'Jace, Multiverse Architect');
    expect(hits.single.imageUrl, 'https://img/jace.jpg');

    final none = CommanderSearch(ApiClient(client: MockClient((_) async => http.Response('{}', 404))));
    expect(await none.find('zzz'), isEmpty);
    final offline = CommanderSearch(ApiClient(client: MockClient((_) async => throw Exception('offline'))));
    expect(await offline.find('jace'), isNull);
  });
}
