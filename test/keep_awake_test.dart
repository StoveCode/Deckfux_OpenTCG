// Bildschirm wach: Solange etwas den Bildschirm anhält, setzt die App den
// Schalter des Geräts regelmäßig neu und hält fest, wenn das Gerät ihn
// zwischendurch verloren hatte.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/keep_awake.dart';

void main() {
  const device = MethodChannel('tcg_collector/wach');

  /// Was beim Gerät ankam, und was es antwortet.
  late List<String> calls;
  late bool flag;
  late List<String> lines;

  void connect(WidgetTester tester) {
    calls = [];
    flag = false;
    lines = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, (call) async {
      switch (call.method) {
        case 'set':
          flag = call.arguments as bool;
          calls.add('set $flag');
          return null;
        case 'wach':
          calls.add('wach');
          return flag;
        case 'sparmodus':
          return true;
      }
      return null;
    });
    // Ohne die Uhrzeit vorn.
    KeepAwake.record = (line) => lines.add(line.substring(20));
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, null);
      KeepAwake.record = null;
    });
  }

  testWidgets('Der Schalter wird regelmäßig neu gesetzt, bis der letzte loslässt', (tester) async {
    connect(tester);
    await KeepAwake.hold('Zähler');
    expect(calls, ['set true']);
    expect(KeepAwake.active, isTrue);
    await tester.pump(KeepAwake.watchEvery);
    expect(calls, ['set true', 'wach', 'set true']);
    await tester.pump(KeepAwake.watchEvery);
    expect(calls, hasLength(5));
    expect(lines, ['an Zähler sparmodus=ja'], reason: 'der Schalter stand jedes Mal noch');

    // Ein zweiter hält mit: kein zweiter Takt, und der erste Halt bleibt.
    await KeepAwake.hold('Auftrag');
    await KeepAwake.release('Auftrag fertig');
    expect(KeepAwake.active, isTrue);
    expect(flag, isTrue);
    calls.clear();
    await tester.pump(KeepAwake.watchEvery);
    expect(calls, ['wach', 'set true']);

    await KeepAwake.release('zu');
    expect(flag, isFalse);
    expect(KeepAwake.active, isFalse);
    calls.clear();
    await tester.pump(KeepAwake.watchEvery * 3);
    expect(calls, isEmpty, reason: 'danach fragt und setzt niemand mehr');
    expect(lines, ['an Zähler sparmodus=ja', 'dazu Auftrag', 'weniger Auftrag fertig', 'aus zu']);
    // Ein Loslassen zu viel schadet nicht.
    await KeepAwake.release();
    expect(KeepAwake.active, isFalse);
  });

  testWidgets('Hat das Gerät den Schalter verloren, steht er nach dem nächsten Blick wieder, und es ist notiert',
      (tester) async {
    connect(tester);
    await tester.pumpWidget(const MaterialApp(home: KeepAwakeWhile(on: true, name: 'Zähler', child: SizedBox())));
    await tester.pump();
    expect(flag, isTrue);
    // Etwas außerhalb der App setzt den Schalter zurück.
    flag = false;
    await tester.pump(KeepAwake.watchEvery);
    expect(flag, isTrue);
    expect(lines, ['an Zähler sparmodus=ja', 'verloren']);

    // Im Hintergrund lässt die App los, vorn hält sie wieder.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(flag, isFalse);
    calls.clear();
    await tester.pump(KeepAwake.watchEvery * 2);
    expect(calls, isEmpty);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(flag, isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(flag, isFalse);
    expect(lines, [
      'an Zähler sparmodus=ja',
      'verloren',
      'aus Zähler inactive',
      'an Zähler sparmodus=ja',
      'aus Zähler zu',
    ]);
  });
}
