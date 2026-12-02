import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/scan/camera_controls.dart';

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
}
