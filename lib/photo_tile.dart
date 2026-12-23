import 'dart:typed_data';

import 'package:flutter/material.dart';

/// Quadratisches Vorschaubild für Foto-Raster.
class PhotoTile extends StatelessWidget {
  const PhotoTile({
    super.key,
    required this.thumb,
    required this.onTap,
    this.onLongPress,
    this.isVideo = false,
    this.selected = false,
  });

  final Future<Uint8List?> thumb;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool isVideo;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: isVideo ? 'Video' : 'Foto',
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: cs.surfaceContainerHighest),
              FutureBuilder(
                future: thumb,
                builder: (_, s) => s.data == null ? const SizedBox() : Image.memory(s.data!, fit: BoxFit.cover),
              ),
              if (isVideo)
                const Positioned(
                  right: 4,
                  bottom: 4,
                  child: Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 22),
                ),
              if (selected) ...[
                ColoredBox(color: cs.primary.withValues(alpha: 0.35)),
                const Positioned(
                  right: 4,
                  top: 4,
                  child: Icon(Icons.check_circle_rounded, color: Colors.white, size: 24),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
