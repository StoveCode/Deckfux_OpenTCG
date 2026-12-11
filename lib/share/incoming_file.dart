import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Dateien, die von außen an die App gehen: Wer eine geteilte Sammlung in
/// WhatsApp, Mail oder der Dateien-App antippt und „Deckfux“ wählt (am
/// iPhone über „Teilen“, unter Android über „Öffnen mit“), landet hier.
///
/// Das Gerät legt eine Kopie der Datei in den Zwischenspeicher der App
/// (AppDelegate.swift, MainActivity.kt). Die App holt die Pfade über den
/// Kanal `tcg_collector/datei` selbst ab („wartend“); kommt eine Datei,
/// während die App läuft, sagt das Gerät mit „neu“ Bescheid. So geht keine
/// Datei verloren, wenn noch niemand zuhört (erster Start mit der Wahl von
/// Sprache und Spielen).
class IncomingFiles {
  IncomingFiles._();

  static const MethodChannel _channel = MethodChannel('tcg_collector/datei');

  /// Pfade, die schon vor dem ersten Bild abgeholt wurden ([prime]).
  static final List<String> _early = [];

  /// Die App wurde mit einer Datei geöffnet: Dann beginnt sie in der
  /// Bibliothek statt im Scan, der sonst erst nach der Kamera fragte.
  static bool get startsWithFile => _early.isNotEmpty;

  /// Vor dem Start der Oberfläche: Wartet schon eine Datei?
  static Future<void> prime() async => _early.addAll(await _waiting());

  /// Ab jetzt bekommt [open] den Pfad jeder Datei, die von außen kommt,
  /// zuerst die, die schon warten.
  static Future<void> listen(Future<void> Function(String path) open) async {
    Future<void> deliver() async {
      final first = List.of(_early);
      _early.clear();
      for (final path in [...first, ...await _waiting()]) {
        await open(path);
      }
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'neu') await deliver();
    });
    await deliver();
  }

  static void stop() => _channel.setMethodCallHandler(null);

  static Future<List<String>> _waiting() async {
    try {
      return await _channel.invokeListMethod<String>('wartend') ?? const <String>[];
    } on MissingPluginException {
      // Kein Gerät dahinter (Tests): Dann kommt auch keine Datei.
      return const <String>[];
    } on PlatformException catch (e) {
      debugPrint('Dateien von außen: $e'); // l10n-ok
      return const <String>[];
    }
  }
}
