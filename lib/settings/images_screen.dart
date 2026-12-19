import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/keep_awake.dart';
import '../core/language.dart';
import '../data/card_data.dart';
import '../data/image_download.dart';
import '../scan/frame_reading.dart';
import '../core/text_fields.dart';

/// Kurzer Stand der Kartenbilder für die Zeile in den Einstellungen.
String imagesSummary(CardImageDownload images) {
  if (!images.active) return tr('bei Bedarf', 'on demand');
  return switch (images.phase) {
    ImagePhase.counting => tr('zählt …', 'counting …'),
    ImagePhase.loading => images.total == 0 ? tr('lädt …', 'loading …') : formatPercent(images.done / images.total),
    ImagePhase.waitingWifi => tr('wartet auf WLAN', 'waiting for Wi-Fi'),
    ImagePhase.waitingLimit || ImagePhase.waitingNet => tr('Pause', 'paused'),
    ImagePhase.paused => tr('angehalten', 'paused'),
    ImagePhase.idle => images.complete ? tr('geladen', 'downloaded') : tr('vorab', 'in advance'),
  };
}

/// Einstellungen → Kartenbilder: Bilder bei Bedarf (Vorgabe) oder vorab, alle
/// eines Spiels oder einzelne Sets.
class CardImagesScreen extends StatefulWidget {
  const CardImagesScreen({super.key, required this.images, required this.cards, this.onOpenCardData});

  final CardImageDownload images;
  final CardData cards;

  /// Öffnet die Kartendaten: Ohne sie lassen sich die Bilder eines Spiels
  /// nicht vorab laden, und der Hinweis dazu führt gleich dorthin.
  final VoidCallback? onOpenCardData;

  @override
  State<CardImagesScreen> createState() => _CardImagesScreenState();
}

class _CardImagesScreenState extends State<CardImagesScreen> {
  Map<Game, ImageStock>? _stock;
  int _seen = -1;
  bool _counting = false;
  bool _again = false;

  CardImageDownload get _images => widget.images;

  @override
  void initState() {
    super.initState();
    _images.addListener(_onChange);
    _onChange();
  }

  @override
  void dispose() {
    _images.removeListener(_onChange);
    super.dispose();
  }

  /// Zählt neu, wenn ein Lauf zu Ende ist oder Bilder gelöscht wurden.
  void _onChange() {
    if (_seen == _images.changes) return;
    _seen = _images.changes;
    _count();
  }

  Future<void> _count() async {
    if (_counting) {
      _again = true;
      return;
    }
    _counting = true;
    try {
      final stock = await _images.stock();
      if (mounted) setState(() => _stock = stock);
    } catch (_) {
      // Ohne Zählung zeigt die Seite keine Zahlen, alles andere geht.
    } finally {
      _counting = false;
      if (_again && mounted) {
        _again = false;
        unawaited(_count());
      }
    }
  }

  String _amount(int images, Game g) => tr(
        '${formatCount(images)} ${images == 1 ? 'Bild' : 'Bilder'}, rund ${formatBytes(images * averageImageBytes(g))}',
        '${formatCount(images)} ${images == 1 ? 'image' : 'images'}, about ${formatBytes(images * averageImageBytes(g))}',
      );

  Future<void> _toggleAll(Game g, bool on) async {
    final scope = ImageScope(g);
    if (!on) {
      _images.drop(scope);
      return;
    }
    final stock = _stock?[g];
    final missing = stock == null ? null : stock.total - stock.have;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Alle ${g.label}-Bilder laden?', 'Download all ${g.label} images?')),
        content: Text([
          if (missing != null)
            tr('Es ${missing == 1 ? 'fehlt' : 'fehlen'} noch ${_amount(missing, g)}.',
                '${_amount(missing, g)} still to download.'),
          if (g == Game.yugioh && missing != null && missing > 300)
            tr(
                'YGOPRODeck bittet darum, Bilder nicht in großer Zahl pro Sekunde abzurufen. Die App lädt darum '
                    'höchstens fünf pro Sekunde; das dauert rund ${(missing / 300).ceil()} Minuten.',
                'YGOPRODeck asks not to pull images in large numbers per second. The app therefore downloads at '
                    'most five per second; this takes about ${(missing / 300).ceil()} minutes.'),
          tr(
              'Der Download läuft, solange die App offen ist. Du kannst ihn anhalten; er macht dort weiter, wo er '
                  'war.',
              'The download runs while the app is open. You can pause it; it continues where it left off.'),
        ].join('\n\n')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Laden', 'Download'))),
        ],
      ),
    );
    if (ok == true) _images.want(scope);
  }

  Future<void> _delete() async {
    final files = _stock?.values.fold<int>(0, (s, x) => s + x.files) ?? 0;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Gespeicherte Bilder löschen?', 'Delete stored images?')),
        content: Text(tr(
            'Alle Kartenbilder auf dem Gerät werden gelöscht, und es wird nichts mehr vorab geladen. Die App holt '
                'ein Bild danach wieder erst, wenn sie es braucht. Bibliothek und Decks bleiben, wie sie sind.',
            'All card images on the device are deleted, and nothing is downloaded in advance any more. After '
                'that the app fetches an image only when it needs it. Library and decks stay as they are.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
          FilledButton(
            style: destructiveButton(context),
            onPressed: () => Navigator.pop(context, true),
            child: Text(files > 0
                ? tr('${formatCount(files)} löschen', 'Delete ${formatCount(files)}')
                : tr('Löschen', 'Delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final n = await _images.delete();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('${formatCount(n)} ${n == 1 ? 'Bild' : 'Bilder'} gelöscht.',
          n == 1 ? '1 image deleted.' : '${formatCount(n)} images deleted.')),
    ));
  }

  /// Was gerade geschieht, in einem Satz.
  String _status() {
    final at = _images.resumeAt;
    final clock = at == null ? '' : formatClock(at);
    return switch (_images.phase) {
      ImagePhase.counting => tr('Die App zählt, was noch fehlt …', 'The app is counting what is still missing …'),
      ImagePhase.loading => tr(
          'Lädt, solange die App offen ist. Auf dieser Seite bleibt der Bildschirm dabei an.',
          'Downloads while the app is open. On this page the screen stays on meanwhile.'),
      ImagePhase.waitingWifi => tr(
          'Wartet auf WLAN. Ohne „Nur im WLAN laden“ geht es auch über Mobilfunk weiter.',
          'Waiting for Wi-Fi. Without “Wi-Fi only” it also continues over mobile data.'),
      ImagePhase.waitingLimit => tr(
          '${_images.limitedHost ?? 'Der Server'} bittet um eine Pause (zu viele Abrufe). Weiter um $clock Uhr.',
          '${_images.limitedHost ?? 'The server'} asks for a pause (too many requests). Continues at $clock.'),
      ImagePhase.waitingNet => tr('Keine Verbindung zum Server. Nächster Versuch um $clock Uhr.',
          'No connection to the server. Next attempt at $clock.'),
      ImagePhase.paused => tr('Angehalten. Was schon geladen ist, bleibt.', 'Paused. What is downloaded stays.'),
      ImagePhase.idle => _images.failed > 0
          ? tr(
              '${formatCount(_images.failed)} ${_images.failed == 1 ? 'Bild ließ' : 'Bilder ließen'} sich nicht '
                  'laden. Die App versucht es beim nächsten Öffnen erneut.',
              '${formatCount(_images.failed)} ${_images.failed == 1 ? 'image' : 'images'} could not be '
                  'downloaded. The app tries again the next time it opens.')
          : tr('Alles Gewählte liegt auf dem Gerät. Kommen neue Karten dazu, lädt die App ihre Bilder nach.',
              'Everything selected is on the device. When new cards arrive, the app downloads their images too.'),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Kartenbilder', 'Card images'))),
      body: ListenableBuilder(
        listenable: Listenable.merge([_images, widget.cards]),
        builder: (context, _) {
          final phase = _images.phase;
          final busy = phase == ImagePhase.loading || phase == ImagePhase.counting;
          final stock = _stock;
          final files = stock?.values.fold<int>(0, (s, x) => s + x.files);
          final bytes = stock?.values.fold<int>(0, (s, x) => s + x.bytes);
          return KeepAwakeWhile(
            name: 'Bilder', // l10n-ok
            on: busy,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.xl),
              children: [
                Group(
                  footer: tr(
                      'Vorgabe: Ein Bild lädt, sobald seine Karte gescannt oder gezeigt wird. Vorab geladen braucht '
                          'der Scan dafür kein Netz.',
                      'Default: an image downloads once its card is scanned or shown. Downloaded in advance, the '
                          'scan needs no network for it.'),
                  children: [
                    GroupRow(
                      key: const ValueKey('bilder-bestand'), // l10n-ok
                      title: tr('Auf dem Gerät', 'On the device'),
                      value: files == null
                          ? '…'
                          : files == 0
                              ? tr('noch keine', 'none yet')
                              : tr('${formatCount(files)} ${files == 1 ? 'Bild' : 'Bilder'} · ${formatBytes(bytes!)}',
                                  '${formatCount(files)} ${files == 1 ? 'image' : 'images'} · ${formatBytes(bytes)}'),
                    ),
                  ],
                ),
                if (_images.active)
                  Group(
                    title: tr('Vorab laden', 'Download in advance'),
                    footer: _status(),
                    children: [
                      _Progress(
                        done: _images.done,
                        total: _images.total,
                        counting: phase == ImagePhase.counting,
                        finished: phase == ImagePhase.idle && _images.failed == 0,
                        action: _images.paused
                            ? TextButton(
                                key: const ValueKey('bilder-weiter'), // l10n-ok
                                onPressed: _images.resume,
                                child: Text(tr('Weiter', 'Resume')))
                            : phase == ImagePhase.idle
                                ? null
                                : TextButton(
                                    key: const ValueKey('bilder-anhalten'), // l10n-ok
                                    onPressed: _images.pause,
                                    child: Text(tr('Anhalten', 'Pause'))),
                      ),
                    ],
                  ),
                for (final g in activeGames) _game(g, stock?[g]),
                Group(
                  children: [
                    GroupSwitch(
                      key: const ValueKey('bilder-wlan'), // l10n-ok
                      title: tr('Nur im WLAN laden', 'Wi-Fi only'),
                      subtitle: tr('Gilt nur fürs Laden vorab', 'Only for downloading in advance'),
                      value: _images.wifiOnly,
                      onChanged: (v) => _images.wifiOnly = v,
                    ),
                  ],
                ),
                Group(
                  children: [
                    GroupRow(
                      key: const ValueKey('bilder-loeschen'), // l10n-ok
                      title: tr('Gespeicherte Bilder löschen', 'Delete stored images'),
                      destructive: true,
                      onTap: (files ?? 0) == 0 && !_images.active ? null : _delete,
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _game(Game g, ImageStock? stock) {
    final loaded = widget.cards.loaded(g);
    if (!loaded) {
      // Welche Bilder es gibt, steht in den Kartendaten. Statt eines
      // gesperrten Schalters führt die Zeile zu ihnen; sind sie geladen,
      // steht hier von selbst der Schalter (die Seite hört auf sie).
      return Group(
        title: g.label,
        children: [
          GroupRow(
            title: tr('Alle Bilder vorab laden', 'Download all images in advance'),
            subtitle: tr('Erst die Kartendaten laden', 'Download the card data first'),
            onTap: widget.onOpenCardData,
          ),
        ],
      );
    }
    final all = _images.wantsAll(g);
    final sets = _images.setsOf(g).length;
    return Group(
      title: g.label,
      children: [
        GroupSwitch(
          key: ValueKey('bilder-alle-${g.name}'), // l10n-ok
          title: tr('Alle Bilder vorab laden', 'Download all images in advance'),
          subtitle: stock == null
              ? null
              : stock.have >= stock.total && stock.total > 0
                  ? tr('Alle ${formatCount(stock.total)} auf dem Gerät', 'All ${formatCount(stock.total)} on the device')
                  : stock.have > 0
                      ? tr('${formatCount(stock.have)} von ${formatCount(stock.total)} auf dem Gerät',
                          '${formatCount(stock.have)} of ${formatCount(stock.total)} on the device')
                      : _amount(stock.total, g),
          value: all,
          onChanged: (v) => _toggleAll(g, v),
        ),
        GroupRow(
          key: ValueKey('bilder-sets-${g.name}'), // l10n-ok
          title: tr('Einzelne Sets', 'Single sets'),
          value: all ? tr('alle', 'all') : (sets == 0 ? null : '$sets'),
          onTap: all
              ? null
              : () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => ImageSetsScreen(images: _images, game: g),
                  )),
        ),
      ],
    );
  }
}

/// Fortschritt des Downloads: Balken, Zahlen und der Knopf zum Anhalten.
class _Progress extends StatelessWidget {
  const _Progress({
    required this.done,
    required this.total,
    required this.counting,
    this.finished = false,
    this.action,
  });

  final int done;
  final int total;
  final bool counting;

  /// Alles Gewählte liegt auf dem Gerät. Nach einem Neustart sind `done` und
  /// `total` 0; ein leerer Balken stünde dann neben „Alles Gewählte liegt auf
  /// dem Gerät“.
  final bool finished;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final share = total == 0 ? null : (done / total).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.s, Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  counting || total == 0
                      ? tr('Bilder', 'Images')
                      : tr('${formatCount(done)} von ${formatCount(total)}',
                          '${formatCount(done)} of ${formatCount(total)}'),
                  style: theme.textTheme.bodyLarge,
                ),
              ),
              action ?? const SizedBox(height: 40),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: Space.s),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(value: counting ? null : (finished ? 1.0 : share ?? 0), minHeight: 6),
            ),
          ),
        ],
      ),
    );
  }
}

/// Auswahl einzelner Sets: Suche nach Name oder Kürzel, Tippen lädt die
/// Bilder des Sets. Die Sets stammen aus den Kartendaten auf dem Gerät.
class ImageSetsScreen extends StatefulWidget {
  const ImageSetsScreen({super.key, required this.images, required this.game});

  final CardImageDownload images;
  final Game game;

  @override
  State<ImageSetsScreen> createState() => _ImageSetsScreenState();
}

class _ImageSetsScreenState extends State<ImageSetsScreen> {
  final TextEditingController _text = TextEditingController();
  List<ImageSet>? _sets;
  int _seen = -1;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    widget.images.addListener(_onChange);
    _onChange();
  }

  @override
  void dispose() {
    widget.images.removeListener(_onChange);
    _text.dispose();
    super.dispose();
  }

  /// Nach einem beendeten Lauf stimmen die Zahlen je Set nicht mehr.
  void _onChange() {
    if (_seen != widget.images.changes) {
      _seen = widget.images.changes;
      _load();
    }
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    try {
      final sets = await widget.images.sets(widget.game);
      if (mounted) setState(() => _sets = sets);
    } catch (_) {
      if (mounted) setState(() => _sets ??= const []);
    } finally {
      _loading = false;
    }
  }

  String _subtitle(ImageSet s, bool wanted) {
    final year = (s.released ?? '').length >= 4 ? s.released!.substring(0, 4) : null;
    final size = formatBytes(s.images * averageImageBytes(widget.game));
    final one = s.images == 1;
    final state = s.complete
        ? tr('${formatCount(s.images)} ${one ? 'Bild' : 'Bilder'} auf dem Gerät',
            '${formatCount(s.images)} ${one ? 'image' : 'images'} on the device')
        : wanted
            ? tr('${formatCount(s.stored)} von ${formatCount(s.images)} ${one ? 'Bild' : 'Bildern'}, lädt',
                '${formatCount(s.stored)} of ${formatCount(s.images)} ${one ? 'image' : 'images'}, downloading')
            : tr('${formatCount(s.images)} ${one ? 'Bild' : 'Bilder'}, rund $size',
                '${formatCount(s.images)} ${one ? 'image' : 'images'}, about $size');
    return [?s.code, ?year, state].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final images = widget.images;
    final sets = _sets;
    final query = _text.text.trim().toLowerCase();
    final shown = sets == null
        ? const <ImageSet>[]
        : query.isEmpty
            ? sets
            : [
                for (final s in sets)
                  if (s.name.toLowerCase().contains(query) || (s.code ?? '').toLowerCase().contains(query)) s,
              ];
    final s = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Sets · ${widget.game.label}', 'Sets · ${widget.game.label}'))),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.l, Space.xs, Space.l, Space.s),
            child: TextField(
              cursorHeight: Caret.height(context),
              selectionHeightStyle: Caret.selection,
              key: const ValueKey('set-suche'), // l10n-ok
              controller: _text,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: tr('Set suchen, Name oder Kürzel', 'Search sets by name or code'),
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: tr('Eingabe löschen', 'Clear input'),
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(_text.clear),
                      ),
              ),
            ),
          ),
          Expanded(
            child: sets == null
                ? const Center(child: CircularProgressIndicator())
                : shown.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(Space.xl),
                          child: Text(
                            sets.isEmpty
                                ? tr('Die Kartendaten auf dem Gerät nennen keine Sets.',
                                    'The card data on the device lists no sets.')
                                : tr('Kein Set passt zu „${_text.text.trim()}“.',
                                    'No set matches “${_text.text.trim()}”.'),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.only(bottom: Space.xl),
                        itemCount: shown.length,
                        separatorBuilder: (_, _) => Divider(height: 1, indent: Space.l, color: s.outlineVariant),
                        itemBuilder: (context, i) {
                          final set = shown[i];
                          final wanted = images.wants(set.scope);
                          return Material(
                            color: Group.groupColor(context),
                            child: GroupRow(
                              title: set.name,
                              subtitle: _subtitle(set, wanted),
                              chevron: false,
                              onTap: () => wanted ? images.drop(set.scope) : images.want(set.scope),
                              trailing: Icon(
                                wanted
                                    ? Icons.check_circle
                                    : set.complete
                                        ? Icons.check_circle_outline
                                        : Icons.download_outlined,
                                size: 22,
                                color: wanted ? s.primary : s.onSurfaceVariant,
                                semanticLabel: wanted
                                    ? tr('gewählt', 'selected')
                                    : set.complete
                                        ? tr('auf dem Gerät', 'on the device')
                                        : tr('laden', 'download'),
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
