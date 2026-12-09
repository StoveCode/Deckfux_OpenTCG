import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../data/app_db.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import 'cardmarket_tab.dart';

/// Fragt Cardmarket im Hintergrund, welche Seltenheit die Versionen einer
/// Yu-Gi-Oh-Karte haben (seit 1.21.4). Stove am 09.12.2026: Bei Yu-Gi-Oh
/// steht die Seltenheit im Titel jeder Cardmarket-Version („V.4 - Platinum
/// Secret Rare“); wird einem Exemplar eine Seltenheit gegeben, soll das im
/// Nachgang einmal abgefragt werden. Bis 1.21.3 lernte die App das nur,
/// wenn man jede Version im Cardmarket-Tab selbst öffnete.
///
/// Geöffnet werden nur die Produktseiten der Versionen, die zu einem
/// Eintrag mit Seltenheit gehören und deren Seltenheit die App noch nicht
/// kennt. Gelesen werden wie im Tab nur die Adresse, zu der Cardmarket
/// weiterleitet, und der Titel der Seite. Ein unsichtbarer Browser mit
/// denselben Cookies wie der Cardmarket-Tab, ein Pixel groß, unter den
/// Seiten der App, nur solange es etwas abzufragen gibt.
///
/// Cardmarket zeigt einem Browser ohne frische Bestätigung seine
/// Browserprüfung („Bestätigen Sie, dass Sie ein Mensch sind“, im Simulator
/// am 09.12.2026 gesehen). Die löst nur der Nutzer, im Cardmarket-Tab. Leitet
/// eine Seite deshalb nicht weiter, endet der Durchgang ohne Versuch zu
/// zählen, und der nächste kommt erst, nachdem der Cardmarket-Tab wieder
/// offen war ([cardmarketVisits]). Leitet sie weiter, ohne dass die Adresse
/// eine Seltenheit nennt, zählt das als Versuch, höchstens zwei je Version.
class RarityProbe extends StatefulWidget {
  const RarityProbe({
    super.key,
    required this.db,
    required this.session,
    required this.onLanded,
    this.paused = false,
    this.cardmarketVisits = 0,
  });

  final AppDb db;
  final ScanSession session;

  /// Wie [CardmarketNavigator.onProductLanded]: lernt aus Adresse und Titel.
  /// Gibt zurück, ob die Seite eine Seltenheit nannte.
  final bool Function(int idProduct, Uri landed, String? title) onLanded;

  /// Solange gescannt wird, ruht die Abfrage: Sie kostet Rechenzeit. Auch
  /// solange der Cardmarket-Tab offen ist; beim Verlassen geht es los.
  final bool paused;

  /// Wie oft der Cardmarket-Tab schon offen war (seit dem Start der App).
  final int cardmarketVisits;

  /// Meta-Eintrag: Produktnummer → Zahl der Versuche.
  static const triesKey = 'cm_rarity_probe';

  /// So oft wird eine Version höchstens geöffnet.
  static const maxTries = 2;

  /// Lernt aus der Seite, zu der Cardmarket ein Yu-Gi-Oh-Produkt
  /// weiterleitet, welche Seltenheit es hat, und stellt die Einträge dieser
  /// Seltenheit auf ihre Version um. Gibt zurück, ob etwas gelernt wurde.
  static bool learn(AppDb db, ScanSession session, int idProduct, Uri landed, String? title) {
    final name = db.db.select('SELECT name FROM products WHERE id_product = ? AND game = 3', [idProduct]);
    if (name.isEmpty) return false;
    final seen = CardmarketUrls.versionOf(landed, name.first['name'] as String, title: title);
    if (seen == null || session.rarities == null) return false;
    session.rarities!.learn(idProduct, seen.$1, seen.$2);
    session.matchRarities();
    return true;
  }

  @override
  State<RarityProbe> createState() => _RarityProbeState();
}

class _RarityProbeState extends State<RarityProbe> {
  WebViewController? _web;
  Timer? _soon;
  bool _running = false;

  /// Kein Browser auf dieser Plattform (etwa in Widget-Tests).
  bool _unavailable = false;

  /// Die Browserprüfung kam bei diesem Stand von [RarityProbe.cardmarketVisits].
  int? _blockedAt;
  int? _waitingFor;
  Completer<Uri?>? _landing;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_schedule);
    _schedule();
  }

  @override
  void didUpdateWidget(RarityProbe old) {
    super.didUpdateWidget(old);
    if ((old.paused && !widget.paused) || old.cardmarketVisits != widget.cardmarketVisits) _schedule();
  }

  @override
  void dispose() {
    widget.session.removeListener(_schedule);
    _soon?.cancel();
    super.dispose();
  }

  /// Nach einer Änderung der Bibliothek etwas warten: Oft kommen mehrere
  /// Karten hintereinander.
  void _schedule() {
    _soon?.cancel();
    _soon = Timer(const Duration(seconds: 8), _run);
  }

  Map<String, int> _tries() {
    try {
      return (jsonDecode(widget.db.meta(RarityProbe.triesKey) ?? '{}') as Map).map((k, v) => MapEntry('$k', v as int));
    } catch (_) {
      return {};
    }
  }

  List<int> _todo() {
    if (!activeGames.contains(Game.yugioh)) return const [];
    final tries = _tries();
    return [
      for (final id in widget.session.unknownVersions())
        if ((tries['$id'] ?? 0) < RarityProbe.maxTries) id,
    ];
  }

  Future<void> _run() async {
    if (_running || _unavailable || widget.paused || !mounted) return;
    if (_blockedAt != null && widget.cardmarketVisits <= _blockedAt!) return;
    final todo = _todo();
    if (todo.isEmpty) return;
    _running = true;
    var more = false;
    try {
      final WebViewController web;
      try {
        web = _web ??= _controller();
      } catch (_) {
        _unavailable = true;
        return;
      }
      setState(() {});
      for (final id in todo.take(12)) {
        if (!mounted || widget.paused) break;
        final url = await _open(web, id);
        if (!mounted) return;
        if (url == null) {
          // Keine Weiterleitung: Browserprüfung oder kein Netz.
          _blockedAt = widget.cardmarketVisits;
          break;
        }
        String? title;
        try {
          title = await web.getTitle();
        } catch (_) {}
        if (!mounted) return;
        if (!widget.onLanded(id, url, title)) {
          final tries = _tries();
          tries['$id'] = (tries['$id'] ?? 0) + 1;
          widget.db.setMeta(RarityProbe.triesKey, jsonEncode(tries));
        }
        await Future<void>.delayed(const Duration(seconds: 3));
      }
      more = todo.length > 12;
    } finally {
      _running = false;
      // Der Browser bleibt nicht liegen.
      if (mounted && _web != null) {
        unawaited(_web!.loadRequest(Uri.parse('about:blank')).catchError((_) {}));
        setState(() => _web = null);
      }
    }
    if (more && mounted && !widget.paused) _schedule();
  }

  Future<Uri?> _open(WebViewController web, int id) async {
    final landing = Completer<Uri?>();
    _waitingFor = id;
    _landing = landing;
    try {
      await web.loadRequest(CardmarketUrls.product(Game.yugioh, id));
      return await landing.future.timeout(const Duration(seconds: 20), onTimeout: () => null);
    } catch (_) {
      return null;
    } finally {
      _waitingFor = null;
      _landing = null;
    }
  }

  WebViewController _controller() => WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setNavigationDelegate(
      NavigationDelegate(
        onPageFinished: (url) {
          assert(() {
            debugPrint('Seltenheit abfragen: geladen $url'); // l10n-ok
            return true;
          }());
          final u = Uri.tryParse(url);
          final id = _waitingFor;
          final landing = _landing;
          // Solange noch die Adresse mit der Nummer offen ist (etwa die
          // Browserprüfung), weiter warten.
          if (u == null || id == null || landing == null || landing.isCompleted) return;
          if (u.queryParameters['idProduct'] == '$id') return;
          landing.complete(u);
        },
        onNavigationRequest: (r) {
          final u = Uri.tryParse(r.url);
          return u != null && const {'http', 'https', 'about', 'data', 'blob'}.contains(u.scheme)
              ? NavigationDecision.navigate
              : NavigationDecision.prevent;
        },
      ),
    );

  @override
  Widget build(BuildContext context) {
    final web = _web;
    if (web == null) return const SizedBox.shrink();
    return IgnorePointer(child: ExcludeSemantics(child: WebViewWidget(controller: web)));
  }
}
