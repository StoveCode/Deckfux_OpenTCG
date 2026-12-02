import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cardmarket/cardmarket_tab.dart';
import 'core/app_settings.dart';
import 'core/app_theme.dart';
import 'data/cm_versions.dart';
import 'data/app_db.dart';
import 'data/card_lookup.dart';
import 'scan/scan_screen.dart';
import 'trade/decks_screen.dart';
import 'trade/sales_screen.dart';
import 'trade/trade_store.dart';
import 'scan/scan_session.dart';
import 'library/library_screen.dart';
import 'settings/settings_screen.dart';
import 'scan/text_recognition_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Der Kartenrahmen ist für das Hochformat ausgelegt.
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  final db = await AppDb.open();
  runApp(TcgCollectorApp(db: db));
}

class TcgCollectorApp extends StatefulWidget {
  const TcgCollectorApp({super.key, required this.db});

  final AppDb db;

  @override
  State<TcgCollectorApp> createState() => _TcgCollectorAppState();
}

class _TcgCollectorAppState extends State<TcgCollectorApp> {
  late final AppSettings _settings = AppSettings(widget.db);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _settings,
      builder: (context, _) => MaterialApp(
        title: appName,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: _settings.themeMode,
        home: HomeShell(db: widget.db, settings: _settings),
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.db, required this.settings});

  final AppDb db;
  final AppSettings settings;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late final CardLookup _lookup = CardLookup(widget.db);
  late final ScanSession _session = ScanSession(widget.db, _lookup.cardmarket);
  final CardmarketNavigator _cardmarket = CardmarketNavigator();
  late final TradeStore _trade = TradeStore(widget.db, _lookup.cardmarket, _session);
  final TextRecognitionService _ocr = TextRecognitionService();
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _cardmarket.onShowTab = () => setState(() => _tab = 4);
    _cardmarket.onLinksSeen = (links) {
      if (learnVersionsFromLinks(widget.db, links) > 0) _lookup.clearCache();
    };
    _cardmarket.onVersionSeen = (id, version, rarity) {
      widget.db.db.execute('INSERT OR REPLACE INTO cm_versions VALUES (?,?,?)', [id, version, rarity]);
      _lookup.clearCache();
    };
    // Preise und Katalog im Hintergrund vorladen, damit der erste Scan nicht wartet.
    // Danach die Werte der Bibliothek mit den neuen Preisen einlesen.
    _lookup.warmUp().then((_) => _session.reload());
  }

  @override
  void dispose() {
    _ocr.dispose();
    super.dispose();
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          lookup: _lookup,
          session: _session,
          trade: _trade,
          settings: widget.settings,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Die Zurück-Taste blättert im Cardmarket-Tab erst im Browser zurück.
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_tab == 4 && await (_cardmarket.goBack?.call() ?? Future.value(false))) return;
        if (mounted) setState(() => _tab = 0);
      },
      child: Scaffold(
      body: IndexedStack(
        index: _tab,
        children: [
          ScanScreen(
            active: _tab == 0,
            lookup: _lookup,
            session: _session,
            cardmarket: _cardmarket,
            ocr: _ocr,
            onShowList: () => setState(() => _tab = 1),
            onOpenSettings: _openSettings,
            settings: widget.settings,
          ),
          LibraryScreen(
            session: _session,
            cardmarket: _cardmarket,
            lookup: _lookup,
            trade: _trade,
            settings: widget.settings,
            onOpenSettings: _openSettings,
          ),
          DecksScreen(
            store: _trade,
            lookup: _lookup,
            session: _session,
            cardmarket: _cardmarket,
            onOpenSettings: _openSettings,
          ),
          SalesScreen(store: _trade, cardmarket: _cardmarket, onOpenSettings: _openSettings),
          CardmarketTab(navigator: _cardmarket),
        ],
      ),
      // Der Scan ist immer dunkel, wie eine Kamera. Die Leiste zieht dort mit.
      bottomNavigationBar: Theme(
        data: _tab == 0 ? AppTheme.dark : Theme.of(context),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Divider(height: 1),
            NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: (i) => setState(() => _tab = i),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.center_focus_weak),
                  selectedIcon: Icon(Icons.center_focus_strong),
                  label: 'Scan',
                ),
                NavigationDestination(
                  icon: Icon(Icons.collections_bookmark_outlined),
                  selectedIcon: Icon(Icons.collections_bookmark),
                  label: 'Bibliothek',
                ),
                NavigationDestination(
                  icon: Icon(Icons.layers_outlined),
                  selectedIcon: Icon(Icons.layers),
                  label: 'Decks',
                ),
                NavigationDestination(
                  icon: Icon(Icons.sell_outlined),
                  selectedIcon: Icon(Icons.sell),
                  label: 'Handel',
                ),
                NavigationDestination(
                  icon: Icon(Icons.storefront_outlined),
                  selectedIcon: Icon(Icons.storefront),
                  label: 'Cardmarket',
                ),
              ],
            ),
          ],
        ),
      ),
    ),
    );
  }
}
