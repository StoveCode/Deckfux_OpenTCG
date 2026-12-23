import 'package:flutter/foundation.dart';

/// Auf welchem Weg die App zum Nutzer kommt. Der Bau legt es fest:
///
///     flutter build ipa       --dart-define=FASSUNG=appstore
///     flutter build appbundle --dart-define=FASSUNG=play
///     flutter build apk       (ohne Angabe: GitHub, wie bisher)
///
/// Die Stores haben eigene Regeln: kein Bezahlweg an ihnen vorbei und kein
/// Update von außerhalb. Was sich je Fassung unterscheidet, steht hier und
/// nirgends sonst.
enum AppEdition {
  /// APK über GitHub. Das Verhalten ohne Angabe beim Bau.
  github,

  /// iPhone-App aus dem App Store.
  appStore,

  /// Android-App aus dem Play Store.
  playStore;

  /// Der Wert von `FASSUNG` beim Bau, leer ohne Angabe.
  static const built = String.fromEnvironment('FASSUNG');

  /// Liest den Wert von `FASSUNG`; null bei einem Tippfehler.
  static AppEdition? parse(String name) => switch (name) {
        '' || 'github' => github,
        'appstore' => appStore,
        'play' => playStore,
        _ => null,
      };

  /// Die Fassung dieses Baus. Wirft bei einem unbekannten Wert und bei
  /// einer Store-Fassung auf dem falschen System: Ein solcher Bau soll gar
  /// nicht erst starten, statt still als GitHub-Fassung in einen Store zu
  /// gehen.
  static AppEdition fromBuild({String name = built, TargetPlatform? platform}) {
    final edition = parse(name);
    if (edition == null) {
      throw ArgumentError.value(name, 'FASSUNG', 'bekannt sind appstore, play und github'); // l10n-ok
    }
    final wrong = switch (edition) {
      appStore => (platform ?? defaultTargetPlatform) != TargetPlatform.iOS,
      playStore => (platform ?? defaultTargetPlatform) != TargetPlatform.android,
      github => false,
    };
    if (wrong) {
      throw ArgumentError.value(name, 'FASSUNG', 'passt nicht zu diesem System'); // l10n-ok
    }
    return edition;
  }

  /// Der Store, aus dem Updates kommen; null bei der Fassung von GitHub.
  String? get store => switch (this) {
        appStore => 'App Store',
        playStore => 'Play Store',
        github => null,
      };

  /// Fragt die App selbst nach neuen Versionen und bietet die APK an? Im
  /// Play Store untersagt: Dort darf sich eine App nur über den Store
  /// aktualisieren. Auf dem iPhone gab es das nie.
  bool get selfUpdate => this == github;

  /// Zeigt die App den Link zu Ko-fi? In beiden Stores nicht: Geld darf dort
  /// nur über deren eigene Käufe fließen (Stoves Entscheidung vom 23.12.2026).
  bool get donations => this == github;

  /// Öffnet die App von sich aus, unsichtbar, Seiten von Cardmarket, um die
  /// Seltenheit von Yu-Gi-Oh-Versionen zu lernen (`RarityProbe`)? In beiden
  /// Stores nicht: Apple (Regel 5.2.2) und Google verlangen, dass eine App
  /// einen fremden Dienst nur so nutzt, wie dessen Bedingungen es erlauben,
  /// und eine Erlaubnis von Cardmarket liegt nicht vor. Dort lernt die App
  /// die Seltenheit nur, wenn man die Version im Reiter Cardmarket selbst
  /// öffnet.
  bool get backgroundLookup => this == github;

  /// Bleibt der Reiter Cardmarket bei Cardmarket? In beiden Stores ja: Führt
  /// ein Link aus der Seite heraus, öffnet ihn der Browser des Geräts. Sonst
  /// wäre die App ein freier Browser, und Apples Altersfreigabe verlangte
  /// die Angabe „Unrestricted Web Access“.
  bool get tabStaysOnSite => this != github;
}

/// Die Fassung, in der die App läuft: die des Baus. `main` prüft sie beim
/// Start mit [AppEdition.fromBuild]; Tests stellen sie um und zurück.
AppEdition appEdition = AppEdition.parse(AppEdition.built) ?? AppEdition.github;

/// Öffentliches Repository mit allem, was die App von Deckfux selbst lädt:
/// die Kartenhashes, die Datenschutzerklärung und, für die Fassung von
/// GitHub, die Versionen mit der APK. Der Code liegt woanders.
const downloadRepository = 'StoveCode/DeckFux';

/// Die Datenschutzerklärung. Beide Stores verlangen den Link in der App.
const privacyUrl = 'https://github.com/$downloadRepository/blob/main/PRIVACY.md';

/// Der Hinweis, den Wizards of the Coast für Fan-Inhalte verlangt, im
/// Wortlaut der „Fan Content Policy“ (company.wizards.com/en/legal/
/// fancontentpolicy, gelesen am 23.12.2026). Nur der Name vorn ist einzusetzen.
const wizardsNotice = 'Deckfux is unofficial Fan Content permitted under the Fan Content Policy. '
    'Not approved/endorsed by Wizards. Portions of the materials used are property of Wizards of the Coast. '
    '©Wizards of the Coast LLC.';
