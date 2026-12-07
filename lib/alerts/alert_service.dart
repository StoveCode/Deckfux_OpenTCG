import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:workmanager/workmanager.dart';

import '../core/language.dart';
import '../data/app_db.dart';
import 'alert_check.dart';
import 'price_alerts.dart';

/// Name des Hintergrundlaufs. iOS startet nur Läufe, deren Name in
/// `Info.plist` unter `BGTaskSchedulerPermittedIdentifiers` steht und in
/// `AppDelegate.swift` angemeldet ist; dort steht derselbe Text.
const alertTask = 'com.stovecode.tcgCollector.preisalarm'; // l10n-ok

/// Was die Preisalarme vom Gerät brauchen: Mitteilungen und den Lauf im
/// Hintergrund. Eine eigene Schicht, damit Tests ohne Gerät auskommen.
abstract class AlertDevice {
  /// Wird aufgerufen, wenn jemand eine Mitteilung antippt.
  VoidCallback? onOpen;

  /// Darf die App Mitteilungen zeigen? Fragt nicht nach.
  Future<bool> allowed();

  /// Fragt das System nach der Erlaubnis für Mitteilungen. Die Rückfrage
  /// erscheint nur, solange sie noch nicht beantwortet ist.
  Future<bool> ask();

  /// Öffnet die Einstellungen des Geräts zu dieser App.
  Future<void> openSystemSettings();

  /// Zeigt erreichte Alarme als Mitteilung.
  Future<void> show(List<PriceAlert> hits);

  /// Schaltet die Prüfung im Hintergrund ein oder aus.
  Future<void> schedule(bool on);

  /// Hat das Antippen einer Mitteilung die App gestartet?
  Future<bool> launchedFromNotification();
}

/// Mitteilungen und Hintergrundlauf des echten Geräts. Ohne Server: Die
/// Mitteilung erzeugt das Handy selbst (lokale Mitteilung), den Lauf im
/// Hintergrund starten Android (WorkManager) und iOS (BGTaskScheduler).
///
/// Jeder Aufruf fängt seine Fehler: Fehlt die Erlaubnis oder (im Test) das
/// Gerät, bleibt es bei den Hinweisen in der App.
class SystemAlertDevice extends AlertDevice {
  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  Future<void>? _ready;
  bool? _scheduled;

  Future<void> _init() => _ready ??= _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_stat_deckfux'), // l10n-ok
          // Die Erlaubnis erfragt erst [ask], nicht der Start der App.
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
        onDidReceiveNotificationResponse: (_) => onOpen?.call(),
      );

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  IOSFlutterLocalNotificationsPlugin? get _ios =>
      _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();

  @override
  Future<bool> allowed() async {
    try {
      await _init();
      if (defaultTargetPlatform == TargetPlatform.android) return await _android?.areNotificationsEnabled() ?? false;
      final state = await _ios?.checkPermissions();
      return state != null && state.isEnabled && state.isAlertEnabled;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> ask() async {
    try {
      await _init();
      if (defaultTargetPlatform == TargetPlatform.android) {
        return await _android?.requestNotificationsPermission() ?? false;
      }
      return await _ios?.requestPermissions(alert: true, sound: true) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> openSystemSettings() async {
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        await _init();
        await _android?.openAppNotificationSettings();
      } else {
        await launchUrl(Uri.parse('app-settings:'));
      }
    } catch (_) {
      // Dann bleibt es beim Hinweis in der App.
    }
  }

  @override
  Future<void> show(List<PriceAlert> hits) async {
    if (hits.isEmpty) return;
    try {
      await _init();
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          'preisalarm', // l10n-ok
          tr('Preisalarme', 'Price alerts'),
          channelDescription: tr(
            'Meldet, wenn eine Karte deinen Wunschpreis erreicht.',
            'Tells you when a card reaches your target price.',
          ),
        ),
        iOS: const DarwinNotificationDetails(),
      );
      for (final (id, title, body) in alertMessages(hits)) {
        await _plugin.show(id: id, title: title, body: body, notificationDetails: details, payload: 'preisalarm'); // l10n-ok
      }
    } catch (_) {
      // Die Alarme stehen weiter in der App.
    }
  }

  @override
  Future<void> schedule(bool on) async {
    if (_scheduled == on) return;
    try {
      await Workmanager().initialize(alertBackgroundMain);
      if (on) {
        await Workmanager().registerPeriodicTask(
          alertTask,
          alertTask,
          // Cardmarket legt die Preise einmal am Tag neu ab. Öfter nachzufragen
          // kostet fast nichts (eine Anfrage, solange die Datei dieselbe ist)
          // und bringt die Meldung früher. Android hält sich an den Abstand;
          // iOS nimmt ihn als frühesten Zeitpunkt und entscheidet selbst.
          frequency: const Duration(hours: 4),
          initialDelay: const Duration(hours: 2),
          constraints: Constraints(networkType: NetworkType.connected),
          existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        );
      } else {
        await Workmanager().cancelByUniqueName(alertTask);
      }
      _scheduled = on;
    } catch (_) {
      // Ohne Hintergrundlauf prüft die App beim Öffnen.
    }
  }

  @override
  Future<bool> launchedFromNotification() async {
    try {
      await _init();
      return (await _plugin.getNotificationAppLaunchDetails())?.didNotificationLaunchApp ?? false;
    } catch (_) {
      return false;
    }
  }
}

/// Einstieg des Hintergrundlaufs. Android und iOS starten dafür eine eigene,
/// unsichtbare Instanz der App ohne Oberfläche; sie prüft die Alarme, zeigt
/// eine Mitteilung und endet wieder.
@pragma('vm:entry-point')
void alertBackgroundMain() {
  Workmanager().executeTask((task, input) async {
    DartPluginRegistrant.ensureInitialized();
    AppDb? db;
    final client = http.Client();
    try {
      db = await AppDb.open();
      // iOS gibt dem Lauf höchstens 30 Sekunden und beendet sonst die App.
      final limit = defaultTargetPlatform == TargetPlatform.iOS ? 22 : 120;
      final hits = await checkAlertsFromNet(db, client).timeout(Duration(seconds: limit));
      if (hits.isNotEmpty) {
        final device = SystemAlertDevice();
        // Ohne Erlaubnis bleibt der Alarm „ungemeldet“: Die App zeigt ihn
        // dann beim nächsten Öffnen selbst an.
        if (await device.allowed()) {
          await device.show(hits);
          PriceAlerts(db).markTold(hits, 1);
        }
      }
      return true;
    } catch (_) {
      // Kein Netz oder zu langsam: Android versucht es bald wieder, iOS beim
      // nächsten Lauf.
      return false;
    } finally {
      client.close();
      db?.db.close();
    }
  });
}
