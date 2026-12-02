import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/app_theme.dart';
import '../scan/frame_reading.dart';

/// Adressen der Cardmarket-Webseite. Die App liest und steuert dort nichts,
/// sie zeigt die Seite nur an.
class CardmarketUrls {
  const CardmarketUrls._();

  static const _base = 'https://www.cardmarket.com/de';

  static Uri home(Game game) => Uri.parse('$_base/${game.cardmarketPath}');

  /// Produktseite über die Produktnummer aus den Cardmarket-Dateien.
  static Uri product(Game game, int idProduct) =>
      Uri.parse('$_base/${game.cardmarketPath}/Products?idProduct=$idProduct');

  /// Suche nach einem Kartennamen, für Karten ohne festgelegte Version.
  static Uri search(Game game, String name) => Uri.parse('$_base/${game.cardmarketPath}/Products/Search')
      .replace(queryParameters: {'searchString': name});

  /// Version und Seltenheit aus der Adresse einer Yu-Gi-Oh-Produktseite.
  /// Cardmarket hängt sie an den Namen, wenn es mehrere Versionen gibt:
  /// …/Products/Singles/Justice-Hunters/LollipoYummy-V1-Ultra-Rare.
  static (int, String)? versionOf(Uri url) {
    if (!url.path.contains('/YuGiOh/Products/Singles/')) return null;
    final m = RegExp(r'-V(\d{1,2})-([A-Za-z][A-Za-z0-9-]*)$').firstMatch(url.pathSegments.last);
    if (m == null) return null;
    final rarity = m.group(2)!.split('-').where((w) => w.isNotEmpty).join(' ').replaceAll('Collectors ', "Collector's ");
    return (int.parse(m.group(1)!), rarity);
  }

  static Uri wants(Game game) => Uri.parse('$_base/${game.cardmarketPath}/Wants');
  static Uri purchases(Game game) => Uri.parse('$_base/${game.cardmarketPath}/Orders/Purchases');
  static Uri sales(Game game) => Uri.parse('$_base/${game.cardmarketPath}/Orders/Sales');
}

/// Verbindet andere Bereiche der App mit dem Cardmarket-Tab.
class CardmarketNavigator extends ChangeNotifier {
  Uri? _pending;

  /// Wird von der App gesetzt und wechselt auf den Cardmarket-Tab.
  VoidCallback? onShowTab;

  /// Meldet, welche Version und Seltenheit Cardmarket zu einer Produktnummer
  /// zeigt. Das steht in keiner Datei von Cardmarket, nur auf der Seite.
  void Function(int idProduct, int version, String rarity)? onVersionSeen;

  /// Meldet die Links einer Yu-Gi-Oh-Seite, die der Nutzer gerade ansieht.
  /// Links auf Produkte nennen Version und Seltenheit, siehe
  /// `learnVersionsFromLinks`.
  void Function(List<String> links)? onLinksSeen;

  /// Geht im eingebetteten Browser eine Seite zurück, falls möglich.
  Future<bool> Function()? goBack;

  Uri? takePending() {
    final u = _pending;
    _pending = null;
    return u;
  }

  void open(Uri url) {
    _pending = url;
    notifyListeners();
    onShowTab?.call();
  }
}

class CardmarketTab extends StatefulWidget {
  const CardmarketTab({super.key, required this.navigator});

  final CardmarketNavigator navigator;

  @override
  State<CardmarketTab> createState() => _CardmarketTabState();
}

class _CardmarketTabState extends State<CardmarketTab> {
  late final WebViewController _web;
  int _progress = 0;
  String? _error;
  Uri _current = CardmarketUrls.home(Game.magic);
  Game _game = Game.magic;
  bool _loadedOnce = false;

  /// Die App hat eine Produktseite über ihre Nummer geöffnet und wartet auf
  /// die Adresse, zu der Cardmarket weiterleitet.
  int? _awaitingProduct;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) => setState(() {
            _error = null;
            _current = Uri.tryParse(url) ?? _current;
          }),
          onProgress: (p) => setState(() => _progress = p),
          onPageFinished: (url) {
            setState(() {
              _progress = 100;
              _current = Uri.tryParse(url) ?? _current;
            });
            _noteVersion(_current);
            _noteLinks(_current);
          },
          onNavigationRequest: (r) {
            // Mail-, Telefon- und App-Links kann die eingebettete Seite nicht öffnen.
            final u = Uri.tryParse(r.url);
            if (u != null && !const {'http', 'https', 'about', 'data', 'blob'}.contains(u.scheme)) {
              launchUrl(u, mode: LaunchMode.externalApplication);
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onWebResourceError: (e) {
            if (e.isForMainFrame ?? true) {
              setState(() => _error = e.description);
            }
          },
        ),
      );
    widget.navigator.addListener(_onRequest);
    widget.navigator.goBack = () async {
      if (!_loadedOnce || !await _web.canGoBack()) return false;
      await _web.goBack();
      return true;
    };
    _onRequest();
  }

  @override
  void dispose() {
    widget.navigator.removeListener(_onRequest);
    widget.navigator.goBack = null;
    super.dispose();
  }

  void _onRequest() {
    final url = widget.navigator.takePending();
    if (url != null) {
      // Die Auswahl des Spiels folgt der Seite, die ein anderer Bereich öffnet.
      for (final g in Game.values) {
        if (url.pathSegments.contains(g.cardmarketPath)) _game = g;
      }
      _load(url);
    }
  }

  /// Leitet Cardmarket eine über ihre Nummer geöffnete Produktseite auf die
  /// Adresse mit Version und Seltenheit weiter, merkt sich die App beides.
  /// Solange noch die Adresse mit der Nummer offen ist (etwa die
  /// Browserprüfung von Cardmarket), wartet sie weiter.
  void _noteVersion(Uri url) {
    final id = _awaitingProduct;
    if (id == null || url.queryParameters['idProduct'] == '$id') return;
    _awaitingProduct = null;
    final v = CardmarketUrls.versionOf(url);
    if (v != null) widget.navigator.onVersionSeen?.call(id, v.$1, v.$2);
  }

  /// Liest die Produktlinks der Seite, die gerade zu sehen ist. Die Seite
  /// selbst ruft die App nicht ab; sie liest nur, was der Nutzer geöffnet hat.
  Future<void> _noteLinks(Uri url) async {
    final report = widget.navigator.onLinksSeen;
    if (report == null || !url.path.contains('/YuGiOh/')) return;
    try {
      final raw = await _web.runJavaScriptReturningResult(
        "JSON.stringify(Array.from(document.querySelectorAll('a[href*=\"/Products/Singles/\"]'))"
        ".map(function (a) { return a.getAttribute('href'); }))",
      );
      // Android liefert den Text noch einmal in Anführungszeichen.
      Object? decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is String) decoded = jsonDecode(decoded);
      if (decoded is List) report([for (final h in decoded) if (h is String) h]);
    } catch (_) {
      // Seite noch nicht fertig oder ohne Links: nichts zu merken.
    }
  }

  void _load(Uri url) {
    _awaitingProduct = int.tryParse(url.queryParameters['idProduct'] ?? '');
    _loadedOnce = true;
    setState(() {
      _current = url;
      _error = null;
      _progress = 0;
    });
    _web.loadRequest(url);
  }

  Future<void> _openExternally() async {
    final ok = await launchUrl(_current, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Der Browser ließ sich nicht öffnen.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cardmarket'),
        actions: [
          IconButton(
            tooltip: 'Zurück',
            icon: const Icon(Icons.arrow_back),
            onPressed: () async {
              if (await _web.canGoBack()) await _web.goBack();
            },
          ),
          IconButton(
            tooltip: 'Neu laden',
            icon: const Icon(Icons.refresh),
            onPressed: _loadedOnce ? _web.reload : null,
          ),
          IconButton(
            tooltip: 'Im Browser öffnen',
            icon: const Icon(Icons.open_in_browser),
            onPressed: _openExternally,
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(3),
          child: _loadedOnce && _progress < 100
              ? LinearProgressIndicator(value: _progress / 100)
              : const SizedBox(height: 3),
        ),
      ),
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                SegmentedButton<Game>(
                  showSelectedIcon: false,
                  segments: [
                    for (final g in Game.values) ButtonSegment(value: g, label: SegmentLabel(g.label)),
                  ],
                  selected: {_game},
                  onSelectionChanged: (s) => setState(() => _game = s.first),
                ),
                const SizedBox(width: 8),
                ActionChip(label: const Text('Start'), onPressed: () => _load(CardmarketUrls.home(_game))),
                const SizedBox(width: 8),
                ActionChip(label: const Text('Wants'), onPressed: () => _load(CardmarketUrls.wants(_game))),
                const SizedBox(width: 8),
                ActionChip(label: const Text('Käufe'), onPressed: () => _load(CardmarketUrls.purchases(_game))),
                const SizedBox(width: 8),
                ActionChip(label: const Text('Verkäufe'), onPressed: () => _load(CardmarketUrls.sales(_game))),
              ],
            ),
          ),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
    if (!_loadedOnce) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Hier öffnet sich die Cardmarket-Seite mit deinem Login. '
                'Die App liest und steuert darin nichts.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => _load(CardmarketUrls.home(_game)),
                child: const Text('Cardmarket öffnen'),
              ),
            ],
          ),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Die Seite ließ sich nicht laden: $_error', textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: () => _load(_current), child: const Text('Noch einmal versuchen')),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: _openExternally, child: const Text('Im Browser öffnen')),
            ],
          ),
        ),
      );
    }
    return WebViewWidget(controller: _web);
  }
}
