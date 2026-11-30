import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cardmarket/cardmarket_tab.dart';
import 'data/app_db.dart';
import 'data/card_lookup.dart';
import 'data/data_screen.dart';
import 'scan/scan_screen.dart';
import 'scan/scan_session.dart';
import 'scan/session_list_screen.dart';
import 'scan/text_recognition_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Der Kartenrahmen ist für das Hochformat ausgelegt.
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  final db = await AppDb.open();
  runApp(TcgCollectorApp(db: db));
}

class TcgCollectorApp extends StatelessWidget {
  const TcgCollectorApp({super.key, required this.db});

  final AppDb db;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TCG Collector',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF1F5FA8), useMaterial3: true),
      darkTheme: ThemeData(
        colorSchemeSeed: const Color(0xFF1F5FA8),
        brightness: Brightness.dark,
        useMaterial3: true,
      ),
      home: HomeShell(db: db),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.db});

  final AppDb db;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late final CardLookup _lookup = CardLookup(widget.db);
  late final ScanSession _session = ScanSession(widget.db);
  final CardmarketNavigator _cardmarket = CardmarketNavigator();
  final TextRecognitionService _ocr = TextRecognitionService();
  int _tab = 0;
  bool _listOpen = false;

  @override
  void initState() {
    super.initState();
    _cardmarket.onShowTab = () => setState(() => _tab = 2);
    // Preise und Katalog im Hintergrund vorladen, damit der erste Scan nicht wartet.
    _lookup.warmUp();
  }

  @override
  void dispose() {
    _ocr.dispose();
    super.dispose();
  }

  Future<void> _showList() async {
    setState(() => _listOpen = true);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SessionListScreen(session: _session, cardmarket: _cardmarket),
      ),
    );
    if (mounted) setState(() => _listOpen = false);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Die Zurück-Taste blättert im Cardmarket-Tab erst im Browser zurück.
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_tab == 2 && await (_cardmarket.goBack?.call() ?? Future.value(false))) return;
        if (mounted) setState(() => _tab = 0);
      },
      child: Scaffold(
      body: IndexedStack(
        index: _tab,
        children: [
          ScanScreen(
            active: _tab == 0 && !_listOpen,
            lookup: _lookup,
            session: _session,
            cardmarket: _cardmarket,
            ocr: _ocr,
            onShowList: _showList,
          ),
          DataScreen(db: widget.db, lookup: _lookup),
          CardmarketTab(navigator: _cardmarket),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.center_focus_strong), label: 'Scan'),
          NavigationDestination(icon: Icon(Icons.storage), label: 'Daten'),
          NavigationDestination(icon: Icon(Icons.storefront), label: 'Cardmarket'),
        ],
      ),
    ),
    );
  }
}
