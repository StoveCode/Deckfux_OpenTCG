// Kartenfolge im Einzelscan (seit 1.21.6): mehrere Karten nacheinander, ohne
// leeres Bild dazwischen, wie beim Abarbeiten eines Stapels (Stoves Precon am
// 09.12.2026). Die vorige Karte bleibt nach der Übernahme noch kurz im Bild,
// bei der nächsten ist der Titel erst nicht lesbar (verwackelt), Set und
// Nummer oder Druckcode schon. Danach bleibt eine Karte liegen (darf nicht
// doppelt zählen) und kommt nach kurzem leerem Bild noch einmal (zweites
// Exemplar). Geprüft wird, was übernommen wird und mit welchem Titel gesucht
// wurde.
//
//   python3 -m http.server 8765 --bind 127.0.0.1 --directory fototest/fotos
//   flutter test integration_test/kartenfolge_test.dart -d <gerät>
//       --dart-define=DB_URL=<Adresse einer Datenbank mit Kartendaten>
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_log.dart';
import 'package:tcg_collector/scan/scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';
import 'package:tcg_collector/trade/trade_store.dart';

import 'einzelscan_tempo_test.dart' as einzel show StreamCamera;
import 'support/kamerabild.dart' show cases;

const dbUrl = String.fromEnvironment('DB_URL');
const fotoUrl = String.fromEnvironment('FOTO_URL', defaultValue: 'http://127.0.0.1:8765');
const width = 1080, height = 1920;

/// Ein Kamerabild mit der Karte [src] aus [image]; [hideTitle] deckt den
/// oberen Rand der Karte ab, wie ein verwackelter, unlesbarer Titel.
Future<CameraImageData> frame(ui.Image image, Rect src, {bool hideTitle = false, Offset shift = Offset.zero}) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.drawRect(const Rect.fromLTWH(0, 0, 1.0 * width, 1.0 * height), Paint()..color = const Color(0xFF6E6A66));
  if (!src.isEmpty) {
    final w = width * 0.78, h = w * src.height / src.width;
    final dst = Rect.fromCenter(center: Offset(width / 2 + shift.dx, height / 2 + shift.dy), width: w, height: h);
    canvas.drawImageRect(image, src, dst, Paint()..filterQuality = FilterQuality.medium);
    if (hideTitle) {
      canvas.drawRect(Rect.fromLTWH(dst.left, dst.top, dst.width, dst.height * 0.13), Paint()..color = const Color(0xFF5A4E48));
    }
  }
  final out = await rec.endRecording().toImage(width, height);
  final rgba = (await out.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
  out.dispose();
  final bgra = Uint8List(rgba.length);
  for (var i = 0; i < rgba.length; i += 4) {
    bgra[i] = rgba[i + 2];
    bgra[i + 1] = rgba[i + 1];
    bgra[i + 2] = rgba[i];
    bgra[i + 3] = 255;
  }
  return CameraImageData(
    format: const CameraImageFormat(ImageFormatGroup.bgra8888, raw: 1111970369),
    planes: [CameraImagePlane(bytes: bgra, bytesPerRow: width * 4, bytesPerPixel: 4, width: width, height: height)],
    width: width,
    height: height,
  );
}

/// Englischer Name je Einzelfoto.
const names = {
  'p02': 'Goldnight Redeemer',
  'p03': 'Wall of Omens',
  'p04': 'Borderland Ranger',
  'p09': 'Makindi Griffin',
  'p11': 'Red Nova Dragon - Burning Soul',
  'p14': 'Dingirsu, the Orcust of the Evening Star',
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Kartenfolge ohne leeres Bild dazwischen', (tester) async {
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    final res = await http.get(Uri.parse(dbUrl));
    expect(res.statusCode, 200, reason: 'Datenbank nicht erreichbar');
    await File(p.join(support.path, 'tcg_collector.sqlite')).writeAsBytes(res.bodyBytes, flush: true);
    final db = await AppDb.open();
    appLanguage = AppLanguage.de;
    final lookup = CardLookup(db);
    final session = ScanSession(db, lookup.cardmarket);
    final trade = TradeStore(db, lookup.cardmarket, session);
    final ocr = TextRecognitionService();

    // Je Foto: ein scharfes Bild und eines mit abgedecktem Titel, leicht
    // gegeneinander verschoben wie in der Hand.
    final sharp = <String, List<CameraImageData>>{}, hidden = <String, List<CameraImageData>>{};
    for (final c in cases) {
      if (!names.containsKey(c.$1)) continue;
      final r = await http.get(Uri.parse('$fotoUrl/${c.$1}.jpg'));
      expect(r.statusCode, 200, reason: 'Foto ${c.$1} nicht erreichbar');
      final image = (await (await ui.instantiateImageCodec(r.bodyBytes)).getNextFrame()).image;
      final sx = image.width / 1512, sy = image.height / 2016;
      final rect = Rect.fromLTRB(c.$2[0] * sx, c.$2[1] * sy, c.$2[2] * sx, c.$2[3] * sy).inflate(20);
      sharp[c.$1] = [for (final d in const [Offset(-4, 3), Offset(3, -2), Offset(0, 4)]) await frame(image, rect, shift: d)];
      hidden[c.$1] = [for (final d in const [Offset(-4, 3), Offset(3, -2)]) await frame(image, rect, hideTitle: true, shift: d)];
    }
    final empty = [await frame(await _blank(), Rect.zero)];

    final camera = einzel.StreamCamera();
    CameraPlatform.instance = camera;
    final settings = AppSettings(db)..games = Game.values;
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: ScanScreen(
        active: true,
        lookup: lookup,
        session: session,
        cardmarket: CardmarketNavigator(),
        ocr: ocr,
        onShowList: () {},
        onOpenSettings: () {},
        settings: settings,
        trade: trade,
      ),
    ));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }

    int owned(String name) => session.everything.where((e) => e.card.name == name).fold(0, (n, e) => n + e.quantity);
    // Die Datenbank kann die Karten schon enthalten: gezählt wird ab hier.
    final start = {for (final n in names.values) n: owned(n)};
    int copies(String name) => owned(name) - start[name]!;
    final log = <String>[];
    var seen = ScanLog.instance.entries.length;
    var sheets = 0;

    /// Zeigt [frames] für [ms] Millisekunden und hält fest, was der Scan
    /// in der Zeit nachgeschlagen hat. Eine Rückfrage wird geschlossen.
    Future<void> show(String what, List<CameraImageData> frames, int ms) async {
      camera.frames = frames;
      final watch = Stopwatch()..start();
      while (watch.elapsedMilliseconds < ms) {
        await tester.pump(const Duration(milliseconds: 100));
        if (find.byType(BottomSheet).evaluate().isNotEmpty) {
          sheets++;
          await tester.pump(const Duration(milliseconds: 300));
          await tester.tapAt(const Offset(200, 80));
          for (var i = 0; i < 6; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }
      }
      final entries = ScanLog.instance.entries;
      for (final e in entries.take(entries.length - seen).toList().reversed) {
        log.add('$what: "${e.readout}" -> ${e.outcome}');
        // ignore: avoid_print
        print('FOLGE $what: "${e.readout}" -> ${e.outcome}');
      }
      seen = entries.length;
    }

    String hint() => [
          for (final e in find.textContaining(tr('schon übernommen', 'already been added')).evaluate())
            if (e.widget case Text(:final data?)) data,
        ].join();

    final results = <String>[];
    void check(String step, String name, int want) {
      final got = copies(name);
      final ok = got == want;
      results.add('${ok ? 'ok' : 'FEHLER'} $step: $name ${got}x (erwartet ${want}x)');
      // ignore: avoid_print
      print('FOLGE-PRÜFUNG ${results.last}');
    }

    // 1. Goldnacht-Erlöserin, dann bleibt sie noch kurz im Bild.
    await show('p02', sharp['p02']!, 6000);
    check('erste Karte', names['p02']!, 1);
    await show('p02 bleibt', sharp['p02']!, 800);
    // 2. Grenzlandwaldläufer (gleiches Set), Titel erst unlesbar.
    await show('p04 Titel unlesbar', hidden['p04']!, 1500);
    await show('p04', sharp['p04']!, 6000);
    check('nächste Karte, gleiches Set', names['p04']!, 1);
    check('vorige Karte nicht noch einmal', names['p02']!, 1);
    // 3. Sie bleibt liegen: nicht doppelt, der Hinweis sagt es.
    await show('p04 bleibt', sharp['p04']!, 2500);
    check('liegen geblieben', names['p04']!, 1);
    // ignore: avoid_print
    print('FOLGE-HINWEIS ${hint().isEmpty ? '(keiner)' : hint()}');
    // 4. Makindi-Greif direkt danach, dann Mauer der Omen (gleiches Set) mit
    //    erst unlesbarem Titel.
    await show('p09', sharp['p09']!, 6000);
    check('direkt danach', names['p09']!, 1);
    await show('p09 bleibt', sharp['p09']!, 800);
    await show('p03 Titel unlesbar', hidden['p03']!, 1500);
    await show('p03', sharp['p03']!, 6000);
    check('nächste Karte, gleiches Set', names['p03']!, 1);
    // 5. Zweites Exemplar nach kurzem leerem Bild.
    await show('leer', empty, 1300);
    await show('p03 zweites Exemplar', sharp['p03']!, 6000);
    check('zweites Exemplar', names['p03']!, 2);
    // 6. Yu-Gi-Oh: Roter Nova-Drache, dann Dingirsu mit erst unlesbarem Titel.
    await show('leer', empty, 1300);
    await show('p11', sharp['p11']!, 6000);
    check('Yu-Gi-Oh', names['p11']!, 1);
    await show('p11 bleibt', sharp['p11']!, 800);
    await show('p14 Titel unlesbar', hidden['p14']!, 1500);
    await show('p14', sharp['p14']!, 6000);
    check('Yu-Gi-Oh, nächste Karte', names['p14']!, 1);

    final wrongTitle = log.where((l) => l.contains('unsicher') || l.contains('auswahl')).length;
    // ignore: avoid_print
    print('FOLGE-SUMME ${Platform.operatingSystem} | Prüfungen ok ${results.where((r) => r.startsWith('ok')).length} '
        'von ${results.length} | Suchen ${log.length}, davon Rückfrage oder Auswahl $wrongTitle, Blätter $sheets');
  }, timeout: const Timeout(Duration(minutes: 20)));
}

Future<ui.Image> _blank() async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 4, 4), Paint());
  return rec.endRecording().toImage(4, 4);
}
