import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/data/json_object_stream.dart';

void main() {
  const doc = '{"version":1,"createdAt":"2026-11-27T15:49:00+0100","products":['
      '{"idProduct":1,"name":"A {tricky} \\"name\\" [x]","idExpansion":5},'
      '{"idProduct":2,"name":"Plain","idExpansion":6,"nested":{"a":[1,2]}},'
      '{"idProduct":3,"name":"Ünïcode ★","idExpansion":7}]}';

  for (final size in [1, 2, 7, 64, 100000]) {
    test('zerlegt die Datei in Einträge, Blockgröße $size', () {
      final got = <Map<String, dynamic>>[];
      final s = JsonObjectStream(onObject: got.add);
      final bytes = utf8.encode(doc);
      for (var i = 0; i < bytes.length; i += size) {
        s.add(bytes.sublist(i, i + size > bytes.length ? bytes.length : i + size));
      }
      expect(got.map((e) => e['idProduct']), [1, 2, 3]);
      expect(got[0]['name'], 'A {tricky} "name" [x]');
      expect((got[1]['nested'] as Map)['a'], [1, 2]);
      expect(got[2]['name'], 'Ünïcode ★');
      expect(s.headerValue('createdAt'), '2026-11-27T15:49:00+0100');
      expect(s.count, 3);
    });
  }
}
