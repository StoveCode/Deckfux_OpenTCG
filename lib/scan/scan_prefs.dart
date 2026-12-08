import '../data/app_db.dart';
import 'print_code_boost.dart';

/// Die Schalter der Kamera im Scan, so wie der Scan sie in der Datenbank
/// ablegt. Der Scan stellt sie im Feld unter dem Kamera-Symbol, die
/// Einstellungen stellen dieselben Einträge unter „Scan“. Der Scan liest sie
/// bei jedem Start der Kamera, also auch nach dem Schließen der
/// Einstellungen.
class ScanPrefs {
  ScanPrefs(this._db);

  final AppDb _db;

  static const String autoZoomKey = 'scan_autozoom';
  static const String autoFocusKey = 'scan_autofocus';
  static const String autoExposureKey = 'scan_autohelligkeit';
  static const String tuningKey = 'scan_lesbarkeit';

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
}
