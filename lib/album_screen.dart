import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:photo_manager/photo_manager.dart';

import 'gallery.dart';
import 'photo_tile.dart';
import 'photo_viewer.dart';

/// Fürs Fotoalbum gesammelte Fotos, nach Aufnahmezeit. Langes Halten wählt aus;
/// kopiert werden die Originale der Auswahl oder alle.
class AlbumScreen extends StatefulWidget {
  const AlbumScreen({super.key, required this.gallery});
  final Gallery gallery;

  @override
  State<AlbumScreen> createState() => _AlbumScreenState();
}

class _AlbumScreenState extends State<AlbumScreen> {
  final Map<String, Future<Uint8List?>> _thumbs = {};
  final Set<String> _selected = {};

  /// Anteil 0–1, solange kopiert wird.
  double? _progress;

  Future<Uint8List?> _thumb(AssetEntity a) =>
      _thumbs.putIfAbsent(a.id, () => a.thumbnailDataWithSize(const ThumbnailSize.square(300)));

  void _toggle(AssetEntity a) => setState(() {
        if (!_selected.remove(a.id)) _selected.add(a.id);
      });

  Future<void> _remove() async {
    final ids = Set.of(_selected);
    await widget.gallery.setInAlbum(ids, false);
    if (!mounted) return;
    setState(_selected.clear);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${ids.length} aus der Sammlung entfernt'),
      action: SnackBarAction(
        label: 'Rückgängig',
        onPressed: () async {
          await widget.gallery.setInAlbum(ids, true);
          if (mounted) setState(() {});
        },
      ),
    ));
  }

  Future<void> _copy(List<AssetEntity> photos) async {
    setState(() => _progress = 0);
    final r = await widget.gallery.copyToAlbumFolder(
      photos,
      onProgress: (done) {
        if (mounted) setState(() => _progress = done / photos.length);
      },
    );
    if (!mounted) return;
    setState(() {
      _progress = null;
      if (r.failed == 0) _selected.clear();
    });
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(r.failed == 0 ? 'Fotos kopiert' : 'Nicht alle Fotos kopiert'),
        content: Text([
          if (r.copied > 0) '${r.copied} kopiert.',
          if (r.existing > 0) '${r.existing} waren schon im Ordner.',
          if (r.failed > 0) '${r.failed} fehlgeschlagen. Ist genug Speicher frei? Versuch es danach noch einmal.',
          'Ordner: ${Gallery.albumFolder}',
        ].join('\n')),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final photos = widget.gallery.album;
    final selecting = _selected.isNotEmpty;
    final copying = _progress != null;
    final toCopy = selecting ? [for (final a in photos) if (_selected.contains(a.id)) a] : photos;

    final months = <String, List<AssetEntity>>{};
    for (final a in photos) {
      months.putIfAbsent(DateFormat('MMMM yyyy', 'de').format(a.createDateTime), () => []).add(a);
    }

    return PopScope(
      canPop: !selecting && !copying,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !copying) setState(_selected.clear);
      },
      child: Scaffold(
        appBar: AppBar(
          leading: selecting
              ? IconButton(
                  tooltip: 'Auswahl aufheben',
                  onPressed: copying ? null : () => setState(_selected.clear),
                  icon: const Icon(Icons.close),
                )
              : null,
          title: Text(selecting ? '${_selected.length} ausgewählt' : 'Fotoalbum (${photos.length})'),
          actions: [
            if (photos.isNotEmpty)
              IconButton(
                tooltip: 'Alle auswählen',
                onPressed: copying ? null : () => setState(() => _selected.addAll(photos.map((a) => a.id))),
                icon: const Icon(Icons.select_all),
              ),
            if (selecting)
              IconButton(
                tooltip: 'Aus der Sammlung entfernen',
                onPressed: copying ? null : _remove,
                icon: const Icon(Icons.bookmark_remove_outlined),
              ),
          ],
        ),
        body: photos.isEmpty
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(48),
                  child: Text(
                    'Noch keine Fotos gesammelt.\n\nTippe beim Sortieren oben auf dem Foto auf „Album“.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            : CustomScrollView(
                slivers: [
                  for (final MapEntry(key: month, value: list) in months.entries) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                        child: Text(month, style: Theme.of(context).textTheme.titleMedium),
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
                        itemBuilder: (_, i) {
                          final a = list[i];
                          return PhotoTile(
                            thumb: _thumb(a),
                            selected: _selected.contains(a.id),
                            onTap: () {
                              if (copying) return;
                              selecting ? _toggle(a) : PhotoViewer.open(context, a, preview: _thumb(a));
                            },
                            onLongPress: copying ? null : () => _toggle(a),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
        bottomNavigationBar: photos.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: copying
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('Originale werden kopiert …'),
                            const SizedBox(height: 8),
                            LinearProgressIndicator(value: _progress),
                          ],
                        )
                      : FilledButton.icon(
                          onPressed: () => _copy(toCopy),
                          icon: const Icon(Icons.folder_copy_outlined),
                          label: Text(selecting
                              ? '${toCopy.length} in Album-Ordner kopieren'
                              : 'Alle ${toCopy.length} in Album-Ordner kopieren'),
                        ),
                ),
              ),
      ),
    );
  }
}
