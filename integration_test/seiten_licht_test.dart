// Seiten-Lichttest (seit 1.16.3): liest echte Fotos ganzer Binderseiten in
// mehreren Lichtlagen, so wie die Seite „Mehrere Karten“ ein Foto liest, und
// zählt je Lage: sicher erkannt (davon falsch), Auswahl, Rückfrage, nicht
// erkannt. Stove am 08.12.2026: Scan-Änderungen immer unter verschiedenen
// Lichtverhältnissen testen. Vor jeder Scan-Version läuft der Test mit dem
// alten und dem neuen Stand: Die neue Version soll in keiner Lage weniger
// sicher erkennen und nie eine Karte falsch als sicher melden.
//
// Die Fotos bleiben lokal (fototest/fotos/seiten, nicht im Repository).
// Echtes Licht ersetzt das nicht: Die Kamera regelt Belichtung und Schärfe
// selbst, Folie und Hüllen spiegeln je nach Winkel anders.
//
//   python3 -m http.server 8765 --bind 127.0.0.1 --directory fototest/fotos/seiten
//   flutter test integration_test/seiten_licht_test.dart -d <gerät>
//       --dart-define=SEITEN_URL=http://127.0.0.1:8765
//       --dart-define=DB_URL=<Adresse einer Datenbank mit Kartendaten>
//       [--dart-define=LAGEN=normal,wenig Licht] [--dart-define=FOTOS=seite1.png]
//       [--dart-define=VERBOSE=true]
//
// SEITEN_URL/seiten.json nennt die Fotos und die Karten darauf (englische
// Namen), etwa {"seite1.png": ["Platinum Gadget@RA05", "Rokket Tracer"]}.
// Mit „@“ muss ein sicherer Treffer auch das Set-Kürzel treffen.
//
// Magic (seit 1.18.0): Binderfotos mit Magic-Karten gibt es noch nicht.
// Mit --dart-define=MAGIC=true kommen die aus den Magic-Testfotos
// zusammengesetzten Seiten dazu (FOTO_URL wie im Test mehrfach_test).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/art_match.dart';
import 'package:tcg_collector/scan/art_matcher.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/multi_scan.dart';
import 'package:tcg_collector/scan/scan_resolve.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

import 'support/collage.dart';
import 'support/licht.dart';

const seitenUrl = String.fromEnvironment('SEITEN_URL', defaultValue: 'http://127.0.0.1:8765');
const dbUrl = String.fromEnvironment('DB_URL');
const lagen = String.fromEnvironment('LAGEN');
const verbose = bool.fromEnvironment('VERBOSE');
const schritte = bool.fromEnvironment('SCHRITTE');
const magic = bool.fromEnvironment('MAGIC');
const fotoUrl = String.fromEnvironment('FOTO_URL', defaultValue: 'http://127.0.0.1:8766');

/// Englische Namen der Magic-Testfotos p01 bis p09.
const magicNames = {
  'p01': 'Kazandu Tuskcaller',
  'p02': 'Goldnight Redeemer',
  'p03': 'Wall of Omens',
  'p04': 'Borderland Ranger',
  'p05': 'Plains',
  'p06': 'Wildheart Invoker',
  'p07': 'Oran-Rief Recluse',
  'p08': 'Kabira Crossroads',
  'p09': 'Makindi Griffin',
};

/// Nur diese Fotos (durch Kommas getrennt), sonst alle aus seiten.json.
const fotos = String.fromEnvironment('FOTOS');

/// Ordner, in den die nachgestellten Bilder als PNG kommen (zum Ansehen;
/// im Simulator auch ein Ordner des Macs).
const bilder = String.fromEnvironment('BILDER');

/// Zählt die Ergebnisse einer Seite in einer Lage.
class Tally {
  int cards = 0, sure = 0, wrong = 0, choice = 0, ask = 0, none = 0;

  /// Rückfragen und Auswahlen mit einer Karte der Seite vorn; davon übers
  /// Bild gefunden (seit 1.21.5) und übers Bild mit fremder Karte vorn.
  int askTop = 0, byArt = 0, byArtWrong = 0;
  final wrongNames = <String>[];

  void add(ScanResult r, List<String> expected) {
    cards++;
    switch (r.confidence) {
      case Confidence.sicher:
        sure++;
        final best = r.best;
        if (best != null && !fits(best, expected)) {
          wrong++;
          wrongNames.add('${best.name} ${best.setCode ?? ''}');
        }
      case Confidence.auswahl:
        choice++;
      case Confidence.unsicher:
        ask++;
      case Confidence.nichtGefunden:
        none++;
    }
    final top = r.candidates.firstOrNull;
    if (r.confidence != Confidence.sicher && top != null && fits(top, expected, anyVersion: true)) askTop++;
    if (r.steps.any((s) => s.startsWith('Bild-Hash'))) {
      byArt++;
      if (top == null || !fits(top, expected, anyVersion: true)) {
        byArtWrong++;
        wrongNames.add('Bild: ${top?.name}');
      }
    }
  }

  void addAll(Tally t) {
    cards += t.cards;
    sure += t.sure;
    wrong += t.wrong;
    choice += t.choice;
    ask += t.ask;
    none += t.none;
    askTop += t.askTop;
    byArt += t.byArt;
    byArtWrong += t.byArtWrong;
    wrongNames.addAll(t.wrongNames);
  }

  /// Passt der sichere Treffer zu einer Karte der Seite?
  static bool fits(CardCandidate c, List<String> expected, {bool anyVersion = false}) {
    for (final e in expected) {
      final at = e.indexOf('@');
      final name = at < 0 ? e : e.substring(0, at);
      if (name.toLowerCase() != c.name.toLowerCase()) continue;
      if (anyVersion || at < 0 || (c.setCode ?? '').toUpperCase().startsWith(e.substring(at + 1).toUpperCase())) return true;
    }
    return false;
  }

  @override
  String toString() => 'sicher $sure von $cards (falsch $wrong) · Auswahl $choice · Rückfrage $ask · '
      'nicht erkannt $none · Rückfrage richtig vorn $askTop · übers Bild $byArt (fremde Karte vorn $byArtWrong)'
      '${wrongNames.isEmpty ? '' : ' · FALSCH: ${wrongNames.join(', ')}'}';
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Binderseiten in Lichtlagen', (tester) async {
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    final res = await http.get(Uri.parse(dbUrl));
    expect(res.statusCode, 200, reason: 'Datenbank nicht erreichbar');
    await File(p.join(support.path, 'tcg_collector.sqlite')).writeAsBytes(res.bodyBytes, flush: true);
    final lookup = CardLookup(await AppDb.open());
    // Die Hash-Dateien für die Erkennung übers Bild (seit 1.21.5).
    for (final g in Game.values) {
      await lookup.artHashes.refresh(g);
    }
    final ocr = TextRecognitionService();
    final art = ArtMatcher();
    final index = jsonDecode(utf8.decode((await http.get(Uri.parse('$seitenUrl/seiten.json'))).bodyBytes))
        as Map<String, dynamic>;
    final chosen = lagen.isEmpty ? lights.keys.toList() : lagen.split(',');
    final sums = {for (final l in chosen) l: Tally()};
    // Die Seiten: Fotos aus seiten.json, mit MAGIC dazu die zusammengesetzten.
    final pages = <(String, Future<ui.Image> Function(), List<String>)>[
      for (final entry in index.entries)
        if (fotos.isEmpty || fotos.split(',').contains(entry.key))
          (
            entry.key,
            () async {
              final r = await http.get(Uri.parse('$seitenUrl/${entry.key}'));
              expect(r.statusCode, 200, reason: 'Foto ${entry.key} nicht erreichbar');
              final file = File(p.join((await getTemporaryDirectory()).path, 'seite'));
              await file.writeAsBytes(r.bodyBytes, flush: true);
              return MultiScan.decode(file.path);
            },
            [for (final e in entry.value as List) e as String],
          ),
    ];
    if (magic) {
      final photos = <String, ui.Image>{};
      for (final f in magic9) {
        final r = await http.get(Uri.parse('$fotoUrl/$f.jpg'));
        expect(r.statusCode, 200, reason: 'Foto $f nicht erreichbar');
        photos[f] = (await (await ui.instantiateImageCodec(r.bodyBytes)).getNextFrame()).image;
      }
      for (final (name, w, h, placed) in collages) {
        if (name != 'magic3x3' && name != 'magic3x3_4k') continue;
        pages.add((
          name,
          () async {
            final c = await composeCollage(photos, placed, w, h);
            final buffer = await ui.ImmutableBuffer.fromUint8List(c.rgba);
            final d = ui.ImageDescriptor.raw(buffer, width: w, height: h, pixelFormat: ui.PixelFormat.rgba8888);
            return (await (await d.instantiateCodec()).getNextFrame()).image;
          },
          [for (final f in magic9) magicNames[f]!],
        ));
      }
    }
    for (final (pageName, load, expected) in pages) {
      final entry = MapEntry(pageName, expected);
      final image = await load();
      final w = image.width, h = image.height;
      for (final light in chosen) {
        // Auf der Grafikkarte: Die Schleifen in [lights] brauchen für ein
        // ganzes Foto im Simulator rund eine Minute.
        final rgba = await lightOnGpu(light, image);
        if (bilder.isNotEmpty) {
          final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
          final descriptor = ui.ImageDescriptor.raw(buffer, width: w, height: h, pixelFormat: ui.PixelFormat.rgba8888);
          final lit = (await (await descriptor.instantiateCodec()).getNextFrame()).image;
          final png = await lit.toByteData(format: ui.ImageByteFormat.png);
          lit.dispose();
          final out = File(p.join(bilder, 'licht_${entry.key}_${light.replaceAll(' ', '_')}.png'));
          await out.writeAsBytes(png!.buffer.asUint8List(), flush: true);
          // ignore: avoid_print
          print('BILD ${out.path}');
        }
        final luma = FrameLuma(bytes: rgba, width: w, height: h, rowStride: w * 4, layout: PixelLayout.rgba);
        final watch = Stopwatch()..start();
        final photo = await MultiScan(ocr).read(luma);
        final t = Tally();
        for (final card in photo.cards) {
          var (result, _) = await ScanResolve.withArt(lookup, art, card.snapshot,
              luma: card.art ?? photo.luma, cardInImage: card.artRect ?? card.rect, lines: card.lines);
          if (result.candidates.isEmpty) {
            result = await ScanResolve.byTitleInOtherGame(lookup, card.snapshot, result.game) ?? result;
          }
          t.add(result, expected);
          if (verbose) {
            // ignore: avoid_print
            print('    "${card.snapshot.bestName}" -> ${result.confidence.name}'
                '${result.best == null ? '' : ' ${result.best!.name} ${result.best!.setCode ?? ''}'}');
            if (schritte) {
              // ignore: avoid_print
              print('      game ${card.snapshot.game} names ${card.snapshot.names.take(3)} set ${card.snapshot.ygoSetCode} '
                  'pass ${card.snapshot.passcode} frags ${card.snapshot.ygoCodeLines} lang ${card.snapshot.textLang} ‖ '
                  '${result.steps.join(' ‖ ')}');
            }
          }
        }
        sums[light]!.addAll(t);
        // ignore: avoid_print
        print('LICHT ${entry.key} | $light | $t | ${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s');
      }
      image.dispose();
    }
    for (final light in chosen) {
      // ignore: avoid_print
      print('SUMME $light | ${sums[light]}');
    }
    final all = Tally();
    for (final t in sums.values) {
      all.addAll(t);
    }
    // ignore: avoid_print
    print('GESAMT | $all');
    await ocr.dispose();
  }, timeout: const Timeout(Duration(minutes: 60)));
}
