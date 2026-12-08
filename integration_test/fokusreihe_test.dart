// Fokusreihe (seit 1.20.0): Stoves Binderfotos, künstlich nur in einem
// Streifen scharf, wie bei einer Seite, die nicht ganz flach liegt. Das
// erste Foto ist in der Mitte scharf, die beiden weiteren oben und unten.
// Je Foto drei Läufe durch die Seite „Mehrere Karten“: nur das erste Foto,
// das erste mit den beiden weiteren, und zum Vergleich das unveränderte
// Foto. Gezählt wird, was nach „Fertig“ in der Bibliothek liegt: sicher
// erkannt und davon falsch (nicht auf der Seite). Die Fokusreihe soll mehr
// erkennen und nie eine Karte falsch übernehmen.
//
// Die Fotos bleiben lokal (fototest/fotos/seiten, nicht im Repository).
//
//   python3 -m http.server 8768 --bind 127.0.0.1 --directory fototest/fotos/seiten
//   flutter test integration_test/fokusreihe_test.dart -d <gerät>
//       --dart-define=SEITEN_URL=http://127.0.0.1:8768
//       --dart-define=DB_URL=<Adresse einer Datenbank mit Kartendaten>
//       [--dart-define=FOTOS=app_foto.png,app_foto2.png] [--dart-define=UNSCHAERFE=3]
//       [--dart-define=LAGEN=normal,wenig Licht]
//
// LAGEN: Lichtlagen wie im Seiten-Lichttest (Stove: Scan-Änderungen immer
// unter verschiedenen Lichtverhältnissen testen).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/multi_scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/scan_target.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

import 'support/licht.dart';

const seitenUrl = String.fromEnvironment('SEITEN_URL', defaultValue: 'http://127.0.0.1:8768');
const dbUrl = String.fromEnvironment('DB_URL');
const fotos = String.fromEnvironment('FOTOS',
    defaultValue: 'app_foto.png,app_foto2.png,app_foto4.png,app_foto6.png,app_foto7.png,app_foto8.png,app_foto9.png');

/// Größte Unschärfe (Sigma in Bildpunkten, auf ein Foto mit 3024 Punkten
/// Breite bezogen) am Rand, der am weitesten vom scharfen Streifen liegt.
const unschaerfe = String.fromEnvironment('UNSCHAERFE', defaultValue: '3');
const lagen = String.fromEnvironment('LAGEN', defaultValue: 'normal');

/// Ein Foto, scharf um die Höhe [focus] (Anteil, 0 oben), nach außen
/// zunehmend unscharf, in zwölf Streifen.
Future<String> focused(ui.Image image, double focus, double sigma, String path) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  final w = image.width.toDouble(), h = image.height.toDouble();
  const bands = 12;
  for (var i = 0; i < bands; i++) {
    final y = (i + 0.5) / bands;
    final s = sigma * (((y - focus).abs() - 0.12) / 0.38).clamp(0.0, 1.0);
    canvas
      ..save()
      ..clipRect(Rect.fromLTWH(0, h * i / bands, w, h / bands + 1));
    final paint = Paint();
    if (s > 0.2) paint.imageFilter = ui.ImageFilter.blur(sigmaX: s, sigmaY: s, tileMode: TileMode.clamp);
    canvas
      ..drawImage(image, Offset.zero, paint)
      ..restore();
  }
  final out = await rec.endRecording().toImage(image.width, image.height);
  final png = await out.toByteData(format: ui.ImageByteFormat.png);
  out.dispose();
  await File(path).writeAsBytes(png!.buffer.asUint8List(), flush: true);
  return path;
}

bool fits(CardCandidate c, List<String> expected) {
  for (final e in expected) {
    final at = e.indexOf('@');
    final name = at < 0 ? e : e.substring(0, at);
    if (name.toLowerCase() != c.name.toLowerCase()) continue;
    if (at < 0 || (c.setCode ?? '').toUpperCase().startsWith(e.substring(at + 1).toUpperCase())) return true;
  }
  return false;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Fokusreihe auf Binderfotos', (tester) async {
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    final res = await http.get(Uri.parse(dbUrl));
    expect(res.statusCode, 200, reason: 'Datenbank nicht erreichbar');
    await File(p.join(support.path, 'tcg_collector.sqlite')).writeAsBytes(res.bodyBytes, flush: true);
    final db = await AppDb.open();
    appLanguage = AppLanguage.de;
    final lookup = CardLookup(db);
    final session = ScanSession(db, lookup.cardmarket);
    final ocr = TextRecognitionService();
    final temp = (await getTemporaryDirectory()).path;
    final pages = (jsonDecode((await http.get(Uri.parse('$seitenUrl/seiten.json'))).body) as Map<String, dynamic>)
        .map((k, v) => MapEntry(k, (v as List).cast<String>()));
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(navigatorKey: nav, theme: AppTheme.light, home: const SizedBox()));

    Map<String, int> owned() {
      final out = <String, int>{};
      for (final e in session.everything) {
        final k = '${e.card.name}|${e.card.setCode}';
        out[k] = (out[k] ?? 0) + e.quantity;
      }
      return out;
    }

    /// Ein Lauf: sicher übernommene Karten, davon falsch, und was offen blieb.
    Future<(int, int, String)> run(String photo, List<String>? extras, List<String> expected) async {
      final before = owned();
      final cards = {for (final e in session.everything) '${e.card.name}|${e.card.setCode}': e.card};
      nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => MultiScanScreen(
          lookup: lookup,
          session: session,
          ocr: ocr,
          goal: ScanTarget.parse(null),
          photo: photo,
          focusPhotos: extras,
        ),
      ));
      final stand = find.byKey(const ValueKey('stand'));
      final line = find.byKey(const ValueKey('ziel-zeile'));
      bool done() {
        if (stand.evaluate().isEmpty) return false;
        final s = tester.widget<Text>(stand).data ?? '…';
        if (s.contains('…')) return false;
        return line.evaluate().isEmpty || !(tester.widget<Text>(line).data ?? '').startsWith('Fokusreihe');
      }

      for (var i = 0; i < 2400 && !done(); i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      final shown = tester.widget<Text>(stand).data ?? '';
      await tester.tap(find.byKey(const ValueKey('fertig')));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final after = owned();
      for (final e in session.everything) {
        cards['${e.card.name}|${e.card.setCode}'] = e.card;
      }
      // Wie im Seiten-Lichttest: Eine Karte kann mehrfach auf der Seite
      // liegen (Psi-Reflector auf app_foto8), seiten.json nennt sie einmal.
      var sure = 0, wrong = 0;
      for (final MapEntry(:key, :value) in after.entries) {
        final n = value - (before[key] ?? 0);
        if (n <= 0) continue;
        sure += n;
        if (!fits(cards[key]!, expected)) {
          wrong += n;
          // ignore: avoid_print
          print('FOKUSREIHE FALSCH ${p.basename(photo)} $key');
        }
      }
      return (sure, wrong, shown);
    }

    final totals = {'ohne': [0, 0], 'mit': [0, 0], 'scharf': [0, 0]};
    var all = 0;
    for (final lage in lagen.split(',')) {
    final lageTotals = {'ohne': [0, 0], 'mit': [0, 0], 'scharf': [0, 0]};
    var lageAll = 0;
    for (final name in fotos.split(',')) {
      final expected = pages[name] ?? const <String>[];
      if (expected.isEmpty) continue;
      final r = await http.get(Uri.parse('$seitenUrl/$name'));
      expect(r.statusCode, 200, reason: 'Foto $name nicht erreichbar');
      final codec = await ui.instantiateImageCodec(r.bodyBytes);
      var image = (await codec.getNextFrame()).image;
      if (lage != 'normal') {
        final rgba = await lightOnGpu(lage, image);
        final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
        final d = ui.ImageDescriptor.raw(buffer, width: image.width, height: image.height, pixelFormat: ui.PixelFormat.rgba8888);
        image.dispose();
        image = (await (await d.instantiateCodec()).getNextFrame()).image;
      }
      final sigma = double.parse(unschaerfe) * image.width / 3024;
      final base = p.join(temp, p.basenameWithoutExtension(name));
      final sharp = await focused(image, 0.5, 0, '${base}_scharf.png');
      final mid = await focused(image, 0.5, sigma, '${base}_mitte.png');
      final top = await focused(image, 0.2, sigma, '${base}_oben.png');
      final bottom = await focused(image, 0.8, sigma, '${base}_unten.png');
      image.dispose();
      all += expected.length;
      lageAll += expected.length;
      final watch = Stopwatch()..start();
      final ohne = await run(mid, null, expected);
      final t1 = watch.elapsedMilliseconds;
      final mit = await run(mid, [top, bottom], expected);
      final t2 = watch.elapsedMilliseconds - t1;
      final scharf = await run(sharp, null, expected);
      for (final (k, v) in [('ohne', ohne), ('mit', mit), ('scharf', scharf)]) {
        totals[k]![0] += v.$1;
        totals[k]![1] += v.$2;
        lageTotals[k]![0] += v.$1;
        lageTotals[k]![1] += v.$2;
      }
      // ignore: avoid_print
      print('FOKUSREIHE "$lage" $name karten ${expected.length} | nur Mitte scharf: sicher ${ohne.$1} falsch ${ohne.$2} '
          '("${ohne.$3}", $t1 ms) | mit Fokusreihe: sicher ${mit.$1} falsch ${mit.$2} ("${mit.$3}", $t2 ms) | '
          'unverändert: sicher ${scharf.$1} falsch ${scharf.$2}');
    }
    // ignore: avoid_print
    print('FOKUSREIHE-LAGE "$lage" karten $lageAll | '
        '${[for (final k in lageTotals.keys) '$k sicher ${lageTotals[k]![0]} falsch ${lageTotals[k]![1]}'].join(' | ')}');
    }
    // ignore: avoid_print
    print('FOKUSREIHE-SUMME ${Platform.operatingSystem} sigma $unschaerfe karten $all | '
        '${[for (final k in totals.keys) '$k sicher ${totals[k]![0]} falsch ${totals[k]![1]}'].join(' | ')}');
    expect(totals['mit']![1], 0, reason: 'Die Fokusreihe übernimmt keine Karte falsch');
    expect(totals['mit']![0], greaterThanOrEqualTo(totals['ohne']![0]));
  }, timeout: const Timeout(Duration(minutes: 90)));
}
