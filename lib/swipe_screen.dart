import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:photo_manager/photo_manager.dart';

import 'gallery.dart';
import 'photo_viewer.dart';

class SwipeScreen extends StatefulWidget {
  const SwipeScreen({super.key, required this.gallery, required this.group});
  final Gallery gallery;
  final PhotoGroup group;

  @override
  State<SwipeScreen> createState() => _SwipeScreenState();
}

class _SwipeScreenState extends State<SwipeScreen> with SingleTickerProviderStateMixin {
  late final List<AssetEntity> _assets = widget.group.assets;
  final List<Decision> _pending = [];
  final Map<String, Future<Uint8List?>> _images = {};
  int _index = 0;
  bool _saving = false;

  Offset _drag = Offset.zero;
  late final AnimationController _fly = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  )..addListener(() => setState(() => _drag = _flyAnim!.value));
  Animation<Offset>? _flyAnim;

  static const _threshold = 110.0;

  AssetEntity? get _current => _index < _assets.length ? _assets[_index] : null;

  @override
  void dispose() {
    _fly.dispose();
    super.dispose();
  }

  Future<Uint8List?> _image(AssetEntity a) => _images.putIfAbsent(
        a.id,
        () => a.thumbnailDataWithSize(const ThumbnailSize(1080, 1440), quality: 85),
      );

  // ---------- Entscheidungen ----------

  Future<void> _decide(Swipe swipe) async {
    final asset = _current;
    if (asset == null || _fly.isAnimating || _saving) return;
    String? target;
    if (swipe == Swipe.move) {
      target = await _pickFolder(asset);
      if (target == null || !mounted) {
        if (mounted) _animateTo(Offset.zero);
        return;
      }
    }
    final size = MediaQuery.sizeOf(context);
    await _animateTo(switch (swipe) {
      Swipe.delete => Offset(-size.width * 1.5, _drag.dy),
      Swipe.keep => Offset(size.width * 1.5, _drag.dy),
      Swipe.move => Offset(_drag.dx, -size.height),
    });
    setState(() {
      _pending.add(Decision(asset, swipe, target));
      _index++;
      _drag = Offset.zero;
    });
  }

  Future<void> _animateTo(Offset end) async {
    _flyAnim = Tween(begin: _drag, end: end).animate(CurvedAnimation(parent: _fly, curve: Curves.easeOut));
    await _fly.forward(from: 0);
  }

  void _undo() {
    if (_pending.isEmpty) return;
    setState(() {
      _pending.removeLast();
      _index--;
      _drag = Offset.zero;
    });
  }

  void _onPanEnd(DragEndDetails _) {
    final d = _drag;
    if (d.dy < -_threshold && d.dy.abs() > d.dx.abs()) {
      _decide(Swipe.move);
    } else if (d.dx > _threshold) {
      _decide(Swipe.keep);
    } else if (d.dx < -_threshold) {
      _decide(Swipe.delete);
    } else {
      _animateTo(Offset.zero);
    }
  }

  // ---------- Speichern / Abbrechen ----------

  Future<void> _save({required bool close}) async {
    if (_pending.isEmpty) {
      if (close) Navigator.pop(context);
      return;
    }
    setState(() => _saving = true);
    final r = await widget.gallery.apply(List.of(_pending));
    if (!mounted) return;
    setState(() {
      _pending.clear();
      _saving = false;
    });
    final parts = [
      if (r.trashed > 0) '${r.trashed} gelöscht',
      if (r.moved > 0) '${r.moved} verschoben',
      if (r.kept > 0) '${r.kept} behalten',
      if (r.failed > 0) '${r.failed} nicht ausgeführt',
    ];
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(parts.join(' · '))));
    if (close || _current == null) Navigator.pop(context);
  }

  Future<void> _cancel() async {
    if (_pending.isEmpty) {
      Navigator.pop(context);
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Abbrechen?'),
        content: Text('${_pending.length} ungespeicherte Entscheidungen gehen verloren.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Weiter sortieren')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Verwerfen')),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.pop(context);
  }

  // ---------- Ordnerauswahl ----------

  Future<String?> _pickFolder(AssetEntity asset) async {
    final gallery = widget.gallery;
    final path = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => StatefulBuilder(builder: (c, setSheet) {
        final choices = gallery.folders.where((f) => f.path != asset.relativePath);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.6),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text('In Ordner verschieben', style: Theme.of(c).textTheme.titleMedium)),
                      SegmentedButton<FolderSort>(
                        showSelectedIcon: false,
                        style: const ButtonStyle(visualDensity: VisualDensity.compact),
                        segments: const [
                          ButtonSegment(value: FolderSort.frequent, icon: Icon(Icons.bar_chart_rounded), tooltip: 'Häufigkeit'),
                          ButtonSegment(value: FolderSort.alphabet, icon: Icon(Icons.sort_by_alpha_rounded), tooltip: 'Alphabet'),
                          ButtonSegment(value: FolderSort.recent, icon: Icon(Icons.history_rounded), tooltip: 'Zuletzt verwendet'),
                        ],
                        selected: {gallery.folderSort},
                        onSelectionChanged: (v) async {
                          await gallery.setFolderSort(v.first);
                          setSheet(() {});
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final f in choices)
                        FilledButton.tonal(
                          onPressed: () => Navigator.pop(c, f.path),
                          child: Text(f.name),
                        ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final name = await _askFolderName(c);
                          if (name != null && c.mounted) Navigator.pop(c, 'Pictures/$name/');
                        },
                        icon: const Icon(Icons.create_new_folder_outlined),
                        label: const Text('Neuer Ordner'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      }),
    );
    if (path != null) await gallery.markUsed(path);
    return path;
  }

  Future<String?> _askFolderName(BuildContext context) {
    final ctrl = TextEditingController();
    String? valid() {
      final n = ctrl.text.trim();
      return n.isEmpty || n.contains(RegExp(r'[/\\:*?"<>|]')) ? null : n;
    }

    return showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Neuer Ordner'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Name', helperText: 'Wird unter „Bilder“ angelegt'),
          onSubmitted: (_) => Navigator.pop(c, valid()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(c, valid()), child: const Text('Anlegen')),
        ],
      ),
    );
  }

  // ---------- UI ----------

  @override
  Widget build(BuildContext context) {
    final current = _current;
    return PopScope(
      canPop: _pending.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: Scaffold(
        appBar: AppBar(
          leadingWidth: 110,
          leading: TextButton(onPressed: _saving ? null : _cancel, child: const Text('Abbrechen')),
          title: Column(
            children: [
              Text(widget.group.title),
              Text(
                '${math.min(_index + 1, _assets.length)} / ${_assets.length}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          centerTitle: true,
          actions: [
            IconButton(
              tooltip: 'Rückgängig',
              onPressed: _pending.isEmpty || _saving ? null : _undo,
              icon: const Icon(Icons.undo),
            ),
            TextButton(
              onPressed: _pending.isEmpty || _saving ? null : () => _save(close: false),
              child: const Text('Speichern'),
            ),
          ],
        ),
        body: SafeArea(
          child: _saving
              ? const Center(child: CircularProgressIndicator())
              : current == null
                  ? _summary()
                  : Column(
                      children: [
                        Expanded(child: _cardStack(current)),
                        _actionButtons(),
                      ],
                    ),
        ),
      ),
    );
  }

  Widget _cardStack(AssetEntity current) {
    final next = _index + 1 < _assets.length ? _assets[_index + 1] : null;
    final w = MediaQuery.sizeOf(context).width;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Stack(
        children: [
          if (next != null) Positioned.fill(child: Transform.scale(scale: 0.95, child: _card(next))),
          Positioned.fill(
            child: GestureDetector(
              onPanUpdate: (d) {
                if (!_fly.isAnimating) setState(() => _drag += d.delta);
              },
              onPanEnd: _onPanEnd,
              onTap: () => PhotoViewer.open(context, current, preview: _image(current)),
              child: Transform.translate(
                offset: _drag,
                child: Transform.rotate(
                  angle: (_drag.dx / w) * 0.35,
                  child: Stack(
                    children: [
                      Positioned.fill(child: _card(current)),
                      _stamp(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(AssetEntity a) {
    return Card(
      key: ValueKey(a.id),
      clipBehavior: Clip.antiAlias,
      elevation: 4,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: Colors.black),
          FutureBuilder(
            future: _image(a),
            builder: (_, s) => s.data == null
                ? const Center(child: CircularProgressIndicator())
                : Image.memory(s.data!, fit: BoxFit.contain, gaplessPlayback: true),
          ),
          if (a.type == AssetType.video)
            const Center(child: Icon(Icons.play_circle_outline, size: 72, color: Colors.white70)),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 12),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [Colors.black87, Colors.transparent],
                ),
              ),
              child: Text(
                '${DateFormat('d. MMMM yyyy, HH:mm', 'de').format(a.createDateTime)}  ·  ${folderName(a.relativePath)}',
                style: const TextStyle(color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static const _red = Color(0xFFFF4D67);
  static const _green = Color(0xFF22C55E);
  static const _blue = Color(0xFF3B82F6);

  static (IconData, Color, String) _style(Swipe s) => switch (s) {
        Swipe.delete => (Icons.delete_rounded, _red, 'Löschen'),
        Swipe.keep => (Icons.favorite_rounded, _green, 'Behalten'),
        Swipe.move => (Icons.folder_rounded, _blue, 'Ordner'),
      };

  /// Zeigt beim Ziehen an, was passiert: farbiger Schleier und Symbol.
  Widget _stamp() {
    final d = _drag;
    final (Swipe swipe, double strength) = d.dy < 0 && d.dy.abs() > d.dx.abs()
        ? (Swipe.move, -d.dy)
        : d.dx > 0
            ? (Swipe.keep, d.dx)
            : (Swipe.delete, -d.dx);
    final o = (strength / _threshold).clamp(0.0, 1.0);
    if (o == 0) return const SizedBox.shrink();
    final (icon, color, label) = _style(swipe);
    return Positioned.fill(
      child: IgnorePointer(
        child: Padding(
          padding: const EdgeInsets.all(4), // Card-Rand
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  colors: [color.withValues(alpha: 0.55 * o), color.withValues(alpha: 0.15 * o)],
                ),
              ),
              child: Center(
                child: Opacity(
                  opacity: o,
                  child: Transform.scale(
                    scale: 0.7 + 0.3 * o,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 96,
                          height: 96,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            boxShadow: [BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 24)],
                          ),
                          child: Icon(icon, color: Colors.white, size: 48),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          label,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w600,
                            shadows: [Shadow(blurRadius: 8, color: Colors.black54)],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _actionButtons() {
    final scheme = Theme.of(context).colorScheme;
    Widget btn(Swipe s, double size) {
      final (icon, color, label) = _style(s);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: scheme.surfaceContainerHigh,
            shape: const CircleBorder(),
            elevation: 3,
            shadowColor: Colors.black26,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => _decide(s),
              child: SizedBox.square(
                dimension: size,
                child: Icon(icon, color: color, size: size * 0.46, semanticLabel: label),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [btn(Swipe.delete, 68), btn(Swipe.move, 54), btn(Swipe.keep, 68)],
      ),
    );
  }

  Widget _summary() {
    int count(Swipe s) => _pending.where((d) => d.swipe == s).length;
    final t = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_circle_outline, size: 72, color: Colors.green),
            const SizedBox(height: 16),
            Text('${widget.group.title} durchgesehen', style: t.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: 24),
            if (_pending.isEmpty)
              Text('Alles gespeichert.', style: t.bodyLarge)
            else ...[
              _summaryRow(Swipe.delete, 'In den Papierkorb', count(Swipe.delete)),
              _summaryRow(Swipe.move, 'Verschieben', count(Swipe.move)),
              _summaryRow(Swipe.keep, 'Behalten', count(Swipe.keep)),
            ],
            const SizedBox(height: 32),
            FilledButton.icon(
              onPressed: () => _save(close: true),
              icon: const Icon(Icons.check),
              label: Text(_pending.isEmpty ? 'Fertig' : 'Bestätigen'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _summaryRow(Swipe s, String label, int n) => ListTile(
        leading: Icon(_style(s).$1, color: _style(s).$2),
        title: Text(label),
        trailing: Text('$n', style: Theme.of(context).textTheme.titleMedium),
      );
}
