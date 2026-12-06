import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';

/// Erster Start: Welche Sprache soll die App sprechen? Steht in beiden
/// Sprachen da, weil noch keine gewählt ist.
class LanguageScreen extends StatelessWidget {
  const LanguageScreen({super.key, required this.onChosen});

  final ValueChanged<AppLanguage> onChosen;

  static const _subtitles = {
    AppLanguage.de: 'Die App spricht Deutsch',
    AppLanguage.en: 'The app speaks English',
  };

  @override
  Widget build(BuildContext context) {
    return SetupPage(
      question: 'Sprache wählen · Choose your language', // l10n-ok: beide Sprachen
      child: Group(
        // Beide Sprachen, weil noch keine gewählt ist.
        footer: 'Später in den Einstellungen änderbar. Kartennamen bleiben in der Sprache der Karte.\n' // l10n-ok
            'You can change this later in Settings. Card names stay in the language of the card.',
        children: [
          for (final language in AppLanguage.values)
            GroupRow(
              key: ValueKey('sprache-${language.name}'),
              title: language.label,
              subtitle: _subtitles[language],
              chevron: true,
              onTap: () => onChosen(language),
            ),
        ],
      ),
    );
  }
}

/// Seite der Einrichtung beim ersten Start: Fuchs, Name, eine Frage und
/// darunter die Auswahl.
class SetupPage extends StatelessWidget {
  const SetupPage({super.key, required this.question, required this.child});

  final String question;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(Space.xl),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Image.asset('assets/fuchs.png', width: 96, height: 96, excludeFromSemantics: true),
                  const SizedBox(height: Space.l),
                  Text(
                    appName,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium?.copyWith(fontFamily: slabFont),
                  ),
                  const SizedBox(height: Space.s),
                  Text(
                    question,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(color: muted),
                  ),
                  const SizedBox(height: Space.xl),
                  child,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
