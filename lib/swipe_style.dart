import 'package:flutter/material.dart';

import 'gallery.dart';

/// Symbol, Farbe und Bezeichnung je Wisch-Entscheidung, überall gleich.
(IconData, Color, String) swipeStyle(Swipe s) => switch (s) {
      Swipe.delete => (Icons.delete_rounded, const Color(0xFFFF4D67), 'Löschen'),
      Swipe.keep => (Icons.favorite_rounded, const Color(0xFF22C55E), 'Behalten'),
      Swipe.move => (Icons.folder_rounded, const Color(0xFF3B82F6), 'Ordner'),
      Swipe.skip => (Icons.schedule_rounded, const Color(0xFFF59E0B), 'Später'),
    };

/// Runder, schwebender Aktionsknopf mit Beschriftung.
class SwipeButton extends StatelessWidget {
  const SwipeButton({
    super.key,
    required this.swipe,
    required this.size,
    required this.onTap,
    this.onLongPress,
    this.selected = false,
  });

  final Swipe swipe;
  final double size;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, color, label) = swipeStyle(swipe);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: selected ? color : scheme.surfaceContainerHigh,
          shape: const CircleBorder(),
          elevation: 3,
          shadowColor: Colors.black26,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            onLongPress: onLongPress,
            child: SizedBox.square(
              dimension: size,
              child: Icon(icon, color: selected ? Colors.white : color, size: size * 0.46, semanticLabel: label),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
      ],
    );
  }
}
