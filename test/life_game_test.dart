// Die Regeln des Zählers für Lebenspunkte: Startleben je Format, Verlauf,
// Rückgängig, Marken, Commander-Schaden und was gespeichert bleibt.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/play/life_game.dart';
import 'package:tcg_collector/scan/frame_reading.dart';

void main() {
  final t0 = DateTime(2026, 12, 18, 20);
  DateTime at(int seconds) => t0.add(Duration(seconds: seconds));

  tearDown(() => activeGames = Game.values);

  test('Startleben folgt dem Format und der Spielerzahl', () {
    expect(LifeGame(LifeFormat.classic).players.map((p) => p.life), [20, 20]);
    expect(LifeGame(LifeFormat.edh, players: 4).players.map((p) => p.life), [40, 40, 40, 40]);
    // Brawl: 25 zu zweit, 30 ab drei Spielern.
    expect(LifeGame(LifeFormat.brawl).players.first.life, 25);
    expect(LifeGame(LifeFormat.brawl, players: 3).players.first.life, 30);
    expect(LifeGame(LifeFormat.duel).players.map((p) => p.life), [8000, 8000]);
    expect(LifeGame(LifeFormat.speed).players.first.life, 4000);
    // Von Hand gewählt gilt, was gewählt ist.
    expect(LifeGame(LifeFormat.classic, startLife: 30).players.first.life, 30);
    // Yu-Gi-Oh spielt immer zu zweit, Magic mit zwei bis sechs.
    expect(LifeGame(LifeFormat.duel, players: 4).players, hasLength(2));
    expect(LifeGame(LifeFormat.edh, players: 9).players, hasLength(6));
    expect(LifeGame(LifeFormat.edh, players: 1).players, hasLength(2));
  });

  test('Das Format eines Decks bestimmt das Zählformat', () {
    expect(LifeFormat.forDeck(Game.magic, 'commander'), LifeFormat.edh);
    expect(LifeFormat.forDeck(Game.magic, 'brawl'), LifeFormat.brawl);
    for (final key in ['standard', 'pioneer', 'modern', 'legacy', 'vintage', 'pauper', 'limited', null]) {
      expect(LifeFormat.forDeck(Game.magic, key), LifeFormat.classic, reason: '$key');
    }
    expect(LifeFormat.forDeck(Game.yugioh, 'speed'), LifeFormat.speed);
    for (final key in ['advanced', 'traditional', 'goat', 'edison', null]) {
      expect(LifeFormat.forDeck(Game.yugioh, key), LifeFormat.duel, reason: '$key');
    }
    // Ein Schlüssel des anderen Spiels zählt nicht.
    expect(LifeFormat.forDeck(Game.yugioh, 'commander'), LifeFormat.duel);
  });

  test('Schnelle Tipps stehen als eine Änderung im Verlauf', () {
    final g = LifeGame(LifeFormat.classic);
    g.change(0, -1, now: at(0));
    g.change(0, -1, now: at(1));
    g.change(0, -1, now: at(2));
    expect(g.players[0].life, 17);
    expect(g.log, hasLength(1));
    expect(g.log.single.delta, -3);
    expect(g.log.single.after, 17);
    expect(g.pending(0, at(3)), -3);
    expect(g.pending(0, at(5)), isNull, reason: 'nach zwei Sekunden steht die Änderung fest');
    expect(g.pending(1, at(3)), isNull);
    // Später, oder bei einem anderen Spieler, beginnt eine neue Zeile.
    g.change(0, -1, now: at(10));
    g.change(1, 2, now: at(10));
    expect(g.log.map((e) => (e.player, e.delta, e.after)), [(0, -3, 17), (0, -1, 16), (1, 2, 22)]);
    // Hin und zurück hebt sich auf und hinterlässt keine Zeile.
    g.change(1, 1, now: at(20));
    g.change(1, -1, now: at(21));
    expect(g.log, hasLength(3));
    expect(g.players[1].life, 22);
  });

  test('Rückgängig nimmt die letzte Änderung ganz zurück', () {
    final g = LifeGame(LifeFormat.edh, players: 4);
    expect(g.undo(), isFalse);
    g.change(0, -5, now: at(0));
    g.mark(0, LifeMark.poison, 2, now: at(10));
    g.commanderHit(0, 2, 7, now: at(20));
    expect(g.players[0].life, 28);
    expect(g.players[0].commander, {2: 7});
    expect(g.untouched, isFalse);

    expect(g.undo(), isTrue);
    expect(g.players[0].life, 35, reason: 'der Commander-Schaden gibt auch das Leben zurück');
    expect(g.players[0].commander, isEmpty);
    expect(g.undo(), isTrue);
    expect(g.players[0].mark(LifeMark.poison), 0);
    expect(g.undo(), isTrue);
    expect(g.players[0].life, 40);
    expect(g.untouched, isTrue);
  });

  test('Verloren: kein Leben, zehn Gift oder 21 Schaden desselben Commanders', () {
    final edh = LifeGame(LifeFormat.edh, players: 4);
    expect(edh.lost(0), isFalse);
    edh.commanderHit(0, 1, 20, now: at(0));
    edh.commanderHit(0, 2, 10, now: at(10));
    expect(edh.players[0].life, 10);
    expect(edh.lost(0), isFalse, reason: '30 Schaden, aber von zwei Commandern');
    edh.commanderHit(0, 1, 1, now: at(20));
    expect(edh.players[0].worstCommander, 21);
    expect(edh.lost(0), isTrue);

    edh.mark(1, LifeMark.poison, 9, now: at(30));
    expect(edh.lost(1), isFalse);
    edh.mark(1, LifeMark.poison, 1, now: at(40));
    expect(edh.lost(1), isTrue);

    // Brawl kennt keinen Commander-Schaden, die Steuer aber schon.
    expect(LifeFormat.brawl.commanderDamage, isFalse);
    expect(LifeFormat.brawl.commander, isTrue);

    // Magic: Das Leben darf unter null fallen.
    final classic = LifeGame(LifeFormat.classic);
    classic.change(0, -25, now: at(0));
    expect(classic.players[0].life, -5);
    expect(classic.lost(0), isTrue);
    // Marken fallen nie unter null.
    classic.mark(1, LifeMark.energy, -3, now: at(0));
    expect(classic.players[1].mark(LifeMark.energy), 0);
    expect(classic.log, hasLength(1));
  });

  test('Mehr und weniger Spieler: Die Stände bleiben, mit dem letzten Platz geht, was an ihm hing', () {
    final g = LifeGame(LifeFormat.edh, players: 4);
    g.change(0, -3, now: at(0));
    g.commanderHit(1, 3, 5, now: at(10));
    g.commanderHit(3, 0, 7, now: at(20));
    g.mark(3, LifeMark.poison, 2, now: at(30));

    g.setPlayers(6);
    expect(g.players.map((p) => p.life), [37, 35, 40, 33, 40, 40]);
    expect(g.log, hasLength(4));

    g.setPlayers(3);
    expect(g.players.map((p) => p.life), [37, 35, 40], reason: 'das Leben bleibt abgezogen');
    // Der Commander von Platz 4 ist fort: Sein Schaden zählt nicht mehr auf
    // die 21, und im Verlauf steht nur noch, was die Verbliebenen betrifft.
    expect(g.players[1].commander, isEmpty);
    expect(g.log.map((e) => (e.player, e.kind)), [(0, 'life')]);
    expect(g.undo(), isTrue);
    expect(g.players[0].life, 40);

    // Zwei bis sechs, und Yu-Gi-Oh bleibt zu zweit.
    g.setPlayers(1);
    expect(g.players, hasLength(2));
    g.setPlayers(9);
    expect(g.players, hasLength(6));
    final duel = LifeGame(LifeFormat.duel)..setPlayers(4);
    expect(duel.players, hasLength(2));
  });

  test('Yu-Gi-Oh: Life Points enden bei null, Halbieren rundet auf', () {
    final g = LifeGame(LifeFormat.duel);
    g.change(1, -1500, now: at(0), merge: false);
    g.change(1, -1500, now: at(1), merge: false);
    expect(g.players[1].life, 5000);
    expect(g.log, hasLength(2), reason: 'der Rechner fasst nichts zusammen');
    g.halve(1, now: at(2));
    expect(g.players[1].life, 2500);
    g.change(1, -1, now: at(3), merge: false);
    g.halve(1, now: at(4));
    expect(g.players[1].life, 1250, reason: '2499 halbiert: 1249,5, aufgerundet');
    g.change(1, -9000, now: at(5), merge: false);
    expect(g.players[1].life, 0);
    expect(g.log.last.delta, -1250, reason: 'im Verlauf steht, was wirklich abging');
    expect(g.lost(1), isTrue);
    expect(g.lost(0), isFalse);
    final lines = g.log.length;
    g.halve(1, now: at(6));
    expect(g.log, hasLength(lines));
    expect(g.nameOf(0), 'Du');
    expect(g.nameOf(1), 'Gegner');
  });

  group('gespeichert', () {
    late AppDb db;

    setUp(() => db = AppDb.at('${Directory.systemTemp.createTempSync('leben').path}/t.sqlite'));

    test('Stand, Namen, Marken und Verlauf überleben das Schließen', () {
      final a = LifeCounter(db);
      expect(a.game, Game.magic);
      expect(a.current.format, LifeFormat.classic);
      a.start(LifeFormat.edh, players: 4);
      a.apply((g) {
        g.players[1].name = 'Anna';
        g.change(0, -3, now: at(0));
        g.mark(0, LifeMark.tax, 2, now: at(10));
        g.commanderHit(3, 1, 5, now: at(20));
      });
      a.show(Game.yugioh);
      a.apply((g) {
        g.change(1, -2000, now: at(30), merge: false);
        g.counter = 3;
      });

      final b = LifeCounter(db);
      expect(b.game, Game.yugioh);
      expect(b.current.players.map((p) => p.life), [8000, 6000]);
      expect(b.current.counter, 3);
      final edh = b.of(Game.magic);
      expect(edh.format, LifeFormat.edh);
      expect(edh.players.map((p) => p.life), [37, 40, 40, 35]);
      expect(edh.nameOf(1), 'Anna');
      expect(edh.nameOf(0), 'Spieler 1');
      expect(edh.players[0].mark(LifeMark.tax), 2);
      expect(edh.players[3].commander, {1: 5});
      expect(edh.log.map((e) => (e.player, e.kind, e.delta, e.after)), [
        (0, 'life', -3, 37),
        (0, 'tax', 2, 2),
        (3, 'cmd:1', 5, 5),
      ]);
      expect(edh.log.last.from, 1);
      expect(edh.log.first.at, at(0));
      // Auch nach dem Laden lässt sich die letzte Änderung zurücknehmen.
      b.show(Game.magic);
      b.undo();
      expect(b.current.players[3].life, 40);
    });

    test('Ein neues Spiel behält die Namen auf ihren Plätzen', () {
      final c = LifeCounter(db);
      c.start(LifeFormat.edh, players: 3);
      c.apply((g) {
        g.players[0].name = 'Stove';
        g.players[2].name = 'Ben';
        g.change(0, -7, now: at(0));
      });
      c.start(LifeFormat.classic, players: 2);
      expect(c.current.players.map((p) => p.name), ['Stove', '']);
      expect(c.current.players.map((p) => p.life), [20, 20]);
      expect(c.current.untouched, isTrue);
    });

    test('Spielerzahl: Ein unberührtes Spiel beginnt passend neu, ein laufendes behält die Stände', () {
      final counter = LifeCounter(db)..start(LifeFormat.brawl);
      expect(counter.current.players.map((p) => p.life), [25, 25]);
      // Brawl: ab drei Spielern 30 Leben.
      counter.setPlayers(3);
      expect(counter.current.players.map((p) => p.life), [30, 30, 30]);
      counter.setPlayers(2);
      expect(counter.current.players.map((p) => p.life), [25, 25]);

      // Von Hand gewähltes Startleben bleibt.
      counter.start(LifeFormat.classic, startLife: 30);
      counter.setPlayers(4);
      expect(counter.current.players.map((p) => p.life), [30, 30, 30, 30]);

      // Im laufenden Spiel kommt der Neue mit dem Startleben dazu.
      counter.apply((g) => g.change(1, -6, now: at(0)));
      counter.setPlayers(5);
      expect(counter.current.players.map((p) => p.life), [30, 24, 30, 30, 30]);
      expect(counter.current.log, hasLength(1));
    });

    test('Formatwechsel: die übliche Spielerzahl folgt dem Format, eine eigene bleibt', () {
      final counter = LifeCounter(db);
      counter.apply((g) => g.players[0].name = 'Mara');
      counter.changeFormat(LifeFormat.edh);
      expect(counter.current.players.map((p) => p.life), [40, 40, 40, 40]);
      expect(counter.current.players[0].name, 'Mara', reason: 'Namen bleiben auf ihren Plätzen');
      counter.changeFormat(LifeFormat.classic);
      expect(counter.current.players.map((p) => p.life), [20, 20]);

      counter.setPlayers(3);
      counter.changeFormat(LifeFormat.brawl);
      expect(counter.current.players.map((p) => p.life), [30, 30, 30]);
      counter.changeFormat(LifeFormat.edh);
      expect(counter.current.players, hasLength(3));

      counter.show(Game.yugioh);
      counter.changeFormat(LifeFormat.speed);
      expect(counter.current.players.map((p) => p.life), [4000, 4000]);
    });

    test('Unlesbares beginnt von vorn, und ein abgewähltes Spiel steht nicht vorn', () {
      db.setMeta('life_counter', '{"game":"magic","magic":{"players":"kaputt"},"yugioh":17}');
      final c = LifeCounter(db);
      expect(c.of(Game.magic).players.map((p) => p.life), [20, 20]);
      expect(c.of(Game.yugioh).players.map((p) => p.life), [8000, 8000]);
      db.setMeta('life_counter', 'kein JSON');
      expect(LifeCounter(db).current.players, hasLength(2));

      activeGames = const [Game.yugioh];
      expect(c.game, Game.yugioh);
      expect(c.current.format, LifeFormat.duel);
    });
  });
}
