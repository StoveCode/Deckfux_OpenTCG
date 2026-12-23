import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../core/app_theme.dart';
import '../core/edition.dart';
import '../core/language.dart';
import '../scan/frame_reading.dart';

/// Adressen der Cardmarket-Webseite. Die App steuert dort nichts und liest
/// vom Inhalt nichts, sie zeigt die Seite nur an. Gelesen werden allein die
/// Adresse, zu der eine Produktseite führt, und deren Titel ([versionOf]).
class CardmarketUrls {
  const CardmarketUrls._();

  /// Cardmarket in der Sprache der App: /de oder /en.
  static String get _base => 'https://www.cardmarket.com/${appLanguage.name}';

  static Uri home(Game game) => Uri.parse('$_base/${game.cardmarketPath}');

  /// Produktseite über die Produktnummer aus den Cardmarket-Dateien.
  static Uri product(Game game, int idProduct) =>
      Uri.parse('$_base/${game.cardmarketPath}/Products?idProduct=$idProduct');

  /// Suche nach einem Kartennamen, für Karten ohne festgelegte Version.
  static Uri search(Game game, String name) => Uri.parse('$_base/${game.cardmarketPath}/Products/Search')
      .replace(queryParameters: {'searchString': name});

  /// Version und Seltenheit aus der Adresse einer Yu-Gi-Oh-Produktseite.
  /// Führt Cardmarket eine Karte im Set in mehreren Versionen, hängt es
  /// beides an den Namen: `…/YuGiOh/Products/Singles/Set/Name-V1-Ultra-Rare`.
  /// Die Adresse zählt nur, wenn ihr Name zu [name] passt, dem Namen des
  /// geöffneten Produkts; sonst ist der Nutzer inzwischen woanders.
  ///
  /// Dasselbe steht im [title] der Seite: „Set - Name (V.4 - Platinum Secret
  /// Rare) - Singles“ (seit 1.21.4). Er gilt, wenn die Adresse die Version
  /// nicht nennt, aber dieselbe Karte zeigt.
  static (int, String)? versionOf(Uri url, String name, {String? title}) {
    final segs = url.pathSegments;
    final i = segs.indexOf('Singles');
    if (i < 2 || segs[i - 1] != 'Products' || segs[i - 2] != Game.yugioh.cardmarketPath || segs.length != i + 3) {
      return null;
    }
    String plain(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    final m = RegExp(r'^(.+)-V(\d{1,2})-([A-Za-z0-9][A-Za-z0-9-]*)$').firstMatch(segs.last);
    if (m != null) {
      if (plain(m[1]!) != plain(name)) return null;
      return (int.parse(m[2]!), m[3]!.split('-').where((w) => w.isNotEmpty).join(' '));
    }
    if (title == null || plain(segs.last) != plain(name)) return null;
    final t = RegExp(r'\(V\.\s?(\d{1,2})\s?-\s?([A-Za-z0-9][^()]*?)\s*\)').allMatches(title).toList();
    if (t.length != 1) return null;
    return (int.parse(t.single[1]!), t.single[2]!.replaceAll(RegExp(r'[-\s]+'), ' ').trim());
  }

  /// Seiten, die der Reiter in den Fassungen für die Stores im Hauptfenster
  /// zeigt: Cardmarket selbst und PayPal. PayPal steht hier, weil Cardmarket
  /// es als Zahlungsweg nennt (help.cardmarket.com, gelesen am 23.12.2026)
  /// und der Rückweg nach dem Bezahlen nur im selben Fenster zur Anmeldung
  /// passt. Andere Zahlungswege sind ungeprüft.
  static const tabDomains = ['cardmarket.com', 'paypal.com'];

  /// Gehört die Adresse zu einer der [tabDomains] oder einer Unterseite davon?
  static bool staysInTab(Uri url) {
    final host = url.host.toLowerCase();
    return tabDomains.any((d) => host == d || host.endsWith('.$d'));
  }

  /// Öffnet der Browser des Geräts diese Adresse statt des Reiters?
  ///
  /// Immer bei Mail-, Telefon- und App-Links: Die kann eine eingebettete
  /// Seite nicht öffnen. In den Fassungen für die Stores außerdem, wenn das
  /// Hauptfenster Cardmarket verlassen würde ([AppEdition.tabStaysOnSite],
  /// seit 1.36.1). Eingebettete Rahmen bleiben, etwa die Browserprüfung von
  /// Cardmarket oder die Freigabe einer Kartenzahlung.
  static bool opensOutside(Uri url, {required bool mainFrame}) {
    final web = url.scheme == 'http' || url.scheme == 'https';
    if (!web) return !const {'about', 'data', 'blob'}.contains(url.scheme);
    return appEdition.tabStaysOnSite && mainFrame && !staysInTab(url);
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

  /// Geht im eingebetteten Browser eine Seite zurück, falls möglich.
  Future<bool> Function()? goBack;

  /// Eine über ihre Nummer geöffnete Produktseite ist geladen: [landed] ist
  /// die Adresse, zu der Cardmarket weitergeleitet hat, [title] der Titel
  /// der Seite. Bei Yu-Gi-Oh steht in beiden die Seltenheit der Version
  /// ([CardmarketUrls.versionOf]).
  void Function(int idProduct, Uri landed, String? title)? onProductLanded;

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
  const CardmarketTab({super.key, required this.navigator, this.active = false});

  final CardmarketNavigator navigator;

  /// Der Tab ist zu sehen. Beim ersten Mal lädt er die Startseite von
  /// selbst, ohne Knopfdruck.
  final bool active;

  @override
  State<CardmarketTab> createState() => _CardmarketTabState();
}

/// Was die eingebettete Seite je Plattform zusätzlich braucht, damit sie sich
/// auf beiden gleich bedienen lässt (seit 1.35.1).
///
/// iPhone: Wischen vom linken Rand blättert in der Seite zurück. Unter
/// Android tut das die Zurück-Geste des Systems (siehe `HomeShell`).
///
/// Android: Ein Dateifeld der Seite öffnet die Dateiauswahl. Am iPhone
/// zeigt die Webansicht sie von sich aus, unter Android geschah ohne diese
/// Zeilen beim Antippen nichts.
void cardmarketPlatformExtras(WebViewController web) {
  final platform = web.platform;
  if (platform is WebKitWebViewController) {
    platform.setAllowsBackForwardNavigationGestures(true);
  } else if (platform is AndroidWebViewController) {
    platform.setOnShowFileSelector((_) async {
      // Ein Fehler darf nicht durchgehen: Die Seite bekäme sonst nie eine
      // Antwort und öffnete keine weitere Auswahl.
      try {
        final picked = await FilePicker.pickFiles(type: FileType.any);
        return [
          for (final file in picked)
            if (file.path != null) Uri.file(file.path!).toString(),
        ];
      } catch (_) {
        return <String>[];
      }
    });
  }
}

class _CardmarketTabState extends State<CardmarketTab> {
  late final WebViewController _web;
  int _progress = 0;
  String? _error;
  Uri _current = CardmarketUrls.home(Game.magic);
  Game _game = activeGames.first;
  bool _loadedOnce = false;

  /// Der eingebettete Browser hat eine Seite, zu der es zurückgeht. Auf der
  /// ersten Seite tat der Pfeil oben sonst nichts, sah aber bereit aus.
  bool _canBack = false;

  /// Seite, die nach ERR_CACHE_MISS frisch geholt wurde (gegen Schleifen).
  Uri? _refetched;

  /// Eine Produktseite wurde über ihre Nummer geöffnet; gewartet wird auf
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
            _refetched = null;
            setState(() {
              _progress = 100;
              _current = Uri.tryParse(url) ?? _current;
            });
            _web.canGoBack().then((v) {
              if (mounted && v != _canBack) setState(() => _canBack = v);
            });
            _noteProduct(_current);
          },
          onNavigationRequest: (r) {
            final u = Uri.tryParse(r.url);
            if (u != null && CardmarketUrls.opensOutside(u, mainFrame: r.isMainFrame)) {
              launchUrl(u, mode: LaunchMode.externalApplication);
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onWebResourceError: (e) {
            if (!(e.isForMainFrame ?? true)) return;
            // Zurück auf eine Seite, die nach einem Formular kam (etwa nach
            // der Prüfung von Cardmarket oder der Anmeldung): Android lädt sie
            // nicht erneut ab und meldet ERR_CACHE_MISS. Dann wird sie
            // einfach frisch geholt, einmal je Seite.
            if (e.description.contains('ERR_CACHE_MISS')) {
              final url = Uri.tryParse(e.url ?? '') ?? _current;
              if (_refetched != url) {
                _refetched = url;
                _web.loadRequest(url);
                return;
              }
            }
            setState(() => _error = e.description);
          },
        ),
      );
    cardmarketPlatformExtras(_web);
    widget.navigator.addListener(_onRequest);
    widget.navigator.goBack = () async {
      if (!_loadedOnce || !await _web.canGoBack()) return false;
      await _web.goBack();
      return true;
    };
    _onRequest();
    if (widget.active && !_loadedOnce) _load(CardmarketUrls.home(_game));
  }

  @override
  void didUpdateWidget(CardmarketTab old) {
    super.didUpdateWidget(old);
    // Das Spiel wurde in den Einstellungen abgewählt: zum ersten gewählten.
    if (!activeGames.contains(_game)) {
      _game = activeGames.first;
      if (_loadedOnce) _load(CardmarketUrls.home(_game));
    }
    if (widget.active && !_loadedOnce) _load(CardmarketUrls.home(_game));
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
      // Nur unter den gewählten Spielen: Für ein anderes gibt es hier keinen
      // Umschalter zurück.
      for (final g in activeGames) {
        if (url.pathSegments.contains(g.cardmarketPath)) _game = g;
      }
      _load(url);
    }
  }

  /// Meldet die erste geladene Seite nach einer über ihre Nummer geöffneten
  /// Produktseite. Solange noch die Adresse mit der Nummer offen ist (etwa
  /// die Browserprüfung von Cardmarket), wartet die App weiter.
  Future<void> _noteProduct(Uri url) async {
    final id = _awaitingProduct;
    if (id == null || url.queryParameters['idProduct'] == '$id') return;
    _awaitingProduct = null;
    String? title;
    try {
      title = await _web.getTitle();
    } catch (_) {}
    widget.navigator.onProductLanded?.call(id, url, title);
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
        SnackBar(content: Text(tr('Der Browser ließ sich nicht öffnen.', 'Could not open the browser.'))),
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
            tooltip: tr('Zurück', 'Back'),
            icon: const Icon(Icons.arrow_back),
            onPressed: _canBack ? () => _web.goBack() : null,
          ),
          IconButton(
            tooltip: tr('Neu laden', 'Reload'),
            icon: const Icon(Icons.refresh),
            onPressed: _loadedOnce ? _web.reload : null,
          ),
          IconButton(
            tooltip: tr('Im Browser öffnen', 'Open in browser'),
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
          // Links bündig, auch wenn die Zeile ohne die Spiele kurz ist.
          Align(
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(Space.l, Space.xs, Space.l, Space.s),
            child: Row(
              children: [
                // Spiel wie in Bibliothek und Decks; ein Wechsel öffnet gleich dessen Startseite.
                // Bei nur einem Spiel gibt es nichts zu wählen.
                if (onlyGame == null) ...[
                  for (final g in activeGames)
                    Padding(
                      padding: const EdgeInsets.only(right: Space.s),
                      child: ChoiceChip(
                        label: Text(g.label),
                        selected: _game == g,
                        onSelected: (_) {
                          setState(() => _game = g);
                          _load(CardmarketUrls.home(g));
                        },
                      ),
                    ),
                  Container(width: 1, height: 24, color: Theme.of(context).colorScheme.outlineVariant),
                  const SizedBox(width: Space.s),
                ],
                for (final (label, url) in [
                  ('Wants', CardmarketUrls.wants(_game)),
                  (tr('Käufe', 'Purchases'), CardmarketUrls.purchases(_game)),
                  (tr('Verkäufe', 'Sales'), CardmarketUrls.sales(_game)),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: Space.s),
                    child: ActionChip(label: Text(label), onPressed: () => _load(url)),
                  ),
              ],
            ),
            ),
          ),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
    if (!_loadedOnce) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Ohne den Code des Browsers (etwa „net::ERR_INTERNET_DISCONNECTED“,
              // der niemandem etwas sagt) und mit derselben Frage wie jede
              // andere gescheiterte Verbindung der App.
              Text(
                tr('Cardmarket ließ sich nicht laden. Besteht eine Internetverbindung?',
                    'Cardmarket could not be loaded. Are you connected to the internet?'),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: () => _load(_current), child: Text(tr('Noch einmal versuchen', 'Try again'))),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: _openExternally, child: Text(tr('Im Browser öffnen', 'Open in browser'))),
            ],
          ),
        ),
      );
    }
    return WebViewWidget(controller: _web);
  }
}
