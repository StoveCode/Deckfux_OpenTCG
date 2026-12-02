// Fototest: liest die 16 Testfotos mit ML Kit auf dem Gerät und schlägt die
// Karten live nach. Die Fotos liefert der Rechner über
//   python3 -m http.server 8765 --directory fototest/fotos
//   adb reverse tcp:8765 tcp:8765
//   flutter test integration_test/fototest_test.dart -d <gerät>
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/local_names.dart';
import 'package:tcg_collector/data/magic_resolver.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/art_decision.dart';
import 'package:tcg_collector/scan/art_matcher.dart';
import 'package:tcg_collector/scan/auto_zoom.dart';
import 'package:tcg_collector/scan/fine_print.dart';
import 'package:tcg_collector/scan/frame_mapper.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/print_code_boost.dart';
import 'package:tcg_collector/scan/scan_aggregator.dart';
import 'package:tcg_collector/scan/signal_parser.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

const base = String.fromEnvironment('FOTO_URL', defaultValue: 'http://127.0.0.1:8765');
const verbose = bool.fromEnvironment('VERBOSE');

/// Foto, Kartenrahmen im Bild (links, oben, rechts, unten in Pixeln bei
/// 1512 x 2016), erwarteter Name, erwartete Kennung, erlaubte Produkte.
const cases = <(String, List<double>, String, String, List<int>)>[
  ('p01', [318, 640, 1072, 1690], 'Kazandu Tuskcaller', '191/248', [22378]),
  ('p02', [362, 548, 1215, 1668], 'Goldnacht-Erlöserin', '23/244', [254425]),
  ('p03', [400, 600, 1160, 1640], 'Mauer der Omen', '53/248', [22454]),
  ('p04', [352, 672, 1095, 1700], 'Grenzlandwaldläufer', '169/244', [254689]),
  ('p05', [470, 760, 1225, 1790], 'Ebene', '232/249', [21689]),
  ('p06', [455, 730, 1190, 1740], 'Wildherz-Beschwörer', '213/248', [22594]),
  ('p07', [420, 625, 1210, 1700], 'Oran-Rief-Einsiedlerspinne', '173/249', [21951]),
  ('p08', [310, 650, 1145, 1790], 'Kabira-Scheideweg', '216/249', [21969]),
  ('p09', [375, 625, 1140, 1715], 'Makindi-Greif', '36/248', [22619]),
  ('p10', [428, 590, 1135, 1700], 'Perfektron-Hydralaufwerk-Drache', 'MAMS-DE028 13203964', [921527, 921655, 921656]),
  ('p11', [440, 650, 1170, 1720], 'Roter Nova-Drache - Brennende Seele', 'MAMS-DE008 65541655', [921462, 921463, 921464, 921465]),
  ('p12', [345, 628, 1140, 1740], 'Knochen-Erzunterweltler', 'MAMS-DE077 25784595', [921583]),
  ('p13', [300, 720, 1100, 1790], 'Ketten des Rotdrachen-Erzunterweltlers', 'MAMS-DE009 92936364', [921467, 921468, 921469, 921470]),
  ('p14', [300, 605, 1170, 1790], 'Dingirsu, the Orcust of the Evening Star', 'MAMS-EN036 93854893', [921535, 921671, 921672]),
  ('p15', [425, 670, 1225, 1800], 'Funny Dark Rabbit', 'MAMS-EN039 45536531', [921538, 921677, 921678]),
  ('p16', [290, 640, 1150, 1790], 'Incredible Ecclesia, the Virtuous', 'MAMS-EN034 55273560', [921533, 921667, 921668]),
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Fototest mit ML Kit', (tester) async {
    final only = const String.fromEnvironment('ONLY').split(',').where((s) => s.isNotEmpty).toSet();
    final dir = await Directory.systemTemp.createTemp('fototest');
    final appDb = await AppDb.open();
    final lookup = CardLookup(appDb);
    // Mit LOKAL=true laufen die Fotos gegen die Kartendaten auf dem Gerät.
    if (const bool.fromEnvironment('LOKAL')) {
      for (final g in Game.values) {
        if (!lookup.cards.loaded(g)) await lookup.cards.download(g);
      }
    }
    // Mit DEUTSCH=true zusätzlich die deutschen Magic-Daten: Dann dienen bei
    // deutschen Karten die Bilder der deutschen Drucke als Vergleich.
    if (const bool.fromEnvironment('DEUTSCH') && !lookup.cards.germanLoaded(Game.magic)) {
      await lookup.cards.downloadGerman(Game.magic);
    }
    final ocr = TextRecognitionService();
    var nameOk = 0, idOk = 0, cardOk = 0, sure = 0, wrongSure = 0, n = 0;
    final art = ArtMatcher();
    var bildVersuche = 0, bildRichtig = 0, bildFalschSicher = 0;
    for (final (foto, rect, name, kennung, products) in cases) {
      if (only.isNotEmpty && !only.contains(foto)) continue;
      n++;
      // Ohne lokale Kartendaten fragt jeder Scan Scryfall: nicht drängeln.
      if (!const bool.fromEnvironment('LOKAL')) await Future<void>.delayed(const Duration(milliseconds: 1200));
      final res = await http.get(Uri.parse('$base/$foto.jpg'));
      expect(res.statusCode, 200, reason: 'Foto $foto nicht erreichbar');
      final file = File(p.join(dir.path, '$foto.jpg'));
      await file.writeAsBytes(res.bodyBytes);
      final watch = Stopwatch()..start();
      final frame = await ocr.processFile(file.path);
      final ocrMs = watch.elapsedMilliseconds;
      final sx = frame.imageSize.width / 1512, sy = frame.imageSize.height / 2016;
      final inImage = Rect.fromLTRB(rect[0] * sx, rect[1] * sy, rect[2] * sx, rect[3] * sy);
      final lines = FrameMapper.linesInFrame(frame, inImage);
      // Wie in der App: Fehlt eine Kennung, wird der untere Teil der Karte
      // vergrößert noch einmal gelesen. Mit FEIN=aus läuft nur der erste
      // Durchgang, zum Vergleich.
      var reading = SignalParser.parse(lines);
      var feinMs = 0;
      var allLines = frame.lines;
      if (const String.fromEnvironment('FEIN') != 'aus' && frame.luma != null && FinePrint.wanted(reading, lines.length)) {
        final fineWatch = Stopwatch()..start();
        // Wie in der App: bei Yu-Gi-Oh der Ausschnitt geschärft (BoostChooser
        // beginnt mit Schärfen). Mit AUFBEREITUNG=aus wie vor 0.9.29.
        final boost = reading.game == Game.yugioh && const String.fromEnvironment('AUFBEREITUNG') != 'aus'
            ? Boost.sharpen
            : Boost.none;
        final (gray, region) = PrintCodeBoost.prepare(frame.luma!, inImage, frame.imageSize, boost);
        final fine = await ocr.readGray(gray, region);
        feinMs = fineWatch.elapsedMilliseconds;
        allLines = [...frame.lines, ...fine];
        reading = FinePrint.read(
          lines,
          FrameMapper.linesInFrame(OcrFrame(fine, frame.imageSize), inImage, margin: 0.06),
        );
      }
      final agg = ScanAggregator(minVotes: 1)..add(reading);
      final snap = agg.snapshot();
      ScanResult result;
      try {
        result = await lookup.resolve(snap);
      } catch (e) {
        result = ScanResult(
          game: Game.magic,
          confidence: Confidence.nichtGefunden,
          candidates: const [],
          summary: 'Fehler: $e',
        );
      }
      // Bildvergleich wie in der App: Passt die Abbildung des erwarteten
      // Produkts am besten, und was macht er aus dem Ergebnis?
      String? bild;
      double? einzelbild;
      final vorBild = result.confidence;
      if (frame.luma != null && result.candidates.length == 1 && result.best?.imageUrl != null) {
        // Gemessen wird immer, auch wo die App nicht prüft: Die Werte zeigen,
        // wie die Schwellen zu echten Fotos liegen.
        einzelbild = await art.scoreOne(frame.luma!, inImage, result.best!, lines: allLines);
        if (ArtDecision.wantsSingle(result)) result = ArtDecision.single(result, einzelbild);
      }
      if (frame.luma != null && result.candidates.length > 1) {
        final ranked = await art.rank(frame.luma!, inImage, result.candidates, lines: allLines);
        if (ranked != null) {
          result = ArtDecision.ranked(result, ranked, listLimit: MagicResolver.maxCandidates);
          final group = ranked.order.take(ranked.sameArt).toList();
          final inGroup = group.any((r) => products.contains(r.card.cardmarketId));
          bildVersuche++;
          if (inGroup) bildRichtig++;
          if (ranked.decisive && !products.contains(ranked.order.first.card.cardmarketId)) bildFalschSicher++;
          bild = '${inGroup ? 'richtig' : 'FALSCH'}: Motivgruppe ${group.map((r) => '${r.card.setCode} ${r.score?.toStringAsFixed(2)}').join(', ')} | '
              'andere ${ranked.order.skip(ranked.sameArt).take(3).map((r) => '${r.card.setCode} ${r.score?.toStringAsFixed(2)}').join(', ')} | '
              'eindeutig=${ranked.unique} ohneRückfrage=${ranked.decisive}';
        }
      }
      // Messlauf LAGE=true: Wie gut hält der Bildvergleich, wenn die Karte
      // nicht genau im Rahmen liegt? Der Rahmen wird absichtlich verschoben
      // und verkleinert oder vergrößert, wie beim Scannen aus der Hand.
      Map<String, Object?>? lage;
      if (const bool.fromEnvironment('LAGE') && frame.luma != null) {
        final right = result.candidates.where((c) => products.contains(c.cardmarketId) && c.imageUrl != null).toList();
        final wrong = result.candidates.where((c) => !products.contains(c.cardmarketId) && c.imageUrl != null).toList();
        Rect moved(double scale, double dx, double dy) => Rect.fromCenter(
              center: inImage.center + Offset(dx * inImage.width, dy * inImage.height),
              width: inImage.width / scale,
              height: inImage.height / scale,
            );
        // Maßstab: so groß erscheint die Karte im Rahmen. Verschiebung als
        // Anteil der Rahmengröße.
        const cases = [(1.0, 0.0, 0.0), (0.85, 0.0, 0.0), (1.15, 0.0, 0.0), (0.9, 0.06, 0.05), (1.1, -0.06, 0.04), (0.8, 0.0, 0.08), (1.2, 0.05, -0.05), (1.0, 0.1, 0.0), (1.0, 0.0, -0.1)];
        final alt = <String>[], neu = <String>[], falsch = <String>[], orte = <String>[];
        if (right.isNotEmpty) {
          for (final (sc, dx, dy) in cases) {
            final f = moved(sc, dx, dy);
            final o = await art.scoreOne(frame.luma!, f, right.first);
            final located = AutoZoom.locate(allLines, f);
            final n = await art.scoreOne(frame.luma!, f, right.first, lines: allLines);
            alt.add(o?.toStringAsFixed(2) ?? '-');
            neu.add(n?.toStringAsFixed(2) ?? '-');
            if (located != null) {
              orte.add('${((located.left - inImage.left) / inImage.width).toStringAsFixed(2)}/${((located.top - inImage.top) / inImage.height).toStringAsFixed(2)}/${(located.height / inImage.height).toStringAsFixed(2)}');
            } else {
              orte.add('-');
            }
            var worst = -1.0;
            for (final w in wrong.take(6)) {
              final v = await art.scoreOne(frame.luma!, f, w, lines: allLines);
              if (v != null && v > worst) worst = v;
            }
            falsch.add(wrong.isEmpty ? '-' : worst.toStringAsFixed(2));
          }
        }
        lage = {'alt': alt.join(' '), 'neu': neu.join(' '), 'falsch_neu': falsch.join(' '), 'ort': orte.join(' ')};
      }
      final readId = [
        if (reading.collector != null) reading.collector!.printed,
        if (reading.ygoSetCode != null) reading.ygoSetCode!.printed,
        if (reading.passcode != null) reading.passcode!,
      ].join(' ');
      final nOk = reading.name != null && normName(reading.name!) == normName(name);
      final iOk = readId == kennung;
      final ids = result.candidates.map((c) => c.cardmarketId).whereType<int>().toList();
      final isSure = result.confidence == Confidence.sicher;
      final cOk = isSure ? products.contains(result.best?.cardmarketId) : ids.any(products.contains);
      if (nOk) nameOk++;
      if (iOk) idOk++;
      if (cOk) cardOk++;
      if (isSure) sure++;
      if (isSure && !products.contains(result.best?.cardmarketId)) wrongSure++;
      // ignore: avoid_print
      print('RESULT ${jsonEncode({
            'foto': foto,
            'bild': '${frame.imageSize.width.round()}x${frame.imageSize.height.round()}',
            'ocr_ms': ocrMs,
            'zeilen': '${lines.length}/${frame.lines.length}',
            'name': reading.name,
            'name_ok': nOk,
            'fein_ms': feinMs,
            // Automatischer Zoom: Die Karte füllt hier ihren Rahmen genau,
            // der gemessene Wert sollte also nahe 1 liegen.
            'fuellung': AutoZoom.measure(allLines, inImage)?.toString(),
            'kennung': readId,
            'kennung_ok': iOk,
            'jahr': reading.copyrightYear,
            'spiel': reading.game?.name,
            'ergebnis': result.confidence.name,
            'vor_bild': vorBild.name,
            'einzelbild': einzelbild?.toStringAsFixed(2),
            'zweiter_beleg_offen': result.needsSecondProof,
            'treffer': result.candidates.length,
            'produkte': ids.take(6).toList(),
            'versionen': [for (final c in result.candidates.take(4)) '${c.variant} ${c.price?.value}'],
            'karte_ok': cOk,
            'preis': result.best?.price?.value,
            'abrufe': result.requests,
            'text': result.summary,
            'anzeige': '${result.best?.printedName} / ${result.best?.name} / ${result.best?.language}',
            'bild_deutsch': result.best?.imageUrl != null &&
                result.best!.imageUrl ==
                    LocalNames(appDb).germanMagicImage(result.best!.setCode, result.best!.collectorNumber),
            'schritte': result.steps,
            'bildvergleich': bild,
            'lage': ?lage,
          })}');
      if (verbose) {
        for (final l in lines) {
          // ignore: avoid_print
          print('LINE $foto $l');
        }
      }
    }
    // ignore: avoid_print
    print('SUMMARY ${jsonEncode({
          'fotos': n,
          'name_gelesen': nameOk,
          'kennung_gelesen': idOk,
          'karte_richtig_oder_in_auswahl': cardOk,
          'sicher': sure,
          'sicher_aber_falsch': wrongSure,
          'bildvergleich_versucht': bildVersuche,
          'bildvergleich_motiv_richtig': bildRichtig,
          'bildvergleich_ohne_rueckfrage_falsch': bildFalschSicher,
        })}');
    await ocr.dispose();
    expect(wrongSure, 0, reason: 'Keine Karte darf ohne Rückfrage falsch übernommen werden.');
    expect(bildFalschSicher, 0, reason: 'Der Bildvergleich darf keine falsche Version ohne Rückfrage wählen.');
  }, timeout: const Timeout(Duration(minutes: 20)));
}
