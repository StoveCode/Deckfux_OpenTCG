/// Takt des Einzelscans: wie oft er ein Kamerabild liest. Die Texterkennung
/// ist das Teuerste am Scan (Stove, 17.12.2026: „die Erkennung zieht massig
/// Akku“). Ohne „Akku sparen“ gilt der Takt, der seit 1.0 gilt. Mit dem
/// Schalter liest der Scan eine neue Karte anfangs genauso zügig und danach
/// seltener, und er legt die Kamera schlafen, wenn eine Weile keine Karte
/// kam.
///
/// Gemessen am 17.12.2026 im Simulator (einzelscan_tempo_test, 54 Karten aus
/// Stoves Binderfotos in drei Lichtlagen, Karte bleibt nach dem Ergebnis
/// 1,5 s liegen): Die meiste Zeit bis zum Ergebnis ist Warten, nicht Lesen.
/// Mit festen 180 ms statt 60 ms brauchte der Scan bis zum Ergebnis 1474
/// statt 4728 Aufrufe der Texterkennung bei gleichem Ergebnis und im Mittel
/// gleicher Zeit (3,5 s gegen 3,4 s); nur die leichten Karten kamen später
/// (Median 1,3 s statt 0,55 s). Darum die ersten Bilder einer Karte im
/// alten Takt. Im Leerlauf seltener nachzusehen (950 ms) kostete bis zu
/// 0,6 s, bis eine neue Karte bemerkt wird, und spart kaum: Dort bleibt es
/// beim alten Takt, dafür ruht die Kamera nach einer Weile ganz.
class ScanPace {
  const ScanPace._();

  /// Mindestabstand zwischen zwei gelesenen Bildern.
  ///
  /// [idle]: Seit einer Weile liegt nichts Lesbares im Rahmen.
  /// [lingering]: Die eben behandelte Karte liegt noch da. Bis sie weg ist,
  /// geschieht nichts; es reicht nachzusehen, ob sie noch liegt.
  /// [reads]: So viele Bilder der Karte im Rahmen sind schon gelesen.
  static Duration gap({required bool saver, required bool idle, bool lingering = false, int reads = 0}) {
    if (idle) return normalIdle;
    if (!saver) return normalActive;
    if (lingering) return saverLingering;
    return reads < saverBurst ? normalActive : saverActive;
  }

  static const Duration normalActive = Duration(milliseconds: 60);
  static const Duration normalIdle = Duration(milliseconds: 350);

  /// Mit „Akku sparen“: Die ersten Bilder einer Karte liest der Scan im
  /// alten Takt (leichte Karten sind dann schon erkannt), danach fünfmal je
  /// Sekunde; liegt die behandelte Karte noch da, dreimal. Die Werte liegen
  /// knapp unter dem Vielfachen eines Kamerabilds bei 15 Bildern je Sekunde
  /// (66,7 ms): Sonst entschiede das Zittern der Kamera, ob das dritte oder
  /// das vierte Bild gelesen wird.
  static const int saverBurst = 6;
  static const Duration saverActive = Duration(milliseconds: 180);
  static const Duration saverLingering = Duration(milliseconds: 320);

  /// Mit „Akku sparen“ liefert die Kamera halb so viele Bilder: Der Scan
  /// liest auch ohne den Schalter höchstens jedes zweite.
  static const int saverFps = 15;

  /// Mit „Akku sparen“ sieht der Scan in diesem Abstand nach, ob seit dem
  /// letzten Mal eine Karte kam oder jemand etwas bedient hat.
  static const Duration restCheck = Duration(seconds: 5);

  /// So oft in Folge war nichts los, dann ruht die Kamera, und das Handy
  /// darf sich wieder von selbst sperren: nach 45 bis 50 Sekunden.
  static const int restAfterChecks = 9;

  /// Wie oft in Folge nichts los war, nach einer weiteren Prüfung. [busy]:
  /// Seit der letzten Prüfung kam eine Karte, oder eine Rückfrage oder Suche
  /// ist offen.
  static int quietChecks(int before, {required bool busy}) => busy ? 0 : before + 1;

  /// Ob die Kamera jetzt ruhen soll.
  static bool shouldRest(int quietChecks) => quietChecks >= restAfterChecks;
}
