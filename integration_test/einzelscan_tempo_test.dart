// Einzelscan Ende zu Ende mit Stoves Karten (seit 1.20.1): Eine nachgebaute
// Kamera liefert dem Scan Bilder in 1080 x 1920 wie das iPhone, Karte im
// Rahmen, von Bild zu Bild leicht verschoben, in Lichtlagen wie im
// Seiten-Lichttest. Die Karten sind aus Stoves Binderfotos ausgeschnitten
// (lokal, nicht im Repository). Gemessen wird je Karte die Zeit bis zum
// Ergebnis, die gelesenen Bilder, das Ergebnis (sicher, Auswahl, Rückfrage,
// nicht erkannt) und ob eine sicher übernommene Karte stimmt. Derselbe Test
// läuft auf einem älteren Stand zum Vergleich (Test und Lichtlagen dorthin
// kopieren).
//
//   python3 -m http.server 8768 --bind 127.0.0.1 --directory fototest/fotos/seiten
//   flutter test integration_test/einzelscan_tempo_test.dart -d <gerät>
//       --dart-define=DB_URL=<Adresse einer Datenbank mit Kartendaten>
//       [--dart-define=SEITEN_URL=http://127.0.0.1:8768]
//       [--dart-define=FOTOS=app_foto6.png,app_foto9.png] [--dart-define=LAGEN=normal,wenig Licht]
//       [--dart-define=MODUS=auto|magic|yugioh|nur-yugioh|nur-magic] [--dart-define=GRENZE=35]
//
// QUELLE=fotos nimmt statt der Binderseiten die 16 Einzelfotos des
// Fototests (9 Magic, 7 Yu-Gi-Oh, FOTO_URL, Server auf fototest/fotos),
// NUR=p01,p10 eine Auswahl davon. MODUS stellt den Umschalter im Scan:
// auto, magic oder yugioh mit beiden Spielen in den Einstellungen,
// nur-yugioh und nur-magic mit nur einem Spiel.
//
// QUELLE=karten nimmt einzelne Kartenbilder (etwa Scans von Scryfall) aus
// FOTO_URL: KARTEN=frc.png:909831:DE,one.png:692395:DE, je Bild Datei,
// richtiges Cardmarket-Produkt (ohne Produkt, etwa bei Spielsteinen, Set und
// Nummer: tok.png:TFRA-11:EN), Sprache und optional „yugioh“ (sonst Magic).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/fine_print.dart' show GrayImage;
import 'package:tcg_collector/scan/frame_mapper.dart' show OcrFrame, RawLine;
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/multi_scan.dart';
import 'package:tcg_collector/scan/scan_aggregator.dart';
import 'package:tcg_collector/scan/scan_log.dart';
import 'package:tcg_collector/scan/scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';
import 'package:tcg_collector/trade/trade_store.dart';

import 'support/kamerabild.dart' show cases;
import 'support/licht.dart';

/// Erlaubte Cardmarket-Produkte je Einzelfoto, wie im Fototest.
const products = <String, List<int>>{
  'p01': [22378],
  'p02': [254425],
  'p03': [22454],
  'p04': [254689],
  'p05': [21689],
  'p06': [22594],
  'p07': [21951],
  'p08': [21969],
  'p09': [22619],
  'p10': [921527, 921655, 921656],
  'p11': [921462, 921463, 921464, 921465],
  'p12': [921583],
  'p13': [921467, 921468, 921469, 921470],
  'p14': [921535, 921671, 921672],
  'p15': [921538, 921677, 921678],
  'p16': [921533, 921667, 921668],
};

const seitenUrl = String.fromEnvironment('SEITEN_URL', defaultValue: 'http://127.0.0.1:8768');
const dbUrl = String.fromEnvironment('DB_URL');
const fotos = String.fromEnvironment('FOTOS', defaultValue: 'app_foto6.png,app_foto9.png');
const lagen = String.fromEnvironment('LAGEN', defaultValue: 'normal,wenig Licht,Schlagschatten');
const modus = String.fromEnvironment('MODUS', defaultValue: 'auto');
const quelle = String.fromEnvironment('QUELLE', defaultValue: 'seiten');
const fotoUrl = String.fromEnvironment('FOTO_URL', defaultValue: 'http://127.0.0.1:8765');
const nur = String.fromEnvironment('NUR');
const karten = String.fromEnvironment('KARTEN');
const schritte = bool.fromEnvironment('SCHRITTE', defaultValue: true);
// Über den 30 s, nach denen der Scan „Nicht erkannt“ zeigt (seit 1.22.2).
const grenze = int.fromEnvironment('GRENZE', defaultValue: 35);
// „Keine Rückfragen“ (seit 1.22.2): Dann zählt jede übernommene Karte, auch
// die wahrscheinlichste aus einer Rückfrage; „falsch“ heißt falsch geraten.
const keineRueckfragen = bool.fromEnvironment('KEINE_RUECKFRAGEN');

/// „Akku sparen“ (seit 1.29.0): SPAREN=true stellt den Schalter an. LIEGT
/// lässt die Karte nach dem Ergebnis so viele Millisekunden im Rahmen liegen
/// (0: sofort weg, wie bisher), damit auch zählt, was der Scan liest, während
/// die behandelte Karte noch daliegt. Gezählt werden die Aufrufe der
/// Texterkennung je Abschnitt: bis zum Ergebnis, solange die Karte liegt,
/// bei leerem Rahmen.
const sparen = bool.fromEnvironment('SPAREN');
const liegt = int.fromEnvironment('LIEGT');

/// Zählt, wie oft der Scan die Texterkennung ruft (beide Durchgänge).
class CountingOcr extends TextRecognitionService {
  int reads = 0;

  @override
  Future<OcrFrame> read(CameraFrame frame, {ui.Rect? within}) {
    reads++;
    return super.read(frame, within: within);
  }

  @override
  Future<List<RawLine>> readGray(GrayImage gray, Rect region, {int slot = 1}) {
    reads++;
    return super.readGray(gray, region, slot: slot);
  }
}

/// Größe der Kamerabilder: 1080 wie der Scan in Full HD, 2160 wie in 4K
/// (BREITE=2160). Zeigt, wie viel die Auflösung beim Druckcode ausmacht.
const width = int.fromEnvironment('BREITE', defaultValue: 1080), height = width * 16 ~/ 9;

/// Eine Kamera, die dem Scan 15-mal in der Sekunde eines der Bilder aus
/// [frames] liefert, der Reihe nach. Ohne Bilder kommt nichts.
class StreamCamera extends CameraPlatform {
  List<CameraImageData> frames = const [];
  var _next = 0;

  @override
  Future<List<CameraDescription>> availableCameras() async => const [
        CameraDescription(
          name: 'nachgebaut', // l10n-ok
          lensDirection: CameraLensDirection.back,
          sensorOrientation: 90,
          lensType: CameraLensType.wide,
        ),
      ];

  @override
  Future<int> createCameraWithSettings(CameraDescription d, MediaSettings s) async => 1;

  @override
  Future<void> initializeCamera(int cameraId, {ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown}) async {}

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) =>
      Stream.value(const CameraInitializedEvent(1, 1920, 1080, ExposureMode.auto, true, FocusMode.auto, true));

  @override
  Stream<CameraErrorEvent> onCameraError(int cameraId) => StreamController<CameraErrorEvent>().stream;

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      StreamController<DeviceOrientationChangedEvent>().stream;

  @override
  Future<void> lockCaptureOrientation(int cameraId, DeviceOrientation orientation) async {}

  @override
  Future<void> setFlashMode(int cameraId, FlashMode mode) async {}

  @override
  Future<double> getMinZoomLevel(int cameraId) async => 1;

  @override
  Future<double> getMaxZoomLevel(int cameraId) async => 10;

  @override
  Future<void> setZoomLevel(int cameraId, double z) async {}

  @override
  Future<void> setFocusPoint(int cameraId, math.Point<double>? point) async {}

  @override
  Future<void> setExposurePoint(int cameraId, math.Point<double>? point) async {}

  @override
  Future<void> setFocusMode(int cameraId, FocusMode mode) async {}

  @override
  Widget buildPreview(int cameraId) => const ColoredBox(color: Colors.black);

  @override
  bool supportsImageStreaming() => true;

  @override
  Stream<CameraImageData> onStreamedFrameAvailable(int cameraId, {CameraImageStreamOptions? options}) =>
      Stream<CameraImageData?>.periodic(const Duration(milliseconds: 66), (_) {
        if (frames.isEmpty) return null;
        return frames[_next++ % frames.length];
      }).where((d) => d != null).cast<CameraImageData>();

  @override
  Future<double> getMinExposureOffset(int cameraId) async => -2;

  @override
  Future<double> getMaxExposureOffset(int cameraId) async => 2;

  @override
  Future<double> getExposureOffsetStepSize(int cameraId) async => 0.1;

  @override
  Future<double> setExposureOffset(int cameraId, double offset) async => offset;

  @override
  Future<void> setExposureMode(int cameraId, ExposureMode mode) async {}

  @override
  Future<void> pausePreview(int cameraId) async {}

  @override
  Future<void> resumePreview(int cameraId) async {}

  @override
  Future<void> dispose(int cameraId) async {}
}

/// Ein Kamerabild: die Karte [src] aus [image] mittig, 78 % der Breite,
/// um [shift] verschoben und um [scale] vergrößert, in der Lichtlage [lage].
Future<CameraImageData> frame(ui.Image image, Rect src, String lage, Offset shift, double scale) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.drawRect(const Rect.fromLTWH(0, 0, 1.0 * width, 1.0 * height), Paint()..color = const Color(0xFF6E6A66));
  if (!src.isEmpty) {
    final w = width * 0.78 * scale, h = w * src.height / src.width;
    final dst = Rect.fromCenter(center: Offset(width / 2 + shift.dx, height / 2 + shift.dy), width: w, height: h);
    canvas.drawImageRect(image, src, dst, Paint()..filterQuality = FilterQuality.medium);
  }
  var out = await rec.endRecording().toImage(width, height);
  Uint8List rgba;
  if (lage == 'normal') {
    rgba = (await out.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
  } else {
    rgba = await lightOnGpu(lage, out);
  }
  out.dispose();
  // Das iPhone liefert BGRA.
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

bool fits(CardCandidate c, List<String> expected) {
  for (final e in expected) {
    final at = e.indexOf('@');
    final name = at < 0 ? e : e.substring(0, at);
    if (name.toLowerCase() != c.name.toLowerCase()) continue;
    if (at < 0 || (c.setCode ?? '').toUpperCase().startsWith(e.substring(at + 1).toUpperCase())) return true;
  }
  return false;
}

/// Merkt sich das letzte Suchergebnis, damit der Test bei Auswahl und
/// Rückfrage sieht, ob und wo die richtige Karte unter den Vorschlägen stand.
class _Recording extends CardLookup {
  _Recording(super.db);

  ScanResult? last;

  @override
  Future<ScanResult> resolve(ScanSnapshot s) async => last = await super.resolve(s);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Einzelscan: Tempo und Ergebnis mit Stoves Karten', (tester) async {
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    final res = await http.get(Uri.parse(dbUrl));
    expect(res.statusCode, 200, reason: 'Datenbank nicht erreichbar');
    await File(p.join(support.path, 'tcg_collector.sqlite')).writeAsBytes(res.bodyBytes, flush: true);
    final db = await AppDb.open();
    appLanguage = AppLanguage.de;
    final lookup = _Recording(db);
    // Die Hash-Dateien für die Erkennung übers Bild (seit 1.21.5), von
    // GitHub oder mit --dart-define=HASH_URL von einem Server auf dem Mac.
    for (final g in Game.values) {
      await lookup.artHashes.refresh(g);
    }
    final session = ScanSession(db, lookup.cardmarket);
    final trade = TradeStore(db, lookup.cardmarket, session);
    final ocr = CountingOcr();
    final temp = (await getTemporaryDirectory()).path;
    final pages = quelle != 'seiten'
        ? const <String, List<String>>{}
        : (jsonDecode((await http.get(Uri.parse('$seitenUrl/seiten.json'))).body) as Map<String, dynamic>)
            .map((k, v) => MapEntry(k, (v as List).cast<String>()));

    // Die Karten: aus den Binderseiten über die Umrisse ausgeschnitten, oder
    // die Einzelfotos mit dem Kartenrahmen aus dem Fototest.
    final cards = <(String, ui.Image, Rect, bool Function(CardCandidate))>[];
    if (quelle == 'fotos') {
      final wanted = nur.isEmpty ? null : nur.split(',');
      for (final c in cases) {
        if (wanted != null && !wanted.contains(c.$1)) continue;
        final r = await http.get(Uri.parse('$fotoUrl/${c.$1}.jpg'));
        expect(r.statusCode, 200, reason: 'Foto ${c.$1} nicht erreichbar');
        final image = (await (await ui.instantiateImageCodec(r.bodyBytes)).getNextFrame()).image;
        final sx = image.width / 1512, sy = image.height / 2016;
        final rect = Rect.fromLTRB(c.$2[0] * sx, c.$2[1] * sy, c.$2[2] * sx, c.$2[3] * sy);
        final ok = products[c.$1] ?? const <int>[];
        final ygo = c.$4.startsWith('MAMS');
        final lang = ygo ? (c.$4.contains('-DE') ? 'DE' : 'EN') : (c.$3 == 'Kazandu Tuskcaller' ? 'EN' : 'DE');
        bool langOk(CardCandidate x) => ygo
            ? (x.setCode ?? '').contains('-$lang')
            : x.language == null || x.language == lang;
        cards.add((c.$1, image, rect.inflate(rect.width * 0.03), (x) => ok.contains(x.cardmarketId) && langOk(x)));
      }
    } else if (quelle == 'karten') {
      for (final k in karten.split(',')) {
        final [file, id, lang, ...] = k.split(':');
        final r = await http.get(Uri.parse('$fotoUrl/$file'));
        expect(r.statusCode, 200, reason: 'Kartenbild $file nicht erreichbar');
        final image = (await (await ui.instantiateImageCodec(r.bodyBytes)).getNextFrame()).image;
        final rect = Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
        // Ohne Cardmarket-Produkt (Spielsteine) steht statt der Nummer Set und
        // Nummer da: TFRA-11.
        final [set, number] = id.contains('-') ? id.split('-') : ['', ''];
        bool same(CardCandidate x) => id.contains('-')
            ? x.setCode?.toUpperCase() == set && x.collectorNumber == number
            : x.cardmarketId == int.parse(id);
        cards.add((file, image, rect, (x) => same(x) && (x.language == null || x.language == lang)));
      }
    } else {
      for (final name in fotos.split(',')) {
        final r = await http.get(Uri.parse('$seitenUrl/$name'));
        expect(r.statusCode, 200, reason: 'Foto $name nicht erreichbar');
        final path = p.join(temp, 'einzel_$name');
        await File(path).writeAsBytes(r.bodyBytes, flush: true);
        final photo = await MultiScan(ocr).readFile(path);
        final image = (await (await ui.instantiateImageCodec(r.bodyBytes)).getNextFrame()).image;
        final expected = pages[name] ?? const <String>[];
        for (final c in photo.cards) {
          final m = c.rect.width * 0.03;
          final rect = c.rect.inflate(m).intersect(Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()));
          if (rect.width < 200) continue;
          cards.add((name, image, rect, (x) => fits(x, expected)));
        }
      }
    }
    // ignore: avoid_print
    print('EINZEL ${cards.length} Karten aus ${quelle == 'fotos' ? 'den Einzelfotos' : quelle == 'karten' ? karten : fotos}, Modus $modus');

    final camera = StreamCamera();
    CameraPlatform.instance = camera;
    final settings = AppSettings(db)
      ..scanSaver = sparen
      ..scanNoAsk = keineRueckfragen
      ..games = switch (modus) {
        'nur-yugioh' => [Game.yugioh],
        'nur-magic' => [Game.magic],
        _ => Game.values,
      };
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
    if (modus == 'magic' || modus == 'yugioh') {
      await tester.tap(find.descendant(
          of: find.byType(SegmentedButton<Game?>), matching: find.text(modus == 'magic' ? 'Magic' : 'Yu-Gi-Oh')));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Map<String, (int, CardCandidate)> owned() {
      final out = <String, (int, CardCandidate)>{};
      for (final e in session.everything) {
        final key = '${e.card.name}|${e.card.setCode}|${e.card.language}';
        out[key] = ((out[key]?.$1 ?? 0) + e.quantity, e.card);
      }
      return out;
    }

    // Aufrufe der Texterkennung: bis zum Ergebnis, solange die Karte danach
    // liegt, bei leerem Rahmen. Dazu die Dauer der Abschnitte in ms.
    var workFind = 0, workLie = 0, workEmpty = 0, msFind = 0, msLie = 0, msEmpty = 0;
    final totals = <String, List<int>>{};
    final ocrSum = <String, int>{}, ocrFrames = <String, int>{};
    // Modus „Auto“: Zeit bis zur Spielentscheidung, falsches oder kein Spiel.
    final gameMs = <String, int>{}, gameN = <String, int>{}, gameWrong = <String, int>{}, gameNone = <String, int>{};
    final gameStep = RegExp(r'^(?:Spiel erkannt|Game detected): (\S+) (?:nach|after) (\d+) ms');
    for (final lage in lagen.split(',')) {
      // sicher, falsch, auswahl, rückfrage, nicht, ms, ohne Ergebnis,
      // sicher mit offener Seltenheit, richtig unter den Vorschlägen,
      // richtig an erster Stelle (beides bei Auswahl und Rückfrage)
      final t = totals[lage] = List.filled(10, 0);
      for (final (page, image, rect, right) in cards) {
        final rnd = math.Random(rect.left.round() * 31 + rect.top.round());
        camera.frames = [
          for (var k = 0; k < 6; k++)
            await frame(image, rect, lage, Offset(rnd.nextDouble() * 16 - 8, rnd.nextDouble() * 16 - 8),
                1 + rnd.nextDouble() * 0.03 - 0.015),
        ];
        final before = owned();
        lookup.last = null;
        final logged = ScanLog.instance.entries.length;
        final firstEntry = ScanLog.instance.entries.firstOrNull;
        final readsBefore = ocr.reads;
        final watch = Stopwatch()..start();
        while (watch.elapsedMilliseconds < grenze * 1000) {
          await tester.pump(const Duration(milliseconds: 100));
          final now = ScanLog.instance.entries.firstOrNull;
          if (now != null && (now != firstEntry || ScanLog.instance.entries.length != logged)) break;
        }
        final ms = watch.elapsedMilliseconds;
        workFind += ocr.reads - readsBefore;
        msFind += ms;
        final entry = ScanLog.instance.entries.firstOrNull;
        final got = entry != null && entry != firstEntry;
        // Die behandelte Karte bleibt liegen, wie beim Griff zur nächsten.
        // Mit offener Rückfrage liest der Scan ohnehin nicht.
        if (liegt > 0 && got && find.byType(BottomSheet).evaluate().isEmpty) {
          final at = ocr.reads;
          final lie = Stopwatch()..start();
          while (lie.elapsedMilliseconds < liegt) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          workLie += ocr.reads - at;
          msLie += lie.elapsedMilliseconds;
        }
        final emptyAt = ocr.reads;
        final emptyWatch = Stopwatch()..start();
        if (!got) {
          // Was die Seite zuletzt zeigte: Daran sieht man, ob nichts gelesen
          // wurde oder ob das Gelesene nie für eine Suche reichte.
          final shown = [
            for (final e in find.textContaining(tr('Gelesen', 'Read')).evaluate())
              if (e.widget case Text(:final data?)) data,
          ];
          // ignore: avoid_print
          print('  OHNE ${shown.isEmpty ? '(nichts gelesen)' : shown.join(' / ')}');
        }
        // Karte gleich weg: Nach dem Schließen einer Rückfrage würde sie
        // sonst noch einmal gelesen und der nächsten zugerechnet.
        final empty = [await frame(image, Rect.zero, lage, Offset.zero, 1)];
        camera.frames = empty;
        await tester.pump(const Duration(milliseconds: 600));
        // Eine Rückfrage schließen.
        if (find.byType(BottomSheet).evaluate().isNotEmpty) {
          await tester.tapAt(const Offset(200, 80));
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }
        var added = '';
        var wrong = false;
        for (final MapEntry(:key, :value) in owned().entries) {
          if (value.$1 > (before[key]?.$1 ?? 0)) {
            added = key;
            wrong = !right(value.$2);
          }
        }
        final outcome = !got ? 'ohne Ergebnis' : entry.outcome.split(',').first;
        var gameText = '';
        if (got && modus == 'auto') {
          // Die Einzelfotos p01 bis p09 sind Magic, alles andere Yu-Gi-Oh.
          final number = int.tryParse(page.replaceAll(RegExp('[^0-9]'), '')) ?? 99;
          final truth = quelle == 'karten'
              ? (karten.split(',').firstWhere((k) => k.startsWith('$page:')).endsWith(':yugioh') ? Game.yugioh : Game.magic)
              : quelle == 'fotos' && number <= 9
                  ? Game.magic
                  : Game.yugioh;
          final m = entry.steps.map(gameStep.firstMatch).nonNulls.firstOrNull;
          if (m == null) {
            gameNone[lage] = (gameNone[lage] ?? 0) + 1;
            gameText = ', Spiel offen';
          } else {
            final ok = m.group(1) == truth.label;
            if (!ok) gameWrong[lage] = (gameWrong[lage] ?? 0) + 1;
            gameMs[lage] = (gameMs[lage] ?? 0) + int.parse(m.group(2)!);
            gameN[lage] = (gameN[lage] ?? 0) + 1;
            gameText = ', Spiel ${m.group(1)} nach ${m.group(2)} ms${ok ? '' : ' FALSCHES SPIEL'}';
          }
        }
        final offered = got ? lookup.last?.candidates ?? const <CardCandidate>[] : const <CardCandidate>[];
        final place = offered.indexWhere(right);
        final where = !got || outcome == 'nichtGefunden'
            ? ''
            : place < 0
                ? ' | richtige Karte nicht dabei (${offered.length} Vorschläge)'
                : ' | richtig auf Platz ${place + 1} von ${offered.length}';
        if (outcome == 'auswahl' || outcome == 'unsicher') {
          if (place >= 0) t[8]++;
          if (place == 0) t[9]++;
        }
        if (added.isNotEmpty) {
          t[0]++;
          if (wrong) t[1]++;
        } else if (outcome == 'sicher') {
          // Sicher, aber nichts übernommen.
          t[7]++;
          if (place < 0) t[1]++;
        } else if (outcome == 'auswahl') {
          t[2]++;
        } else if (outcome == 'unsicher') {
          t[3]++;
        } else if (outcome == 'nichtGefunden') {
          t[4]++;
        } else if (!got) {
          t[6]++;
        }
        t[5] += ms;
        // ignore: avoid_print
        print('EINZEL "$lage" $page ${got ? '"${entry.readout}"' : '-'} -> $outcome'
            '${added.isEmpty ? '' : ' übernommen $added${wrong ? ' FALSCH' : ''}'} | $ms ms, '
            '${got ? '${entry.frames} Bilder, Lesen ${entry.readMs} ms, Suche ${entry.lookupMs} ms, je Bild ${entry.ocrMs} ms' : ''}'
            '$gameText$where');
        if (got && entry.frames > 0) {
          ocrSum[lage] = (ocrSum[lage] ?? 0) + entry.ocrMs * entry.frames;
          ocrFrames[lage] = (ocrFrames[lage] ?? 0) + entry.frames;
        }
        if (got && schritte) {
          // ignore: avoid_print
          print('  SCHRITTE ${entry.steps.skip(2).map((x) => x.length > 160 ? '${x.substring(0, 160)} …' : x).join(' ‖ ')}');
          // Das Textfeld ungekürzt, zum Abgleich mit den Kartentexten.
          final box = entry.steps.where((x) => x.startsWith('Textfeld: ')).firstOrNull;
          if (box != null) {
            // ignore: avoid_print
            print('  TEXTFELD "$lage" $page ‖ ${offered.where(right).firstOrNull?.name ?? '-'} ‖ ${box.substring(10)}');
          }
        }
        // Zwei Sekunden leeres Bild.
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        workEmpty += ocr.reads - emptyAt;
        msEmpty += emptyWatch.elapsedMilliseconds;
      }
      // ignore: avoid_print
      print('EINZEL-LAGE "$lage" karten ${cards.length} | sicher ${t[0]} + ${t[7]} ohne Übernahme (falsch ${t[1]}) · Auswahl ${t[2]} · '
          'Rückfrage ${t[3]} · nicht erkannt ${t[4]} · ohne Ergebnis ${t[6]} | richtig unter Vorschlägen ${t[8]}, davon vorn ${t[9]} | im Mittel ${t[5] ~/ cards.length} ms, '
          'Lesen je Bild ${(ocrSum[lage] ?? 0) ~/ math.max(1, ocrFrames[lage] ?? 0)} ms'
          '${modus == 'auto' ? ' | Spiel erkannt ${gameN[lage] ?? 0}× nach im Mittel ${(gameMs[lage] ?? 0) ~/ math.max(1, gameN[lage] ?? 0)} ms, '
              'falsch ${gameWrong[lage] ?? 0}, offen ${gameNone[lage] ?? 0}' : ''}');
    }
    final all = totals.values.fold(List.filled(10, 0), (a, t) => [for (var i = 0; i < 10; i++) a[i] + t[i]]);
    // ignore: avoid_print
    print('EINZEL-SUMME ${Platform.operatingSystem} $modus | sicher ${all[0]} + ${all[7]} ohne Übernahme (falsch ${all[1]}) · '
        'Auswahl ${all[2]} · Rückfrage ${all[3]} · nicht erkannt ${all[4]} · ohne Ergebnis ${all[6]} | '
        'richtig unter Vorschlägen ${all[8]}, davon vorn ${all[9]} | '
        'im Mittel ${all[5] ~/ math.max(1, cards.length * totals.length)} ms');
    String rate(int n, int ms) => ms == 0 ? '-' : (n * 1000 / ms).toStringAsFixed(1);
    // ignore: avoid_print
    print('EINZEL-ARBEIT sparen=$sparen liegt=$liegt | Aufrufe der Texterkennung: bis zum Ergebnis $workFind in ${msFind ~/ 1000} s '
        '(${rate(workFind, msFind)}/s) · Karte liegt noch $workLie in ${msLie ~/ 1000} s (${rate(workLie, msLie)}/s) · '
        'leerer Rahmen $workEmpty in ${msEmpty ~/ 1000} s (${rate(workEmpty, msEmpty)}/s) · zusammen ${workFind + workLie + workEmpty}');
  }, timeout: const Timeout(Duration(minutes: 120)));
}
