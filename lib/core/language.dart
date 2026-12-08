import 'package:flutter/widgets.dart';

/// Sprache der Oberfläche. Kartennamen und Kartentexte richten sich nicht
/// danach, sondern weiter nach der Sprache der Karte.
enum AppLanguage {
  de('Deutsch'),
  en('English');

  const AppLanguage(this.label);

  /// Name der Sprache in ihr selbst. So steht sie überall zur Wahl.
  final String label;

  Locale get locale => Locale(name);

  static AppLanguage? parse(String? code) => switch (code) {
        'de' => AppLanguage.de,
        'en' => AppLanguage.en,
        _ => null,
      };
}

/// Die Sprache, in der die App gerade spricht. [AppSettings] setzt sie beim
/// Start und beim Wechsel; alles andere liest sie über [tr].
AppLanguage appLanguage = AppLanguage.de;

/// Text in der Sprache der Oberfläche, erst Deutsch, dann Englisch:
/// `tr('Abbrechen', 'Cancel')`. Gilt für alles, was die App zeigt, auch
/// Meldungen aus Diensten ohne BuildContext.
String tr(String de, String en) => appLanguage == AppLanguage.en ? en : de;

/// Zahl mit festen Nachkommastellen: Komma im Deutschen, Punkt im Englischen.
String formatNumber(num v, {int digits = 2}) {
  final s = v.toStringAsFixed(digits);
  return appLanguage == AppLanguage.en ? s : s.replaceAll('.', ',');
}

/// Ganze Zahl mit Tausendertrennung: „111.114“ oder „111,114“.
String formatCount(int v) {
  final digits = v.abs().toString();
  final out = StringBuffer(v < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(appLanguage == AppLanguage.en ? ',' : '.');
    out.write(digits[i]);
  }
  return out.toString();
}

/// Speicherplatz, gerundet: „640 KB“, „16 MB“, „1,5 GB“.
String formatBytes(int bytes) {
  if (bytes < 1000 * 1000) return '${(bytes / 1000).ceil()} KB';
  if (bytes < 1000 * 1000 * 1000) return '${(bytes / 1000000).round()} MB';
  return '${formatNumber(bytes / 1000000000, digits: 1)} GB';
}

/// Liest eine eingetippte Zahl, mit Komma oder Punkt.
double? parseNumber(String text) => double.tryParse(text.trim().replaceAll(',', '.'));

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _two(int v) => v.toString().padLeft(2, '0');

/// Datum: „03.12.2026“ oder „3 Dec 2026“.
String formatDate(DateTime d) => appLanguage == AppLanguage.en
    ? '${d.day} ${_months[d.month - 1]} ${d.year}'
    : '${_two(d.day)}.${_two(d.month)}.${d.year}';

/// Tag und Monat ohne Jahr: „03.12.“ oder „3 Dec“.
String formatDayMonth(DateTime d) =>
    appLanguage == AppLanguage.en ? '${d.day} ${_months[d.month - 1]}' : '${_two(d.day)}.${_two(d.month)}.';

/// Betrag oder Anteil mit Vorzeichen davor: Plus, oder das Minuszeichen der
/// Typografie. [text] ist der Betrag ohne Vorzeichen.
String signed(num v, String text) => v > 0 ? '+$text' : v < 0 ? '−$text' : text;

/// Anteil in Prozent: „12 %“ oder „12%“, unter zehn mit einer Nachkommastelle.
String formatPercent(double share) {
  final p = share.abs() * 100;
  final number = formatNumber(p, digits: p < 10 ? 1 : 0);
  return appLanguage == AppLanguage.en ? '$number%' : '$number\u00A0%';
}

/// Uhrzeit (24 Stunden): „14:05“.
String formatClock(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';

/// Datum mit Uhrzeit (24 Stunden): „03.12.2026 14:05“ oder „3 Dec 2026 14:05“.
String formatDateTime(DateTime d) => '${formatDate(d)} ${_two(d.hour)}:${_two(d.minute)}';

/// Baut alle Widgets neu, damit jeder Text die neue Sprache zeigt, auch
/// konstante Widgets und Seiten unter der obersten. Ihr Zustand bleibt.
void rebuildAllWidgets() {
  final root = WidgetsBinding.instance.rootElement;
  if (root == null) return;
  void visit(Element e) {
    e.markNeedsBuild();
    e.visitChildren(visit);
  }

  root.visitChildren(visit);
}
