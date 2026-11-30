import 'package:flutter/material.dart';

import '../platform/device.dart' as device;

/// Kartenbild mit Platzhalter. Auf dem Handy wird es einmal geladen und
/// danach aus dem Gerätespeicher gezeigt, im Browser übernimmt das der
/// Zwischenspeicher des Browsers.
class CardImage extends StatelessWidget {
  const CardImage({super.key, required this.url, this.width = 56});

  final String? url;
  final double width;

  @override
  Widget build(BuildContext context) {
    final height = width * 88 / 63;
    final placeholder = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      child: const Icon(Icons.style_outlined, size: 20),
    );
    if (url == null) return placeholder;
    return device.cardImageWidget(url!, width, height, placeholder);
  }
}
