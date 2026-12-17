import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/scan/camera_controls.dart';
import 'package:tcg_collector/scan/print_code_boost.dart';

void main() {
  Widget host(Widget child) => MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(body: Stack(children: [Positioned(left: 8, right: 8, bottom: 8, child: child)])),
      );

  testWidgets('Zoom-Regler schaltet nichts selbst um, Auto-Zoom ist ein eigener Schalter', (tester) async {
    final zooms = <double>[];
    bool? auto;
    bool? af;
    var closed = false;
    await tester.pumpWidget(host(CameraPanel(
      zoom: 2.5,
      maxZoom: 5,
      autoZoom: true,
      onAutoZoom: (v) => auto = v,
      onZoom: zooms.add,
      onZoomEnd: (_) {},
      autoFocus: true,
      onAutoFocus: (v) => af = v,
      exposure: 0,
      minExposure: -2,
      maxExposure: 2,
      onExposure: (_) {},
      onClose: () => closed = true,
    )));
    expect(find.text('2,5×'), findsOneWidget);
    expect(find.text('Autofokus'), findsOneWidget);
    expect(find.byKey(const ValueKey('helligkeitsregler')), findsOneWidget);
    // Ziehen am Regler liefert Zoomwerte zwischen 1 und 5.
    await tester.drag(find.byKey(const ValueKey('zoomregler')), const Offset(-200, 0));
    expect(zooms, isNotEmpty);
    expect(zooms.every((z) => z >= 1 && z <= 5), isTrue);
    // Die beiden Schalter: erst Auto-Zoom, dann Autofokus.
    await tester.tap(find.byType(Switch).at(0));
    expect(auto, isFalse);
    await tester.tap(find.byType(Switch).at(1));
    expect(af, isFalse);
    await tester.tap(find.text('Fertig'));
    expect(closed, isTrue);
  });

  testWidgets('Ohne Zoom und mit fester Schärfe: Hinweise statt Regler', (tester) async {
    double? lens;
    await tester.pumpWidget(host(CameraPanel(
      zoom: 1,
      maxZoom: 1,
      autoZoom: true,
      onAutoZoom: (_) {},
      onZoom: (_) {},
      onZoomEnd: (_) {},
      autoFocus: false,
      onAutoFocus: (_) {},
      lens: 0.3,
      onLens: (v) => lens = v,
      onClose: () {},
    )));
    expect(find.byKey(const ValueKey('zoomregler')), findsNothing);
    expect(find.text('Diese Kamera kann nicht zoomen.'), findsOneWidget);
    expect(find.byKey(const ValueKey('helligkeitsregler')), findsNothing);
    expect(find.text('nah'), findsOneWidget);
    await tester.drag(find.byKey(const ValueKey('linsenregler')), const Offset(80, 0));
    expect(lens, isNotNull);
    expect(lens! > 0.3, isTrue);
  });

  testWidgets('Fokus-Quadrat erscheint an der Stelle und bleibt im Bild', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: SizedBox(
        width: 300,
        height: 400,
        child: Stack(children: const [FocusMarker(at: Offset(5, 390), bounds: Size(300, 400))]),
      ),
    ));
    final box = tester.getRect(find.byType(FocusMarker));
    expect(box.left, greaterThanOrEqualTo(0));
    expect(box.bottom, lessThanOrEqualTo(400));
    await tester.pump(const Duration(milliseconds: 1300));
  });

  test('Beschriftungen', () {
    expect(zoomLabel(2), '2×');
    expect(zoomLabel(2.5), '2,5×');
    expect(exposureLabel(0.02), '0');
    expect(exposureLabel(0.7), '+0,7');
    expect(exposureLabel(-1), '−1,0');
  });

  testWidgets('Lesbarkeit: Automatik aus, dann Schärfen, Kontrast und Streifen von Hand', (tester) async {
    ReadTuning? tuning;
    bool? fourK;
    Future<void> show() => tester.pumpWidget(host(SizedBox(
          height: 900,
          child: CameraPanel(
            zoom: 2,
            maxZoom: 5,
            autoZoom: true,
            onAutoZoom: (_) {},
            onZoom: (_) {},
            onZoomEnd: (_) {},
            autoFocus: true,
            onAutoFocus: (_) {},
            tuning: tuning,
            onTuning: (t) => tuning = t,
            highRes: fourK ?? false,
            onHighRes: (v) => fourK = v,
            onClose: () {},
          ),
        )));
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await show();
    expect(find.text('automatisch'), findsOneWidget);
    expect(find.byKey(const ValueKey('schaerfenregler')), findsNothing);
    // Vierter Schalter (oben steht 4K, dann Auto-Zoom und Autofokus):
    // Lesbarkeit. Aus heißt: von Hand, mit Schärfen mittel.
    await tester.tap(find.byType(Switch).at(3));
    expect(tuning, const ReadTuning());
    await show();
    expect(find.text('von Hand'), findsOneWidget);
    expect(find.text('mittel'), findsOneWidget);
    await tester.drag(find.byKey(const ValueKey('schaerfenregler')), const Offset(300, 0));
    expect(tuning!.sharpen, 3);
    await show();
    await tester.tap(find.text('Kontrast verstärken'));
    expect(tuning!.contrast, isTrue);
    await show();
    await tester.tap(find.textContaining('Nur der Streifen um'));
    expect(tuning!.strip, isTrue);
    await tester.tap(find.textContaining('Kamera in 4K'));
    expect(fourK, isTrue);
    expect(tester.takeException(), isNull);
  });

  test('Ohne Kamerazugriff verweist der Hinweis auf die Einstellungen des Handys, nicht auf die der App', () {
    expect(cameraMessage('CameraAccessDenied'), contains('in den Einstellungen des Handys'));
  });

  testWidgets('Akku sparen und 4K stehen oben im Feld, vor dem Zoom', (tester) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    bool? saver;
    await tester.pumpWidget(host(SizedBox(
      height: 900,
      child: CameraPanel(
        zoom: 2,
        maxZoom: 5,
        autoZoom: true,
        onAutoZoom: (_) {},
        onZoom: (_) {},
        onZoomEnd: (_) {},
        autoFocus: true,
        onAutoFocus: (_) {},
        onTuning: (_) {},
        saver: false,
        onSaver: (v) => saver = v,
        highRes: false,
        onHighRes: (_) {},
        onClose: () {},
      ),
    )));
    final saverRow = find.byKey(const ValueKey('feld-akku-sparen'));
    final top = tester.getTopLeft(find.text('Zoom')).dy;
    expect(tester.getTopLeft(saverRow).dy, lessThan(top));
    expect(tester.getTopLeft(find.textContaining('Kamera in 4K')).dy, lessThan(top));
    await tester.tap(saverRow);
    expect(saver, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Mehrere Karten: ohne Auto-Zoom, mit Fokusreihe, Selbst auslösen und voller Auflösung', (tester) async {
    bool? series, shoot, full;
    Widget panel({bool autoFocus = true}) => host(SizedBox(
          height: 700,
          child: CameraPanel(
            zoom: 1.5,
            maxZoom: 5,
            autoZoom: false,
            onZoom: (_) {},
            onZoomEnd: (_) {},
            autoFocus: autoFocus,
            onAutoFocus: (_) {},
            focusSeries: true,
            onFocusSeries: (v) => series = v,
            autoShoot: true,
            onAutoShoot: (v) => shoot = v,
            fullRes: true,
            fullResLabel: '48 MP',
            onFullRes: (v) => full = v,
            onClose: () {},
          ),
        ));
    await tester.pumpWidget(panel());
    expect(find.text('Auto'), findsOneWidget, reason: 'nur der Autofokus hat einen Auto-Schalter');
    expect(find.text('löst selbst aus, 48 MP'), findsOneWidget);
    await tester.tap(find.text('Fokusreihe: 2 Fotos mehr, oben und unten scharf'));
    await tester.tap(find.text('Selbst auslösen, wenn das Bild ruhig ist'));
    await tester.tap(find.text('Volle Auflösung, 48 MP'));
    expect((series, shoot, full), (false, false, false));
    // Ohne Autofokus gibt es keine Fokusreihe.
    await tester.pumpWidget(panel(autoFocus: false));
    expect(find.textContaining('Fokusreihe'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Anzeige neben dem Zahnrad nennt, was gilt', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: CameraStatus(
            zoom: 2.5,
            canZoom: true,
            autoZoom: true,
            autoFocus: false,
            tuning: const ReadTuning(sharpen: 3, contrast: true),
            highRes: true,
            exposure: 0.7,
            onTap: () {},
          ),
        ),
      ),
    ));
    final status = tester.widget<CameraStatus>(find.byType(CameraStatus));
    expect(status.summary,
        'Auto-Zoom 2,5×, Fokus fest, Lesbarkeit von Hand: Schärfen stark, Kontrast, 4K, Helligkeit +0,7');
    expect(find.text('2,5× A'), findsOneWidget);
    expect(find.text('MF'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('4K'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // Mit automatischer Helligkeit steht ein „A“ dabei.
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: CameraStatus(
          zoom: 1,
          canZoom: false,
          autoZoom: false,
          autoFocus: true,
          tuning: null,
          highRes: false,
          exposure: -0.6,
          autoExposure: true,
        ),
      ),
    ));
    expect(find.text('−0,6 A'), findsOneWidget);
    expect(tester.widget<CameraStatus>(find.byType(CameraStatus)).summary,
        'Autofokus, Lesbarkeit automatisch, Helligkeit automatisch −0,6');
  });

  test('Lesbarkeit von Hand wird gemerkt und wieder gelesen', () {
    const t = ReadTuning(sharpen: 1, contrast: true, strip: true);
    expect(ReadTuning.decode(t.encode()), t);
    expect(ReadTuning.decode(null), isNull);
    expect(ReadTuning.decode('9,0,0'), isNull);
    expect(ReadTuning.of(Boost.codeStrip).label, 'Kontrast, Streifen um den Code');
    expect(const ReadTuning(sharpen: 0).label, 'ohne Aufbereitung');
  });
}
