import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Unter welchem Namen die Schrift auf der Seite „Lizenzen“ steht.
const fontLicenseName = 'Zilla Slab';

/// Unter welchem Namen die Hinweise von Googles Texterkennung dort stehen.
const mlKitLicenseName = 'Google ML Kit';

bool _registered = false;

/// Meldet an, was auf der Seite „Lizenzen“ außer Flutter und den Paketen
/// stehen muss (deren Lizenzen sammelt Flutter beim Bau selbst ein):
///
/// - die Schrift Zilla Slab. Die SIL Open Font License verlangt, dass jede
///   Kopie der Schrift den Urheberhinweis und den Lizenztext mitbringt.
/// - die Hinweise zu den freien Bausteinen in Googles Texterkennung
///   (ML Kit). Google liefert sie als Datei `NOTICES` mit dem Paket für iOS
///   aus; hier liegt eine gepackte Kopie (Stand: MLKitCommon 14.0.0). Nach
///   einem Wechsel der ML-Kit-Version neu erzeugen, siehe RELEASING.md.
///
/// Gelesen wird beides erst, wenn jemand die Seite öffnet.
void registerExtraLicenses() {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [fontLicenseName], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  LicenseRegistry.addLicense(() async* {
    final packed = await rootBundle.load('assets/licenses/mlkit_notices.txt.gz');
    final text = utf8.decode(gzip.decode(packed.buffer.asUint8List(packed.offsetInBytes, packed.lengthInBytes)),
        allowMalformed: true);
    yield LicenseEntryWithLineBreaks(const [mlKitLicenseName], text);
  });
}
