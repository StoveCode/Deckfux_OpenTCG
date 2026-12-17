import '../data/app_db.dart';
import 'print_code_boost.dart';

/// Die Schalter der Kamera im Scan, so wie der Scan sie in der Datenbank
/// ablegt. Der Scan stellt sie im Feld unter dem Regler-Symbol, die
/// Einstellungen stellen dieselben Einträge unter „Scan“. Der Scan liest sie
/// bei jedem Start der Kamera und übernimmt sie beim Zurück aus den
/// Einstellungen in die laufende Kamera.
class ScanPrefs {
  ScanPrefs(this._db);

  final AppDb _db;

  static const String autoZoomKey = 'scan_autozoom';
  static const String autoFocusKey = 'scan_autofocus';
  static const String autoExposureKey = 'scan_autohelligkeit';
  static const String tuningKey = 'scan_lesbarkeit';
  static const String fullResKey = 'multi_full_res';
  static const String autoShootKey = 'multi_selbst_ausloesen';
  static const String focusSeriesKey = 'multi_fokusreihe';

  /// Der Zoom stellt sich so ein, dass die Karte den Rahmen füllt. Ohne
  /// Eintrag an.
  bool get autoZoom => _db.meta(autoZoomKey) != '0';
  set autoZoom(bool on) => _db.setMeta(autoZoomKey, on ? '1' : '0');

  /// Die Kamera stellt laufend scharf. Ohne Eintrag an.
  bool get autoFocus => _db.meta(autoFocusKey) != '0';
  set autoFocus(bool on) => _db.setMeta(autoFocusKey, on ? '1' : '0');

  /// Die App misst die Karte im Rahmen und stellt die Helligkeit nach. Ohne
  /// Eintrag an.
  bool get autoExposure => _db.meta(autoExposureKey) != '0';
  set autoExposure(bool on) => _db.setMeta(autoExposureKey, on ? '1' : '0');

  /// Lesbarkeit der kleinen Schrift: automatisch (kein Eintrag) oder von
  /// Hand. Die Regler dazu stehen im Scan, hier nur der Schalter.
  ReadTuning? get tuning => ReadTuning.decode(_db.meta(tuningKey));
  bool get tuningAuto => tuning == null;
  set tuningAuto(bool on) => _db.setMeta(tuningKey, on ? null : (tuning ?? const ReadTuning()).encode());

  /// „Mehrere Karten“: Fotos in der vollen Auflösung des Sensors (48 MP),
  /// wenn die Kamera das kann. Ohne Eintrag an (seit 1.16.2; Stove am
  /// 08.12.2026: nur ein Foto, der Rest automatisch). Auf der Seite selbst
  /// steht es im Feld unter dem Einstell-Symbol (bis 1.19.0 der Knopf
  /// „48 MP“ neben dem Licht).
  bool get fullResolution => _db.meta(fullResKey) != '0';
  set fullResolution(bool on) => _db.setMeta(fullResKey, on ? '1' : '0');

  /// „Mehrere Karten“: Die App löst selbst aus, wenn das Bild ruhig ist
  /// (seit 1.20.0). Ohne Eintrag an.
  bool get autoShoot => _db.meta(autoShootKey) != '0';
  set autoShoot(bool on) => _db.setMeta(autoShootKey, on ? '1' : '0');

  /// „Mehrere Karten“: nach dem Foto zwei weitere mit dem Fokus oben und
  /// unten, für Karten, die im ersten unscharf waren (seit 1.20.0). Nur mit
  /// Autofokus. Ohne Eintrag an.
  bool get focusSeries => _db.meta(focusSeriesKey) != '0';
  set focusSeries(bool on) => _db.setMeta(focusSeriesKey, on ? '1' : '0');
}
