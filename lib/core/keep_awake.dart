import 'package:flutter/services.dart';

/// Was die App vom Gerät wissen und an der Kamera einstellen muss, über
/// denselben kleinen Kanal wie [KeepAwake].
class DeviceState {
  DeviceState._();

  static const _channel = MethodChannel('tcg_collector/wach');

  /// Wie warm das Gerät ist: 0 normal, 1 erhöht, 2 so warm, dass das System
  /// bremst, 3 kritisch. Null, wenn das Gerät es nicht sagt.
  static Future<int?> thermal() async {
    try {
      return await _channel.invokeMethod<int>('thermal');
    } catch (_) {
      return null;
    }
  }

  /// Kennwerte der Kamera, siehe `ZoomPlan.fromFacts`. Android: Brennweite,
  /// Größe des Sensors und Naheinstellgrenze der Kamera mit dieser Kennung.
  /// iPhone: Bildwinkel und Naheinstellgrenze der Hauptkamera. Null, wenn
  /// das Gerät sie nicht nennt.
  static Future<Map<Object?, Object?>?> camera(String id) async {
    try {
      return await _channel.invokeMapMethod<Object?, Object?>('kamera', id);
    } catch (_) {
      return null;
    }
  }

  /// Beschränkt den Autofokus der Rückkamera auf den Nahbereich (iPhone).
  /// Für Karten in 15 bis 40 cm Abstand findet er die Schärfe dann schneller
  /// und pendelt nicht in die Ferne.
  static Future<void> nearFocus(bool on) async {
    try {
      await _channel.invokeMethod<void>('nahfokus', on);
    } catch (_) {
      // Ohne die Gegenstelle bleibt der Autofokus, wie er ist.
    }
  }

  /// Kann die Kamera von Hand scharfgestellt werden? Bisher nur auf dem
  /// iPhone; unter Android gibt das Kamera-Plugin die Linse nicht frei.
  static Future<bool> lensSupported() async {
    try {
      return await _channel.invokeMethod<bool>('linse') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Stellt die Linse fest ein: 0 ganz nah, 1 fern.
  static Future<bool> setLens(double position) async {
    try {
      return await _channel.invokeMethod<bool>('linse', position) ?? false;
    } catch (_) {
      return false;
    }
  }
}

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
