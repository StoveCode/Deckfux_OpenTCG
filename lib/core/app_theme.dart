import 'package:flutter/material.dart';

/// Name der App. Er steht nur hier und in den zwei Plattformdateien
/// (android/app/src/main/AndroidManifest.xml und ios/Runner/Info.plist),
/// damit er sich leicht tauschen lässt.
const appName = 'Deckfux';

/// Beschreibung, die sagt, wofür die App da ist. Gehört nicht zum Namen.
const appTagline = 'Scanner und Sammlung für MTG & YGO';

/// Version, wie sie in den Einstellungen steht. Ein Test hält sie mit der
/// pubspec.yaml gleich.
const appVersion = '0.9.10';

/// Schrift für Überschriften, Kartennamen und Beträge: eine Serifenbetonte,
/// wie auf Karteikarten. Fließtext bleibt in der Schrift des Systems.
const slabFont = 'ZillaSlab';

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

/// Das Aussehen der App. Grund ist der Filz eines Spieltischs, die Schrift
/// hat die Farbe von warmem Papier, Beträge stehen in Gold. Dazu kommt die
/// Folienkante aus `foil.dart` als Zeichen für alles, was sicher erkannt ist.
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
    final t = base.textTheme;
    final text = t.copyWith(
      displaySmall: slab(t.displaySmall, 36, FontWeight.w700),
      headlineMedium: slab(t.headlineMedium, 28, FontWeight.w700),
      headlineSmall: slab(t.headlineSmall, 23, FontWeight.w700),
      titleLarge: slab(t.titleLarge, 21, FontWeight.w600),
      titleMedium: slab(t.titleMedium, 18, FontWeight.w600),
      titleSmall: slab(t.titleSmall, 16, FontWeight.w600),
      bodySmall: t.bodySmall?.copyWith(color: s.onSurfaceVariant),
    );
    final rounded12 = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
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
        backgroundColor: s.surfaceContainerLow,
        elevation: 0,
        height: 66,
        indicatorColor: s.primaryContainer,
        iconTheme: WidgetStateProperty.resolveWith(
          (st) => IconThemeData(
            color: st.contains(WidgetState.selected) ? s.onPrimaryContainer : s.onSurfaceVariant,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (st) => TextStyle(
            fontSize: 12,
            fontWeight: st.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
            color: st.contains(WidgetState.selected) ? s.onSurface : s.onSurfaceVariant,
          ),
        ),
      ),
      cardTheme: CardThemeData(
        color: s.surfaceContainerLow,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: s.outlineVariant),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: const StadiumBorder(),
        side: BorderSide(color: s.outlineVariant),
        backgroundColor: s.surface,
        selectedColor: s.primaryContainer,
        showCheckmark: false,
        labelStyle: TextStyle(color: s.onSurface, fontWeight: FontWeight.w600),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: s.primaryContainer,
          selectedForegroundColor: s.onPrimaryContainer,
          foregroundColor: s.onSurfaceVariant,
          side: BorderSide(color: s.outlineVariant),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(shape: rounded12, textStyle: const TextStyle(fontWeight: FontWeight.w700)),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(shape: rounded12, side: BorderSide(color: s.outline)),
      ),
      textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(shape: rounded12)),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: s.primary,
        foregroundColor: s.onPrimary,
        elevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: s.surfaceContainerHigh,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: s.primary, width: 1.5),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: s.surfaceContainerLow,
        modalBackgroundColor: s.surfaceContainerLow,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      ),
      // Heller als die Eingabefelder, damit die sich im Dialog abheben.
      dialogTheme: DialogThemeData(
        backgroundColor: s.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: s.outlineVariant),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: s.surfaceContainerHigh,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: rounded12,
      ),
      dividerTheme: DividerThemeData(color: s.outlineVariant, thickness: 1, space: 1),
    );
  }
}
