import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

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

/// Hält den Bildschirm an, solange etwas läuft, bei dem das Handy lange
/// unberührt bleibt. Beim Download der Kartendaten sperrt es sich sonst nach
/// kurzer Zeit, das System hält die App an, und der Download bricht ab. Beim
/// Scan wechseln die Karten, den Bildschirm berührt dabei niemand.
class KeepAwake {
  KeepAwake._();

  static const _channel = MethodChannel('tcg_collector/wach');
  static int _holders = 0;

  /// Hält gerade etwas den Bildschirm an?
  static bool get active => _holders > 0;

  /// Hält den Bildschirm an, bis [release] kommt. Zu jedem Aufruf gehört
  /// genau ein [release]. Halten mehrere zugleich, bleibt er an, bis der
  /// letzte loslässt.
  static Future<void> hold() async {
    if (_holders++ == 0) await _set(true);
  }

  /// Gibt einen Halt aus [hold] wieder frei.
  static Future<void> release() async {
    if (_holders == 0) return;
    if (--_holders == 0) await _set(false);
  }

  /// Führt [job] aus und lässt den Bildschirm so lange an.
  static Future<T> during<T>(Future<T> Function() job) async {
    await hold();
    try {
      return await job();
    } finally {
      await release();
    }
  }

  /// Was das Gerät selbst sagt: Hält die App den Bildschirm gerade an? Null
  /// ohne die Gegenstelle. Für die Prüfung am Gerät (`wach_test`).
  static Future<bool?> onDevice() async {
    try {
      return await _channel.invokeMethod<bool>('wach');
    } catch (_) {
      return null;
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

/// Hält den Bildschirm an, solange [on] gilt, dieses Widget im Baum hängt
/// und die App vorn ist. Danach gilt wieder die Bildschirmsperre des Geräts.
class KeepAwakeWhile extends StatefulWidget {
  const KeepAwakeWhile({super.key, required this.on, required this.child});

  final bool on;
  final Widget child;

  @override
  State<KeepAwakeWhile> createState() => _KeepAwakeWhileState();
}

class _KeepAwakeWhileState extends State<KeepAwakeWhile> with WidgetsBindingObserver {
  bool _held = false;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sync();
  }

  @override
  void didUpdateWidget(KeepAwakeWhile old) {
    super.didUpdateWidget(old);
    _sync();
  }

  /// Im Hintergrund loslassen und beim Zurückkommen neu setzen: So steht der
  /// Schalter des Geräts nach jeder Rückkehr sicher wieder richtig.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  void _sync() {
    final want = widget.on && _foreground;
    if (want == _held) return;
    _held = want;
    unawaited(want ? KeepAwake.hold() : KeepAwake.release());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_held) unawaited(KeepAwake.release());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
