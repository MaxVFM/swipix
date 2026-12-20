import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:video_player/video_player.dart';

import 'gallery.dart';
import 'swipe_style.dart';

/// Vollbild mit Zoom (Fotos) bzw. Wiedergabe mit Zeitleiste (Videos).
/// Schließen über das Kreuz; bei Fotos auch per Tipp aufs Bild.
/// Mit [decide] zeigt es unten die Entscheidungsknöpfe und gibt die Wahl zurück.
class PhotoViewer extends StatefulWidget {
  const PhotoViewer({super.key, required this.asset, this.preview, this.decide = false, this.selected});
  final AssetEntity asset;

  /// Bereits geladenes Vorschaubild, wird bis zum scharfen Bild gezeigt.
  final Future<Uint8List?>? preview;
  final bool decide;
  final Swipe? selected;

  static Future<Swipe?> open(
    BuildContext context,
    AssetEntity asset, {
    Future<Uint8List?>? preview,
    bool decide = false,
    Swipe? selected,
  }) {
    return Navigator.push<Swipe>(
      context,
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.black,
        pageBuilder: (_, _, _) => PhotoViewer(asset: asset, preview: preview, decide: decide, selected: selected),
        transitionsBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  bool get _isVideo => widget.asset.type == AssetType.video;
  late final Future<Uint8List?> _full = _loadFull();
  VideoPlayerController? _video;
  bool _videoFailed = false;

  @override
  void initState() {
    super.initState();
    if (_isVideo) _initVideo();
  }

  Future<void> _initVideo() async {
    try {
      final file = await widget.asset.file;
      if (file == null) throw StateError('Datei nicht gefunden');
      final c = VideoPlayerController.file(file);
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      c.addListener(() => setState(() {}));
      setState(() => _video = c);
      await c.play();
    } catch (_) {
      if (mounted) setState(() => _videoFailed = true);
    }
  }

  @override
  void dispose() {
    _video?.dispose();
    super.dispose();
  }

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

  void _togglePlay() {
    final c = _video;
    if (c == null) return;
    c.value.isPlaying ? c.pause() : c.play();
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple, brightness: Brightness.dark)),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Positioned.fill(
              child: Column(
                children: [
                  Expanded(child: _isVideo ? _videoView() : _photoView()),
                  if (_isVideo && _video != null) _videoControls(_video!),
                  if (widget.decide) _decisionBar(),
                ],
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
      ),
    );
  }

  Widget _image(Future<Uint8List?>? f, Widget fallback) => FutureBuilder(
        future: f,
        builder: (_, s) =>
            s.data != null ? Image.memory(s.data!, fit: BoxFit.contain, gaplessPlayback: true) : fallback,
      );

  Widget _photoView() => GestureDetector(
        onTap: () => Navigator.pop(context),
        child: InteractiveViewer(
          maxScale: 8,
          child: Center(child: _image(_full, _image(widget.preview, const CircularProgressIndicator()))),
        ),
      );

  Widget _videoView() {
    final c = _video;
    if (c == null) {
      return Center(
        child: _videoFailed
            ? const Text('Video kann nicht abgespielt werden.', style: TextStyle(color: Colors.white70))
            : _image(widget.preview, const CircularProgressIndicator()),
      );
    }
    return GestureDetector(
      onTap: _togglePlay,
      child: ColoredBox(
        color: Colors.black,
        child: Center(
          child: AspectRatio(
            aspectRatio: c.value.aspectRatio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                VideoPlayer(c),
                if (!c.value.isPlaying)
                  const Center(child: Icon(Icons.play_circle_fill_rounded, size: 80, color: Colors.white70)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _fmt(Duration d) {
    final s = d.inSeconds;
    final mm = (s ~/ 60) % 60, ss = (s % 60).toString().padLeft(2, '0');
    return d.inHours > 0 ? '${d.inHours}:${mm.toString().padLeft(2, '0')}:$ss' : '$mm:$ss';
  }

  Widget _videoControls(VideoPlayerController c) => SafeArea(
        top: false,
        bottom: !widget.decide,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 16, 8),
          child: Row(
            children: [
              IconButton(
                color: Colors.white,
                onPressed: _togglePlay,
                icon: Icon(c.value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded),
              ),
              Text(_fmt(c.value.position), style: const TextStyle(color: Colors.white70)),
              Expanded(
                child: VideoProgressIndicator(
                  c,
                  allowScrubbing: true,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
                  colors: const VideoProgressColors(
                    playedColor: Colors.white,
                    bufferedColor: Colors.white38,
                    backgroundColor: Colors.white24,
                  ),
                ),
              ),
              Text(_fmt(c.value.duration), style: const TextStyle(color: Colors.white70)),
            ],
          ),
        ),
      );

  Widget _decisionBar() => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              for (final s in [Swipe.delete, Swipe.move, Swipe.skip, Swipe.keep])
                SwipeButton(
                  swipe: s,
                  size: 56,
                  selected: s == widget.selected,
                  onTap: () => Navigator.pop(context, s),
                ),
            ],
          ),
        ),
      );
}
