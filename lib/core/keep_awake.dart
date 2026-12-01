import 'package:flutter/services.dart';

/// Hält den Bildschirm an, solange etwas Langes läuft, etwa der Download der
/// Kartendaten. Ohne das sperrt sich das Handy nach kurzer Zeit, das System
/// hält die App an, und der Download bricht ab.
class KeepAwake {
  KeepAwake._();

  static const _channel = MethodChannel('tcg_collector/wach');
  static int _holders = 0;

  /// Läuft gerade etwas, das den Bildschirm anhält?
  static bool get active => _holders > 0;

  /// Führt [job] aus und lässt den Bildschirm so lange an. Laufen mehrere
  /// zugleich, bleibt er an, bis der letzte fertig ist.
  static Future<T> during<T>(Future<T> Function() job) async {
    if (_holders++ == 0) await _set(true);
    try {
      return await job();
    } finally {
      if (--_holders == 0) await _set(false);
    }
  }

  static Future<void> _set(bool on) async {
    try {
      await _channel.invokeMethod<void>('set', on);
    } catch (_) {
      // Ohne die Gegenstelle (Tests, Web) geht der Job trotzdem weiter.
    }
  }
}
