// Was die eingebettete Seite (Cardmarket-Reiter) seit 1.35.1 je Plattform
// zusätzlich kann, und der Weg in die Einstellungen von Android. Alles führt
// über die App hinaus oder braucht eine echte Geste; geprüft wird darum von
// außen, während der Test wartet. Cardmarket selbst lädt im Simulator nicht
// (Prüfung von Cloudflare), darum eine eigene kleine Seite.
//
//   flutter test integration_test/seite_extras_test.dart -d <gerät>
//       [--dart-define=OHNE=true]   ohne die Zusätze, zum Vergleich
//
// iPhone: zwei Seiten vom Rechner laden lassen (a.html mit einem Link auf
// b.html, jede mit einem Element der Kennung „t“), etwa mit
// `python3 -m http.server 8766`, und den Test mit
// `--dart-define=SEITE=http://127.0.0.1:8766/a.html` starten. Nach „EXTRAS
// bereit“ den Link antippen, dann vom linken Rand nach rechts wischen. Die
// Zeilen „EXTRAS seite …“ zeigen, wo die Ansicht steht: EINS, ZWEI, nach
// dem Wischen wieder EINS. (Die Seite, die der Test ohne SEITE selbst lädt,
// steht nicht im Verlauf; dort gibt es kein Zurück.)
//
// Android: Nach „EXTRAS bereit“ das Dateifeld antippen
// (`adb shell input tap …`), mit `adb shell dumpsys window | grep
// mCurrentFocus` nachsehen, was vorn liegt (die Dateiauswahl), und dort eine
// Datei wählen (dann meldet die Seite „DATEI <Name>, <Länge> Zeichen“) oder
// mit `adb shell input keyevent BACK` schließen. Nach „EXTRAS einstellungen“
// noch einmal nachsehen (die Seite der App in den Einstellungen) und
// schließen.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/keep_awake.dart';
import 'package:webview_flutter/webview_flutter.dart';

const _page = '''
<html><head><meta name="viewport" content="width=device-width, initial-scale=1"></head>
<body style="margin:0;font:32px sans-serif">
<div id="t" style="padding:16px">EINS</div>
<input id="f" type="file" style="display:block;width:100vw;height:60vh;font-size:28px">
<script>
// Eine gewählte Datei wird gelesen: So zeigt sich, dass sie bei der Seite ankommt.
document.getElementById('f').onchange = function () {
  var file = this.files[0];
  var reader = new FileReader();
  reader.onload = function () {
    document.getElementById('t').textContent = 'DATEI ' + file.name + ', ' + reader.result.length + ' Zeichen';
  };
  reader.onerror = function () {
    document.getElementById('t').textContent = 'DATEI ' + file.name + ' nicht lesbar';
  };
  reader.readAsText(file);
};
</script>
</body></html>
''';

void main() {
  // Der Test wird von außen bedient: Berührungen des Geräts sollen ankommen
  // (sonst zeigt die Testumgebung sie nur an).
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().shouldPropagateDevicePointerEvents = true;

  testWidgets('Wischen zurück (iPhone), Dateiauswahl und Einstellungen (Android)', (tester) async {
    void log(String line) {
      // ignore: avoid_print
      print('EXTRAS $line');
    }

    final web = WebViewController()..setJavaScriptMode(JavaScriptMode.unrestricted);
    if (!const bool.fromEnvironment('OHNE')) cardmarketPlatformExtras(web);
    // Mit SEITE lädt der Test eine echte Adresse: Nur dann steht die erste
    // Seite im Verlauf, und es gibt etwas, wohin das Wischen zurückführt.
    const url = String.fromEnvironment('SEITE');
    if (url.isEmpty) {
      await web.loadHtmlString(_page, baseUrl: 'https://deckfux.invalid/seite');
    } else {
      await web.loadRequest(Uri.parse(url));
    }
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SafeArea(child: WebViewWidget(controller: web)))));

    Future<void> watch(int seconds) async {
      String? last;
      for (var i = 0; i < seconds * 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
        try {
          final text = await web.runJavaScriptReturningResult('document.getElementById("t").textContent');
          final now = '$text, zurück möglich: ${await web.canGoBack()}';
          if (now != last) log('seite $now');
          last = now;
        } catch (_) {}
      }
    }

    await watch(3);
    log('bereit');
    await watch(const int.fromEnvironment('SEKUNDEN', defaultValue: 30));

    if (Platform.isAndroid) {
      log('einstellungen ${await DeviceState.openAppSettings()}');
      await watch(8);
    }
    log('FERTIG');
  });
}
