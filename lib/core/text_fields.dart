import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Schreibmarke und Markierung in Eingabefeldern: so hoch wie die Schrift,
/// nicht wie die Zeile.
///
/// Die Texte der App haben die Zeilenhöhe 1,4. Ohne Angabe ist die
/// Schreibmarke so hoch wie die ganze Zeile, auf dem iPhone sogar 2 Punkte
/// höher, und ragte über Markierung und Feld hinaus (Stove, 09.12.2026).
abstract final class Caret {
  /// Für `TextField.cursorHeight`; [style] nur, wenn das Feld eine andere
  /// Schrift als `bodyLarge` hat.
  static double height(BuildContext context, [TextStyle? style]) {
    final size = (style ?? Theme.of(context).textTheme.bodyLarge)?.fontSize ?? 16;
    final text = size * 1.2;
    // Flutter zeichnet die Marke auf Apple-Geräten 2 Punkte höher als
    // angegeben (RenderEditable._computeCaretPrototype).
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS || TargetPlatform.macOS => text - 2,
      _ => text,
    };
  }

  /// Für `TextField.selectionHeightStyle`: Die Markierung umfasst die
  /// Schrift, nicht den Zeilenabstand, und ist so hoch wie die Marke.
  static const ui.BoxHeightStyle selection = ui.BoxHeightStyle.tight;
}

/// Schließt die Tastatur, wenn ein Blatt, ein Dialog oder eine Seite zugeht.
///
/// Flutter gibt beim Zurückkehren den Fokus an das Feld zurück, das darunter
/// zuletzt aktiv war, und holt damit die Tastatur wieder hoch, obwohl man
/// gerade etwas geschlossen hat.
class CloseKeyboardOnReturn extends NavigatorObserver {
  void _forget(Route<dynamic>? below) {
    if (below is! ModalRoute || !below.isCurrent) return;
    final context = below.subtreeContext;
    if (context == null || !context.mounted) return;
    FocusNode? node = FocusScope.of(context).focusedChild;
    while (node is FocusScopeNode) {
      node = node.focusedChild;
    }
    if (node != null && _isTextField(node)) node.unfocus();
  }

  static bool _isTextField(FocusNode node) {
    final context = node.context;
    if (context == null || !context.mounted) return false;
    return context.widget is EditableText || context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _forget(previousRoute);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _forget(previousRoute);
}

/// Ein Tippen neben ein Eingabefeld schließt die Tastatur, wie man es von
/// Apps auf dem iPhone kennt. Flutter tut das von sich aus nur am Computer.
class CloseKeyboardOnTapOutside extends StatelessWidget {
  const CloseKeyboardOnTapOutside({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Actions(
    actions: <Type, Action<Intent>>{
      EditableTextTapOutsideIntent: CallbackAction<EditableTextTapOutsideIntent>(
        onInvoke: (intent) {
          intent.focusNode.unfocus();
          return null;
        },
      ),
    },
    child: child,
  );
}
