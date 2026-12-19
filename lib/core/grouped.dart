import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'app_theme.dart';
import 'language.dart';
import 'text_fields.dart';

/// Gruppierte Liste, wie die Einstellungen von iOS und neuen Android-Geräten:
/// eine leise Überschrift, darunter eine helle Fläche mit Zeilen, darunter
/// bei Bedarf ein kurzer Hinweis.
class Group extends StatelessWidget {
  const Group({super.key, this.title, required this.children, this.footer, this.footerColor});

  final String? title;
  final List<Widget> children;

  /// Kurzer Hinweis unter der Gruppe.
  final String? footer;
  final Color? footerColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) rows.add(Divider(height: 1, indent: Space.l, color: s.outlineVariant));
      rows.add(children[i]);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.s),
              child: Text(title!, style: theme.textTheme.labelLarge?.copyWith(color: s.onSurfaceVariant)),
            ),
          Material(
            color: groupColor(context),
            shape: RoundedRectangleBorder(borderRadius: Corner.smallAll),
            clipBehavior: Clip.antiAlias,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, 0),
              child: Text(footer!, style: theme.textTheme.bodySmall?.copyWith(color: footerColor)),
            ),
        ],
      ),
    );
  }

  /// Farbe der Gruppenfläche: im Hellen Weiß auf Papier, im Dunkeln eine
  /// Stufe heller als der Grund.
  static Color groupColor(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return s.brightness == Brightness.light ? s.surfaceContainerLowest : s.surfaceContainerHigh;
  }
}

/// Eine Zeile in einer [Group]: Titel, darunter optional eine Zeile in Grau,
/// rechts ein Wert, ein Schalter oder ein Pfeil.
class GroupRow extends StatelessWidget {
  const GroupRow({
    super.key,
    required this.title,
    this.subtitle,
    this.subtitleColor,
    this.value,
    this.trailing,
    this.leading,
    this.onTap,
    this.action = false,
    this.destructive = false,
    this.chevron,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;
  final Color? subtitleColor;

  /// Grauer Wert rechts, etwa ein Datum.
  final String? value;
  final Widget? trailing;
  final Widget? leading;
  final VoidCallback? onTap;

  /// Die Zeile ist ein Befehl: Titel in der Akzentfarbe, kein Pfeil.
  final bool action;

  /// Ein Befehl, der etwas löscht: Titel in Rot.
  final bool destructive;

  /// Pfeil rechts. Ohne Angabe: bei antippbaren Zeilen, die kein Befehl sind.
  final bool? chevron;

  /// Falsch sperrt die Zeile: Titel grau, auch wenn rechts etwas steht. Ein
  /// gesperrter Schalter sah sonst bedienbar aus und tat beim Tippen nichts.
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final active = enabled && (onTap != null || trailing != null || (!action && !destructive));
    final titleColor = !active
        ? s.onSurface.withValues(alpha: 0.38)
        : destructive
            ? s.error
            : action
                ? s.primary
                : s.onSurface;
    final showChevron = chevron ?? (onTap != null && !action && !destructive && trailing == null);
    return InkWell(
      onTap: enabled ? onTap : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.s + 2),
          child: Row(
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: Space.m)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title, style: theme.textTheme.bodyLarge?.copyWith(color: titleColor)),
                    if (subtitle != null)
                      Text(subtitle!, style: theme.textTheme.bodySmall?.copyWith(color: subtitleColor)),
                  ],
                ),
              ),
              if (value != null)
                Padding(
                  padding: const EdgeInsets.only(left: Space.s),
                  // Ein langer Wert (etwa „Quarter Century Secret Rare“ auf
                  // einem schmalen Handy) bricht um, statt über den Rand zu
                  // laufen; dem Titel bleibt Platz.
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.55),
                    child: Text(
                      value!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: theme.textTheme.bodyMedium?.copyWith(color: s.onSurfaceVariant),
                    ),
                  ),
                ),
              if (trailing != null) Padding(padding: const EdgeInsets.only(left: Space.s), child: trailing!),
              if (showChevron)
                Padding(
                  padding: const EdgeInsets.only(left: Space.xs),
                  child: Icon(Icons.chevron_right, size: 20, color: s.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Zeile mit Schalter, in der Art der Plattform (iOS: grüner Schalter).
class GroupSwitch extends StatelessWidget {
  const GroupSwitch({super.key, required this.title, this.subtitle, required this.value, required this.onChanged});

  final String title;
  final String? subtitle;
  final bool value;

  /// Null sperrt den Schalter: Er zeigt den Stand, lässt sich aber nicht umlegen.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    return MergeSemantics(
      child: GroupRow(
        title: title,
        subtitle: subtitle,
        onTap: change == null ? null : () => change(!value),
        chevron: false,
        enabled: change != null,
        trailing: Switch.adaptive(value: value, onChanged: onChanged),
      ),
    );
  }
}

/// Auswahlzeile mit Haken, wie bei iOS für eine Wahl aus wenigen.
class GroupCheck extends StatelessWidget {
  const GroupCheck({super.key, required this.title, required this.selected, required this.onTap, this.subtitle});

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GroupRow(
      title: title,
      subtitle: subtitle,
      onTap: onTap,
      chevron: false,
      trailing: selected
          ? Icon(Icons.check, size: 20, color: Theme.of(context).colorScheme.primary)
          : const SizedBox(width: 20),
    );
  }
}

/// Eingabe in einer Zeile: Beschriftung links, das Feld rechtsbündig daneben.
/// So stehen alle Beschriftungen an derselben Stelle, wie in den Formularen
/// von iOS und Android. Ein Tippen irgendwo in die Zeile setzt die
/// Schreibmarke ins Feld, nicht nur ein Tippen auf das schmale Feld selbst.
class GroupField extends StatefulWidget {
  const GroupField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.suffix,
    this.prefix,
    this.subtitle,
    this.subtitleColor,
    this.number = false,
    this.onChanged,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final String? suffix;

  /// Steht vor der Eingabe, etwa „€“ bei englischen Beträgen.
  final String? prefix;
  final String? subtitle;

  /// Wie bei [GroupRow], etwa Grün für Gewinn und Rot für Verlust.
  final Color? subtitleColor;
  final bool number;
  final ValueChanged<String>? onChanged;

  @override
  State<GroupField> createState() => _GroupFieldState();
}

class _GroupFieldState extends State<GroupField> {
  final FocusNode _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final GroupField(:label, :controller, :hint, :suffix, :prefix, :subtitle, :subtitleColor, :number, :onChanged) = widget;
    final field = TextField(
      cursorHeight: Caret.height(context),
      selectionHeightStyle: Caret.selection,
      controller: controller,
      focusNode: _focus,
      textAlign: TextAlign.end,
      keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
      textCapitalization: number ? TextCapitalization.none : TextCapitalization.sentences,
      style: theme.textTheme.bodyLarge,
      decoration: InputDecoration.collapsed(
        hintText: null,
        // Der Vorschlag endet etwas vor dem Rand: Dort steht die Schreibmarke,
        // sonst stand sie auf seinem letzten Buchstaben.
        hint: hint == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(right: Space.xs + 2),
                child: Text(
                  hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
      ).copyWith(
        suffixText: suffix == null ? null : ' $suffix',
        // Kein Rahmen beim Schreiben: Das Feld hat keinen Innenabstand, ein
        // Rahmen läge direkt an der Schrift, und die Schreibmarke stand auf
        // ihm. Die Zeile zeigt schon, wo man schreibt, wie in den Formularen
        // von iOS.
        focusedBorder: InputBorder.none,
        enabledBorder: InputBorder.none,
      ),
      onChanged: onChanged,
    );
    // Die ganze Zeile zählt zum Feld: Ein Tippen auf die Beschriftung schließt
    // die Tastatur nicht (siehe CloseKeyboardOnTapOutside).
    return TextFieldTapRegion(
      child: GroupRow(
        title: label,
        subtitle: subtitle,
        subtitleColor: subtitleColor,
        chevron: false,
        onTap: _focus.requestFocus,
        trailing: SizedBox(
          width: number ? 110 : 180,
          child: prefix == null
              ? field
              // Das Zeichen davor steht direkt am Wert, nicht am linken Rand,
              // und ohne Lücke wie in den Beträgen darüber („€40.00“).
              : Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(prefix, style: theme.textTheme.bodyLarge),
                    Flexible(child: IntrinsicWidth(child: field)),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Auswahl in einer Zeile: Beschriftung links, der gewählte Wert rechts; ein
/// Tippen öffnet die Liste.
class GroupMenu<T> extends StatelessWidget {
  const GroupMenu({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.subtitle,
  });

  final String label;

  /// Zweite Zeile unter der Beschriftung, etwa was die gewählte Einstellung
  /// bedeutet.
  final String? subtitle;
  final T value;
  final List<(T, String)> items;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = items.where((i) => i.$1 == value).map((i) => i.$2).firstOrNull ?? '$value';
    return PopupMenuButton<T>(
      tooltip: label,
      initialValue: value,
      onSelected: onChanged,
      position: PopupMenuPosition.under,
      itemBuilder: (context) => [
        for (final (v, l) in items) CheckedPopupMenuItem<T>(value: v, checked: v == value, child: Text(l)),
      ],
      child: GroupRow(
        title: label,
        subtitle: subtitle,
        chevron: false,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(current, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            Icon(Icons.unfold_more, size: 18, color: theme.colorScheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// Stückzahl in einer Zeile: Beschriftung links, Minus, Zahl, Plus rechts.
class GroupStepper extends StatelessWidget {
  const GroupStepper({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.min = 1,
    this.max,
    this.subtitle,
    this.leading,
  });

  final String label;

  /// Steht vor der Beschriftung, etwa ein Punkt in der Farbe eines Spielers.
  final Widget? leading;

  /// Zweite Zeile unter der Beschriftung, etwa wofür die Zahl gilt.
  final String? subtitle;
  final int value;
  final int min;

  /// Obergrenze; ohne Angabe gibt es keine.
  final int? max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GroupRow(
      title: label,
      subtitle: subtitle,
      leading: leading,
      chevron: false,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: tr('Eine weniger', 'One fewer'),
            visualDensity: snugButtons,
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: value > min ? () => onChanged(value - 1) : null,
          ),
          SizedBox(
            width: 28,
            child: Text('$value', textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
          ),
          IconButton(
            tooltip: tr('Eine mehr', 'One more'),
            visualDensity: snugButtons,
            icon: const Icon(Icons.add_circle_outline),
            onPressed: max != null && value >= max! ? null : () => onChanged(value + 1),
          ),
        ],
      ),
    );
  }
}

/// Inhalt eines Blatts von unten: oben die Karte, darunter Gruppen. Rand,
/// Abstände und Tastatur sind für alle Blätter gleich.
class SheetBody extends StatelessWidget {
  const SheetBody({super.key, required this.children, this.title, this.pinned});

  final List<Widget> children;

  /// Steht unter der Überschrift und bleibt mit ihr stehen, wenn der Inhalt
  /// scrollt, etwa das Ergebnis eines Filters, das man bei jeder Wahl sehen
  /// soll.
  final Widget? pinned;

  /// Überschrift oben links. Rechts steht immer ein Knopf zum Schließen,
  /// damit jedes Blatt einen sichtbaren Weg zurück hat, nicht nur das
  /// Wischen nach unten.
  final String? title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Kopf bleibt stehen, wenn der Inhalt scrollt.
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.xs, Space.xs),
            child: Row(
              children: [
                Expanded(
                  child: title == null
                      ? const SizedBox.shrink()
                      : Text(title!, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleLarge),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: tr('Schließen', 'Close'),
                  onPressed: () => Navigator.maybePop(context),
                ),
              ],
            ),
          ),
          if (pinned != null) ...[
            Padding(padding: const EdgeInsets.symmetric(horizontal: Space.l), child: pinned),
            // Die Linie zeigt, wo der Inhalt darunter durchläuft.
            const Divider(height: 1),
          ],
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: Space.l),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Eintrag eines Menüs: Symbol und Text, beim Löschen in Rot. Alle Menüs der
/// App sehen so gleich aus.
PopupMenuItem<T> menuEntry<T>(T value, IconData icon, String label, {bool destructive = false, bool enabled = true}) =>
    PopupMenuItem<T>(
      value: value,
      enabled: enabled,
      height: 48,
      // Gesperrt ist auch ein Eintrag zum Löschen grau wie die übrigen: Rot
      // sähe aus, als ließe er sich tippen.
      child: MenuEntry(icon: icon, label: label, destructive: destructive && enabled),
    );

class MenuEntry extends StatelessWidget {
  const MenuEntry({super.key, required this.icon, required this.label, this.destructive = false});

  final IconData icon;
  final String label;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final color = destructive ? s.error : null;
    return Row(
      children: [
        Icon(icon, size: 20, color: color ?? s.onSurfaceVariant),
        const SizedBox(width: Space.m),
        Flexible(child: Text(label, style: TextStyle(color: color))),
      ],
    );
  }
}

/// Pfeil unten rechts, der eine lange Liste an ihren Anfang zurückführt
/// (Stove am 18.12.2026). Er erscheint erst, wenn oben etwas weggescrollt
/// ist, und ist leise gehalten: Grün bleibt dem vorbehalten, was die Seite
/// tut. Gehört in `Scaffold.floatingActionButton`, dort rückt er über
/// Fußleisten und Meldungen.
class ToTopButton extends StatelessWidget {
  const ToTopButton({super.key, required this.shown, required this.onPressed});

  /// Ob oben etwas weggescrollt ist.
  final bool shown;
  final VoidCallback onPressed;

  /// So viel Platz lässt eine Liste mit Pfeil an ihrem Ende, damit die
  /// letzte Zeile nicht unter ihm liegen bleibt.
  static const double clearance = 72;

  /// Wo eine senkrechte Liste steht, aus dem, was sie beim Scrollen und bei
  /// geänderter Länge meldet; Zeilen, die waagerecht scrollen, zählen nicht.
  static ScrollMetrics? vertical(Notification notification) {
    final metrics = switch (notification) {
      ScrollNotification(:final metrics) => metrics,
      ScrollMetricsNotification(:final metrics) => metrics,
      _ => null,
    };
    return metrics?.axis == Axis.vertical ? metrics : null;
  }

  /// Zeigt oder verbirgt den Pfeil auf eine Meldung der Liste hin. Meldet
  /// sie sich mitten im Aufbau eines Bilds, geschieht es gleich danach.
  static void apply(VoidCallback change) {
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => change());
    } else {
      change();
    }
  }

  /// Wohin der Pfeil führt: an den Anfang, zügig auch bei tausend Karten.
  static Future<void> scrollToStart(BuildContext context, ScrollController controller) async {
    if (!controller.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) return controller.jumpTo(0);
    await controller.animateTo(0, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
  }

  /// Dasselbe für eine einzelne Liste, wo mehrere am selben Regler hängen
  /// (die Reiter liegen nebeneinander in einer Route): [list] ist der Ort,
  /// von dem aus sie sich beim Scrollen meldet (`ScrollNotification.context`).
  static Future<void> scrollListToStart(BuildContext context, BuildContext? list) async {
    final position = list != null && list.mounted ? Scrollable.maybeOf(list)?.position : null;
    if (position == null) return;
    if (MediaQuery.disableAnimationsOf(context)) return position.jumpTo(0);
    await position.animateTo(0, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(scale: Tween<double>(begin: 0.85, end: 1).animate(animation), child: child),
      ),
      child: !shown
          ? const SizedBox.shrink()
          : FloatingActionButton.small(
              // Mehrere Seiten mit Pfeil liegen in einer Route nebeneinander.
              heroTag: null,
              tooltip: tr('Nach oben', 'Back to top'),
              backgroundColor: s.surfaceContainerHighest,
              foregroundColor: s.onSurface,
              shape: RoundedRectangleBorder(
                borderRadius: Corner.smallAll,
                side: BorderSide(color: s.outlineVariant),
              ),
              onPressed: onPressed,
              child: const Icon(Icons.arrow_upward),
            ),
    );
  }
}

/// Aussehen des Knopfs, der in einer Rückfrage löscht oder entfernt: rot wie
/// die Zeile oder der Menüeintrag, die die Rückfrage öffnen. Grün hieße
/// „weiter“, und das gerade an dem Knopf, der sich nicht rückgängig machen
/// lässt.
ButtonStyle destructiveButton(BuildContext context) {
  final s = Theme.of(context).colorScheme;
  return FilledButton.styleFrom(backgroundColor: s.error, foregroundColor: s.onError);
}

/// Filter, der eine Liste zur Wahl öffnet, im Aussehen eines Chips: mit
/// Rahmen wie die übrigen Filter, hervorgehoben, sobald etwas gewählt ist.
class MenuChip<T> extends StatelessWidget {
  const MenuChip({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.allLabel,
    this.plain = false,
  });

  /// Aufschrift, solange nichts gewählt ist.
  final String label;
  final T? value;
  final List<(T, String)> items;
  final ValueChanged<T?> onChanged;

  /// Eintrag für „alle“ ganz oben; ohne Angabe fehlt er.
  final String? allLabel;

  /// Der Chip filtert nicht, er zeigt eine Einstellung, die immer einen Wert
  /// hat (etwa das Format eines Spiels): mit Rahmen statt hervorgehoben, denn
  /// hervorgehoben heißt „hier ist gefiltert“. Die Tippfläche ist dann wie
  /// bei [SheetChip] 44 Punkt hoch.
  final bool plain;

  @override
  Widget build(BuildContext context) {
    final selected = value != null;
    final shown = selected ? items.where((i) => i.$1 == value).map((i) => i.$2).firstOrNull ?? label : label;
    return PopupMenuButton<Object>(
      tooltip: label,
      onSelected: (v) => onChanged(v is _None ? null : v as T),
      itemBuilder: (context) => [
        if (allLabel != null) CheckedPopupMenuItem<Object>(value: const _None(), checked: !selected, child: Text(allLabel!)),
        for (final (v, l) in items)
          CheckedPopupMenuItem<Object>(value: v as Object, checked: v == value, child: Text(l)),
      ],
      child: plain
          ? SizedBox(height: 44, child: Center(widthFactor: 1, child: _ChipFace(label: shown, selected: false)))
          : _ChipFace(label: shown, selected: selected),
    );
  }
}

/// Filter im selben Aussehen wie [MenuChip], der statt einer Liste ein Blatt
/// öffnet, etwa die Ordner.
class SheetChip extends StatelessWidget {
  const SheetChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.tooltip,
    this.icon,
    this.iconColor,
    this.accent,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? tooltip;

  /// Kleines Zeichen vor dem Text, etwa der Haken für „passt“.
  final IconData? icon;
  final Color? iconColor;

  /// Farbe für Text, Zeichen und Rahmen, wo der Chip auf etwas Offenes
  /// hinweist (Bernstein), statt nur eine Wahl zu zeigen.
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip ?? label,
      // Die Tippfläche ist 44 Punkt hoch, das Gesicht bleibt so hoch wie die
      // Chips daneben.
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Center(
            widthFactor: 1,
            child: _ChipFace(label: label, selected: selected, icon: icon, iconColor: iconColor, accent: accent),
          ),
        ),
      ),
    );
  }
}

/// Das Gesicht eines Filters mit Pfeil: Rahmen wie die übrigen Chips,
/// hervorgehoben, sobald etwas gewählt ist.
class _ChipFace extends StatelessWidget {
  const _ChipFace({required this.label, required this.selected, this.icon, this.iconColor, this.accent});

  final String label;
  final bool selected;
  final IconData? icon;
  final Color? iconColor;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    // Gewählt in derselben Farbe wie die Chips daneben (chipTheme): Ein
    // zweiter, grauerer Ton sah nach einem anderen Zustand aus.
    return Container(
      height: 32,
      padding: const EdgeInsets.only(left: 12, right: 6),
      decoration: BoxDecoration(
        color: selected ? s.primaryContainer : null,
        border: Border.all(color: selected ? s.primaryContainer : (accent ?? s.outlineVariant)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Icon(icon, size: 16, color: iconColor ?? accent ?? s.onSurfaceVariant),
            ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge?.copyWith(color: selected ? s.onPrimaryContainer : (accent ?? s.onSurface)),
            ),
          ),
          Icon(Icons.arrow_drop_down, size: 20, color: accent ?? s.onSurfaceVariant),
        ],
      ),
    );
  }
}

class _None {
  const _None();
}

