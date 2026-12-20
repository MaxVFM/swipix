import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

/// Vollbild mit Zoom. Schließen per Tipp aufs Foto oder über das Kreuz.
class PhotoViewer extends StatefulWidget {
  const PhotoViewer({super.key, required this.asset, this.preview});
  final AssetEntity asset;

  /// Bereits geladenes Vorschaubild, wird bis zum scharfen Bild gezeigt.
  final Future<Uint8List?>? preview;

  static Future<void> open(BuildContext context, AssetEntity asset, {Future<Uint8List?>? preview}) {
    return Navigator.push(
      context,
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.black,
        pageBuilder: (_, _, _) => PhotoViewer(asset: asset, preview: preview),
        transitionsBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  late final Future<Uint8List?> _full = _loadFull();

  // Groß genug zum Zoomen, aber begrenzt, damit riesige Fotos den Speicher
  // nicht sprengen. Android dekodiert dabei auch HEIC.
  Future<Uint8List?> _loadFull() {
    final a = widget.asset;
    const maxSide = 4096;
    final w = a.orientatedWidth, h = a.orientatedHeight;
    final scale = w == 0 || h == 0 ? 1.0 : math.min(1.0, maxSide / math.max(w, h));
    final size = w == 0 || h == 0
        ? const ThumbnailSize(maxSide, maxSide)
        : ThumbnailSize((w * scale).round(), (h * scale).round());
    return a.thumbnailDataWithSize(size, quality: 95);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: () => Navigator.pop(context),
              child: InteractiveViewer(
                maxScale: 8,
                child: Center(
                  child: FutureBuilder(
                    future: _full,
                    builder: (_, full) => full.data != null
                        ? Image.memory(full.data!, fit: BoxFit.contain, gaplessPlayback: true)
                        : FutureBuilder(
                            future: widget.preview,
                            builder: (_, p) => p.data != null
                                ? Image.memory(p.data!, fit: BoxFit.contain, gaplessPlayback: true)
                                : const CircularProgressIndicator(),
                          ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: IconButton.filledTonal(
                  tooltip: 'Schließen',
                  style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
