import 'dart:io';

import 'package:flutter/services.dart';

/// Fotos in der vollen Auflösung des Sensors (48 MP beim iPhone 14 Pro) für
/// die Seite „Mehrere Karten“. Der Druckcode einer Karte ist im Foto dann
/// doppelt so hoch wie mit 12 MP. Geht nur unter iOS, über die angepasste
/// Kamera in third_party/camera_avfoundation.
class FullPhoto {
  const FullPhoto._();

  static const _channel = MethodChannel('deckfux/camera_photo');

  /// Schalter in der Datenbank: '1' an.
  static const String metaKey = 'multi_full_res';

  /// Mehr Bildpunkte als ein Foto mit 12 MP (4032 mal 3024) und etwas
  /// Spielraum: Erst dann ist volle Auflösung ein Gewinn.
  static const int _usual = 12500000;

  /// Kann das Gerät das grundsätzlich? Ob die Kamera es kann, sagt
  /// [largestPhoto] nach ihrem Start.
  static bool get supported => Platform.isIOS;

  /// Gilt für die Kamera, die danach eingerichtet wird.
  static Future<void> apply(bool on) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>('setFullResolution', on);
    } catch (_) {
      // Ohne die angepasste Kamera bleibt es bei der üblichen Größe.
    }
  }

  /// Bildpunkte des größten Fotos der zuletzt eingerichteten Kamera, wenn
  /// das mehr sind als bei 12 MP. Sonst null.
  static Future<int?> largestPhoto() async {
    if (!supported) return null;
    try {
      final size = await _channel.invokeListMethod<int>('largestPhotoSize');
      if (size == null || size.length != 2) return null;
      final pixels = size[0] * size[1];
      return pixels > _usual ? pixels : null;
    } catch (_) {
      return null;
    }
  }

  /// „48 MP“ für die Anzeige.
  static String label(int pixels) => '${(pixels / 1000000).round()} MP';
}
