import 'package:flutter/material.dart';

import 'language.dart';

/// Name der App. Er steht nur hier und in den zwei Plattformdateien
/// (android/app/src/main/AndroidManifest.xml und ios/Runner/Info.plist),
/// damit er sich leicht tauschen lässt.
const appName = 'Deckfux';

/// Beschreibung, die sagt, wofür die App da ist. Gehört nicht zum Namen.
String get appTagline => tr('Scanner und Sammlung für MTG & YGO', 'Scanner and collection for MTG & YGO');

/// Version, wie sie in den Einstellungen steht. Ein Test hält sie mit der
/// pubspec.yaml gleich.
const appVersion = '1.33.1';

/// Schrift für Überschriften, Kartennamen und Beträge: eine Serifenbetonte,
/// wie auf Karteikarten. Fließtext bleibt in der Schrift des Systems.
const slabFont = 'ZillaSlab';

/// Abstände der App. Alles, was Luft braucht, nimmt einen dieser Werte.
class Space {
  Space._();
  static const double xs = 4, s = 8, m = 12, l = 16, xl = 24;

  /// Rand links und rechts auf jeder Seite.
  static const page = EdgeInsets.symmetric(horizontal: l);
}

/// Eckenradius der App: einer für alles Kleine (Knöpfe, Felder, Karten,
/// Kacheln), einer für große Flächen, die von unten oder in die Mitte
/// kommen (Blätter, Dialoge).
class Corner {
  Corner._();
  static const double small = 12, large = 20;
  static final smallAll = BorderRadius.circular(small);
}

/// Dichte für Knöpfe, die enger stehen als üblich, etwa Minus und Plus um
/// eine Stückzahl: gezeichnet 40 Punkt, zu tippen 44. `VisualDensity.compact`
/// ließe nur 40 zum Tippen.
const snugButtons = VisualDensity(horizontal: -1, vertical: -1);

/// Beschriftung eines Segments, die nie umbricht. Wird es eng (schmales
/// Handy, breitere Schrift des Systems), schrumpft sie, statt in zwei Zeilen
/// zu fallen.
class SegmentLabel extends StatelessWidget {
  const SegmentLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1, softWrap: false));
  }
}

/// Das Aussehen der App: warmes Papier, Filzgrün für alles, was man
/// antippen kann oder was ausgewählt ist, Bernstein für das, was offen ist
/// und Aufmerksamkeit braucht, Rot nur für Fehler. Die Serifenschrift steht
/// nur in Seitentiteln und beim Wert der Sammlung, alles andere in der
/// Schrift des Systems. Keine Verläufe, keine Schatten.
class AppTheme {
  AppTheme._();

  static final ThemeData light = _build(_lightScheme);
  static final ThemeData dark = _build(_darkScheme);

  static final ColorScheme _darkScheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF0E5A49),
    brightness: Brightness.dark,
  ).copyWith(
    primary: const Color(0xFF6FE3C1),
    onPrimary: const Color(0xFF00382B),
    primaryContainer: const Color(0xFF14493D),
    onPrimaryContainer: const Color(0xFFB8F5E2),
    secondaryContainer: const Color(0xFF22332D),
    onSecondaryContainer: const Color(0xFFD5E8DF),
    tertiary: const Color(0xFFE8C77A),
    onTertiary: const Color(0xFF3D2E00),
    tertiaryContainer: const Color(0xFF4A3A0E),
    onTertiaryContainer: const Color(0xFFFBE7B5),
    surface: const Color(0xFF0F1614),
    surfaceDim: const Color(0xFF0F1614),
    surfaceBright: const Color(0xFF2B3632),
    surfaceContainerLowest: const Color(0xFF0A100E),
    surfaceContainerLow: const Color(0xFF141C19),
    surfaceContainer: const Color(0xFF18211E),
    surfaceContainerHigh: const Color(0xFF202A26),
    surfaceContainerHighest: const Color(0xFF2A3531),
    onSurface: const Color(0xFFEDE9DF),
    onSurfaceVariant: const Color(0xFFA9B5AF),
    outline: const Color(0xFF6F7C76),
    outlineVariant: const Color(0xFF2F3B36),
    surfaceTint: Colors.transparent,
  );

  static final ColorScheme _lightScheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF0E5A49),
  ).copyWith(
    primary: const Color(0xFF0E5A49),
    onPrimary: Colors.white,
    primaryContainer: const Color(0xFFC4EBDD),
    onPrimaryContainer: const Color(0xFF00201A),
    secondaryContainer: const Color(0xFFD9E8E0),
    onSecondaryContainer: const Color(0xFF0F1F1A),
    tertiary: const Color(0xFF7A5B12),
    onTertiary: Colors.white,
    tertiaryContainer: const Color(0xFFF7E3B0),
    onTertiaryContainer: const Color(0xFF261A00),
    surface: const Color(0xFFF6F3EA),
    surfaceDim: const Color(0xFFDED9CB),
    surfaceBright: const Color(0xFFFFFDF7),
    surfaceContainerLowest: const Color(0xFFFFFFFF),
    surfaceContainerLow: const Color(0xFFFBF9F2),
    surfaceContainer: const Color(0xFFEFEBE0),
    surfaceContainerHigh: const Color(0xFFE8E3D6),
    surfaceContainerHighest: const Color(0xFFE0DBCD),
    onSurface: const Color(0xFF17201D),
    onSurfaceVariant: const Color(0xFF4E5A55),
    outline: const Color(0xFF7C8882),
    outlineVariant: const Color(0xFFCFCBBD),
    surfaceTint: Colors.transparent,
  );

  static ThemeData _build(ColorScheme s) {
    final base = ThemeData(useMaterial3: true, colorScheme: s);
    TextStyle slab(TextStyle? from, double size, FontWeight weight) => (from ?? const TextStyle()).copyWith(
          fontFamily: slabFont,
          fontSize: size,
          fontWeight: weight,
          letterSpacing: 0,
          height: 1.2,
        );
    TextStyle sans(TextStyle? from, double size, FontWeight weight, {double height = 1.3}) =>
        (from ?? const TextStyle()).copyWith(fontSize: size, fontWeight: weight, letterSpacing: 0, height: height);
    final t = base.textTheme;
    final text = t.copyWith(
      displaySmall: slab(t.displaySmall, 34, FontWeight.w700),
      headlineMedium: slab(t.headlineMedium, 26, FontWeight.w700),
      headlineSmall: slab(t.headlineSmall, 24, FontWeight.w700),
      titleLarge: sans(t.titleLarge, 18, FontWeight.w600),
      titleMedium: sans(t.titleMedium, 16, FontWeight.w600),
      titleSmall: sans(t.titleSmall, 15, FontWeight.w600),
      bodyLarge: sans(t.bodyLarge, 16, FontWeight.w400, height: 1.4),
      bodyMedium: sans(t.bodyMedium, 14, FontWeight.w400, height: 1.4),
      bodySmall: sans(t.bodySmall, 12.5, FontWeight.w400, height: 1.35).copyWith(color: s.onSurfaceVariant),
      labelLarge: sans(t.labelLarge, 14, FontWeight.w600),
      labelMedium: sans(t.labelMedium, 12.5, FontWeight.w600),
    );
    final rounded = RoundedRectangleBorder(borderRadius: Corner.smallAll);
    const buttonSize = Size(64, 44);
    const buttonPadding = EdgeInsets.symmetric(horizontal: Space.l);
    return base.copyWith(
      textTheme: text,
      scaffoldBackgroundColor: s.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: s.surface,
        foregroundColor: s.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: text.headlineSmall?.copyWith(color: s.onSurface),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: s.surface,
        elevation: 0,
        height: 58,
        // Keine Pille um das gewählte Ziel: Die Farbe allein zeigt es, wie
        // bei den Tab-Leisten von iOS.
        indicatorColor: Colors.transparent,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        iconTheme: WidgetStateProperty.resolveWith(
          (st) => IconThemeData(
            size: 24,
            color: st.contains(WidgetState.selected) ? s.primary : s.onSurfaceVariant,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (st) => TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: st.contains(WidgetState.selected) ? s.primary : s.onSurfaceVariant,
          ),
        ),
      ),
      cardTheme: CardThemeData(
        color: s.surfaceContainerLowest,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: Space.xs),
        shape: RoundedRectangleBorder(borderRadius: Corner.smallAll, side: BorderSide(color: s.outlineVariant)),
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: Space.l),
        titleTextStyle: text.titleSmall?.copyWith(color: s.onSurface),
        subtitleTextStyle: text.bodySmall,
        shape: rounded,
      ),
      switchTheme: SwitchThemeData(
        trackOutlineColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.selected) ? null : s.outline),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        side: BorderSide(color: s.outlineVariant),
        backgroundColor: s.surface,
        selectedColor: s.primaryContainer,
        showCheckmark: false,
        labelStyle: text.labelLarge?.copyWith(color: s.onSurface),
        padding: const EdgeInsets.symmetric(horizontal: Space.xs),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: s.primaryContainer,
          selectedForegroundColor: s.onPrimaryContainer,
          foregroundColor: s.onSurfaceVariant,
          side: BorderSide(color: s.outlineVariant),
          textStyle: text.labelLarge,
          shape: rounded,
          minimumSize: const Size(0, 40),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(shape: rounded, minimumSize: buttonSize, padding: buttonPadding, textStyle: text.labelLarge),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: rounded,
          minimumSize: buttonSize,
          padding: buttonPadding,
          side: BorderSide(color: s.outlineVariant),
          foregroundColor: s.primary,
          textStyle: text.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(shape: rounded, textStyle: text.labelLarge)),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: s.primary,
        foregroundColor: s.onPrimary,
        elevation: 0,
        focusElevation: 0,
        hoverElevation: 0,
        highlightElevation: 0,
        shape: RoundedRectangleBorder(borderRadius: Corner.smallAll),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: s.surfaceContainer,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.m),
        border: OutlineInputBorder(borderRadius: Corner.smallAll, borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: Corner.smallAll, borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: Corner.smallAll,
          borderSide: BorderSide(color: s.primary, width: 1.5),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: s.surfaceContainerLow,
        modalBackgroundColor: s.surfaceContainerLow,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Corner.large))),
        showDragHandle: true,
      ),
      // Heller als die Eingabefelder, damit die sich im Dialog abheben. Die
      // Überschrift wie die der Blätter: Ohne Angabe nahm Flutter
      // headlineSmall, die Serifenschrift der Seitentitel.
      dialogTheme: DialogThemeData(
        backgroundColor: s.surfaceContainerLow,
        titleTextStyle: text.titleLarge?.copyWith(color: s.onSurface),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corner.large),
          side: BorderSide(color: s.outlineVariant),
        ),
      ),
      // Menüs öffnen unter dem Knopf, mit leiser Kante statt Schatten, die
      // Einträge mit Symbol (siehe MenuEntry).
      popupMenuTheme: PopupMenuThemeData(
        color: s.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        elevation: 2,
        position: PopupMenuPosition.under,
        menuPadding: const EdgeInsets.symmetric(vertical: Space.xs),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Corner.small),
          side: BorderSide(color: s.outlineVariant),
        ),
        textStyle: TextStyle(fontSize: 15, color: s.onSurface),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: rounded,
      ),
      iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: s.onSurfaceVariant)),
      dividerTheme: DividerThemeData(color: s.outlineVariant, thickness: 1, space: 1),
    );
  }
}
