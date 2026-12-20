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

  /// Öffnet die Seite der App in den Einstellungen von Android (dort wird
  /// die Kamera erlaubt, wenn Android nicht mehr fragt). False, wenn es
  /// nicht ging. Am iPhone führt die Adresse `app-settings:` dorthin.
  static Future<bool> openAppSettings() async {
    try {
      return await _channel.invokeMethod<bool>('einstellungen') ?? false;
    } catch (_) {
      return false;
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

/// Unter diesem Schlüssel legt die App die Aufzeichnung des Wachhaltens ab
/// ([KeepAwake.record]), höchstens [wakeLogLines] Zeilen.
const String wakeLogKey = 'wach_log';
const int wakeLogLines = 120;

/// Hält den Bildschirm an, solange etwas läuft, bei dem das Handy lange
/// unberührt bleibt. Beim Download der Kartendaten sperrt es sich sonst nach
/// kurzer Zeit, das System hält die App an, und der Download bricht ab. Beim
/// Scan wechseln die Karten, den Bildschirm berührt dabei niemand; beim
/// Zählen der Lebenspunkte liegt das Handy auf dem Tisch.
///
/// Der Schalter des Geräts gilt nur so lange, wie ihn niemand zurücksetzt.
/// Stove meldete am 19.12.2026, dass sich sein iPhone im Zähler abdunkelt
/// und sperrt, im Scan nicht, obwohl beide denselben Baustein nutzen und das
/// Gerät im Simulator „an“ meldet. Darum setzt die App den Schalter, solange
/// etwas den Bildschirm anhält, alle paar Sekunden neu ([watchEvery]) und
/// hält fest, wenn das Gerät ihn zwischendurch verloren hatte ([record]).
class KeepAwake {
  KeepAwake._();

  static const _channel = MethodChannel('tcg_collector/wach');
  static int _holders = 0;
  static Timer? _watch;

  /// So oft setzt die App den Schalter neu, solange etwas den Bildschirm
  /// anhält. Kürzer als die kürzeste Sperrzeit eines iPhones (30 Sekunden,
  /// abgedunkelt wird einige Sekunden davor): Verliert das Gerät den
  /// Schalter, steht er wieder, bevor der Bildschirm dunkel wird.
  static const Duration watchEvery = Duration(seconds: 8);

  /// Bekommt je Ereignis eine Zeile (an, aus, verloren), damit sich auf dem
  /// Gerät nachlesen lässt, was geschehen ist. Die App legt die letzten
  /// Zeilen in ihrer Datenbank ab; sie verlassen das Gerät nicht.
  static void Function(String line)? record;

  /// Hält gerade etwas den Bildschirm an?
  static bool get active => _holders > 0;

  /// Hält den Bildschirm an, bis [release] kommt. Zu jedem Aufruf gehört
  /// genau ein [release]. Halten mehrere zugleich, bleibt er an, bis der
  /// letzte loslässt. [what]: wofür, für die Aufzeichnung.
  static Future<void> hold([String what = '']) async {
    if (_holders++ > 0) {
      _note('dazu $what');
      return;
    }
    _watch ??= Timer.periodic(watchEvery, (_) => unawaited(_check()));
    unawaited(_noteStart(what));
    await _set(true);
  }

  /// Gibt einen Halt aus [hold] wieder frei. [why]: warum, für die
  /// Aufzeichnung.
  static Future<void> release([String why = '']) async {
    if (_holders == 0) return;
    if (--_holders > 0) {
      _note('weniger $why');
      return;
    }
    _watch?.cancel();
    _watch = null;
    _note('aus $why'); // l10n-ok
    await _set(false);
  }

  /// Führt [job] aus und lässt den Bildschirm so lange an.
  static Future<T> during<T>(Future<T> Function() job) async {
    await hold('Auftrag');
    try {
      return await job();
    } finally {
      await release('Auftrag fertig');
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

  /// Läuft der Stromsparmodus des Geräts? Null ohne die Gegenstelle.
  static Future<bool?> powerSaving() async {
    try {
      return await _channel.invokeMethod<bool>('sparmodus');
    } catch (_) {
      return null;
    }
  }

  /// Der regelmäßige Blick: Steht der Schalter noch? Dann setzt die App ihn
  /// in jedem Fall neu.
  static Future<void> _check() async {
    if (_holders == 0) return;
    final on = await onDevice();
    if (_holders == 0) return;
    if (on == false) _note('verloren');
    await _set(true);
  }

  static Future<void> _noteStart(String what) async {
    if (record == null) return;
    final saving = await powerSaving();
    _note('an $what sparmodus=${saving == null ? '?' : saving ? 'ja' : 'nein'}');
  }

  static void _note(String event) {
    final sink = record;
    if (sink == null) return;
    try {
      sink('${DateTime.now().toIso8601String().substring(0, 19)} ${event.trim()}');
    } catch (_) {
      // Die Aufzeichnung darf nichts aufhalten.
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
  const KeepAwakeWhile({super.key, required this.on, required this.child, this.name = ''});

  final bool on;
  final Widget child;

  /// Was hier den Bildschirm anhält, für die Aufzeichnung ([KeepAwake.record]).
  final String name;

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
    _sync(state.name);
  }

  void _sync([String why = '']) {
    final want = widget.on && _foreground;
    if (want == _held) return;
    _held = want;
    unawaited(want ? KeepAwake.hold(widget.name) : KeepAwake.release('${widget.name} $why'));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_held) unawaited(KeepAwake.release('${widget.name} zu')); // l10n-ok
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
