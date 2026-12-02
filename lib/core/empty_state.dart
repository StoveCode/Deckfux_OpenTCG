import 'package:flutter/material.dart';

/// Leere Liste: der Fuchs und ein Satz, was hier hingehört.
class EmptyState extends StatelessWidget {
  const EmptyState(this.text, {super.key, this.action, this.onAction});

  final String text;

  /// Ein Knopf darunter, der weiterhilft (etwa „Filter zurücksetzen“).
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Opacity(
              opacity: 0.9,
              child: Image.asset('assets/fuchs.png', width: 96, height: 96, excludeFromSemantics: true),
            ),
            const SizedBox(height: 16),
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            if (action != null && onAction != null) ...[
              const SizedBox(height: 16),
              OutlinedButton(onPressed: onAction, child: Text(action!)),
            ],
          ],
        ),
      ),
    );
  }
}
