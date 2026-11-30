import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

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

  static Uri wants(Game game) => Uri.parse('$_base/${game.cardmarketPath}/Wants');
  static Uri purchases(Game game) => Uri.parse('$_base/${game.cardmarketPath}/Orders/Purchases');
  static Uri sales(Game game) => Uri.parse('$_base/${game.cardmarketPath}/Orders/Sales');
}

/// Verbindet andere Bereiche der App mit dem Cardmarket-Tab.
class CardmarketNavigator extends ChangeNotifier {
  Uri? _pending;

  /// Wird von der App gesetzt und wechselt auf den Cardmarket-Tab.
  VoidCallback? onShowTab;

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
  /// Im Browser lässt sich Cardmarket nicht einbetten: Dort öffnet sich die
  /// Seite in einem neuen Tab.
  late final WebViewController _web;
  int _progress = 0;
  String? _error;
  Uri _current = CardmarketUrls.home(Game.magic);
  Game _game = Game.magic;
  bool _loadedOnce = false;

  @override
  void initState() {
    super.initState();
    widget.navigator.addListener(_onRequest);
    if (kIsWeb) {
      _onRequest();
      return;
    }
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) => setState(() {
            _error = null;
            _current = Uri.tryParse(url) ?? _current;
          }),
          onProgress: (p) => setState(() => _progress = p),
          onPageFinished: (url) => setState(() {
            _progress = 100;
            _current = Uri.tryParse(url) ?? _current;
          }),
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
    widget.navigator.goBack = () async {
      if (kIsWeb || !_loadedOnce || !await _web.canGoBack()) return false;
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
      _load(url);
    }
  }

  void _load(Uri url) {
    if (kIsWeb) {
      setState(() => _current = url);
      launchUrl(url, webOnlyWindowName: '_blank');
      return;
    }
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
              if (!kIsWeb && await _web.canGoBack()) await _web.goBack();
            },
          ),
          IconButton(
            tooltip: 'Neu laden',
            icon: const Icon(Icons.refresh),
            onPressed: _loadedOnce && !kIsWeb ? _web.reload : null,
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
                    for (final g in Game.values) ButtonSegment(value: g, label: Text(g.label)),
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
    if (kIsWeb) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Im Browser öffnet sich Cardmarket in einem neuen Tab. Wähle oben ein Ziel.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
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
