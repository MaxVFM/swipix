import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import 'gallery.dart';
import 'swipe_style.dart';

/// Kontroll-Liste aller noch nicht gespeicherten Entscheidungen einer Art.
/// Tipp auf ein Vorschaubild öffnet das Foto, dort kann neu entschieden werden.
class DecisionList extends StatefulWidget {
  const DecisionList({super.key, required this.swipe, required this.pending, required this.onTap});
  final Swipe swipe;

  /// Die laufende Liste des Wisch-Bildschirms (wird dort geändert).
  final List<Decision> pending;
  final Future<void> Function(Decision d) onTap;

  @override
  State<DecisionList> createState() => _DecisionListState();
}

class _DecisionListState extends State<DecisionList> {
  final Map<String, Future<Uint8List?>> _thumbs = {};

  Future<Uint8List?> _thumb(AssetEntity a) =>
      _thumbs.putIfAbsent(a.id, () => a.thumbnailDataWithSize(const ThumbnailSize.square(300)));

  @override
  Widget build(BuildContext context) {
    final (icon, color, label) = swipeStyle(widget.swipe);
    final items = widget.pending.where((d) => d.swipe == widget.swipe).toList();
    final title = switch (widget.swipe) {
      Swipe.delete => 'In den Papierkorb',
      Swipe.keep => 'Behalten',
      Swipe.move => 'Verschieben',
      Swipe.skip => 'Später',
    };

    // Beim Verschieben nach Zielordner gruppiert.
    final sections = <String?, List<Decision>>{};
    for (final d in items) {
      sections.putIfAbsent(widget.swipe == Swipe.move ? d.targetFolder : null, () => []).add(d);
    }

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            CircleAvatar(radius: 14, backgroundColor: color, child: Icon(icon, size: 16, color: Colors.white)),
            const SizedBox(width: 12),
            Text('$title (${items.length})'),
          ],
        ),
      ),
      body: items.isEmpty
          ? Center(child: Text('Keine Fotos unter „$label“.'))
          : CustomScrollView(
              slivers: [
                for (final MapEntry(key: folder, value: list) in sections.entries) ...[
                  if (folder != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                        child: Row(
                          children: [
                            Icon(Icons.subdirectory_arrow_right_rounded, color: color),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(folderName(folder), style: Theme.of(context).textTheme.titleMedium),
                            ),
                            Text('${list.length}', style: Theme.of(context).textTheme.bodySmall),
                          ],
                        ),
                      ),
                    ),
                  SliverPadding(
                    padding: const EdgeInsets.all(8),
                    sliver: SliverGrid.builder(
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 130,
                        mainAxisSpacing: 6,
                        crossAxisSpacing: 6,
                      ),
                      itemCount: list.length,
                      itemBuilder: (_, i) => _tile(list[i]),
                    ),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _tile(Decision d) => GestureDetector(
        onTap: () async {
          await widget.onTap(d);
          if (mounted) setState(() {});
        },
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest),
              FutureBuilder(
                future: _thumb(d.asset),
                builder: (_, s) => s.data == null ? const SizedBox() : Image.memory(s.data!, fit: BoxFit.cover),
              ),
              if (d.asset.type == AssetType.video)
                const Positioned(
                  right: 4,
                  bottom: 4,
                  child: Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 22),
                ),
            ],
          ),
        ),
      );
}
