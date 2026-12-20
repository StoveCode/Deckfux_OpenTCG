// Fotodatei lesen (Seite „Druckcode nah fotografieren“): Wie lange dauert
// es, und liest der direkte Weg dasselbe wie der Weg über die Datei? Am
// iPhone ging das Foto bis 1.35.0 als neu gespeichertes PNG an die
// Texterkennung; seit 1.35.1 gehen die Bildpunkte direkt hin. Unter Android
// liest die Texterkennung die Datei der Kamera, dort sind beide Wege gleich.
//
//   python3 -m http.server 8765 --directory fototest/fotos
//   (Android: adb reverse tcp:8765 tcp:8765)
//   flutter test integration_test/fotodatei_test.dart -d <gerät>
//       [--dart-define=FOTOS=p01,p10,gross1]
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:tcg_collector/scan/frame_mapper.dart';
import 'package:tcg_collector/scan/signal_parser.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

const base = String.fromEnvironment('FOTO_URL', defaultValue: 'http://127.0.0.1:8765');
const fotos = String.fromEnvironment(
  'FOTOS',
  defaultValue: 'p01,p02,p03,p04,p05,p06,p07,p08,p09,p10,p11,p12,p13,p14,p15,p16',
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Fotodatei: direkter Weg gegen den Weg über die Datei', (tester) async {
    final dir = await Directory.systemTemp.createTemp('fotodatei');
    final direct = TextRecognitionService();
    final viaFile = TextRecognitionService(direct: false);

    /// Was die Seite aus dem Foto braucht: Name und Kennung der Karte.
    String key(OcrFrame frame) {
      final r = SignalParser.parse(FrameMapper.linesInFrame(frame, Offset.zero & frame.imageSize, margin: 0));
      return '${r.name ?? '-'} | ${r.collector?.printed ?? '-'} | ${r.ygoSetCode?.printed ?? '-'} | ${r.passcode ?? '-'}';
    }

    var n = 0, same = 0, sumDirect = 0, sumFile = 0, linesDirect = 0, linesFile = 0;
    var warm = false;
    for (final foto in fotos.split(',')) {
      final res = await http.get(Uri.parse('$base/$foto.jpg'));
      expect(res.statusCode, 200, reason: 'Foto $foto nicht erreichbar');
      final file = File(p.join(dir.path, '$foto.jpg'));
      await file.writeAsBytes(res.bodyBytes, flush: true);
      if (!warm) {
        // Der erste Aufruf lädt das Modell der Texterkennung: nicht messen.
        await direct.processFile(file.path);
        await viaFile.processFile(file.path);
        warm = true;
      }
      final a = Stopwatch()..start();
      final viaDirect = await direct.processFile(file.path);
      final msDirect = a.elapsedMilliseconds;
      final b = Stopwatch()..start();
      final viaPng = await viaFile.processFile(file.path);
      final msFile = b.elapsedMilliseconds;
      final kd = key(viaDirect), kf = key(viaPng);
      n++;
      if (kd == kf) same++;
      sumDirect += msDirect;
      sumFile += msFile;
      linesDirect += viaDirect.lines.length;
      linesFile += viaPng.lines.length;
      // ignore: avoid_print
      print('FOTODATEI $foto ${viaDirect.imageSize.width.round()}x${viaDirect.imageSize.height.round()} '
          'direkt $msDirect ms, ${viaDirect.lines.length} Zeilen | Datei $msFile ms, ${viaPng.lines.length} Zeilen | '
          '${kd == kf ? 'gleich' : 'VERSCHIEDEN'}: $kd${kd == kf ? '' : ' <> $kf'}');
    }
    // ignore: avoid_print
    print('FOTODATEI-SUMME ${Platform.operatingSystem}: $n Fotos, gleich gelesen $same, '
        'direkt ${sumDirect ~/ n} ms und $linesDirect Zeilen, Datei ${sumFile ~/ n} ms und $linesFile Zeilen');
    direct.dispose();
    viaFile.dispose();
    await dir.delete(recursive: true);
  });
}
