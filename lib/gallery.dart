import 'dart:convert';
import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum Grouping { month, folder }

enum Swipe { delete, keep, move }

/// Sortierung der Ordner-Schnellauswahl.
enum FolderSort { frequent, alphabet, recent }

class Decision {
  Decision(this.asset, this.swipe, [this.targetFolder]);
  final AssetEntity asset;
  final Swipe swipe;

  /// MediaStore RELATIVE_PATH, z. B. "Pictures/Urlaub/".
  final String? targetFolder;
}

class PhotoGroup {
  PhotoGroup(this.title, this.assets);
  final String title;
  final List<AssetEntity> assets;
}

class Folder {
  Folder(this.path, this.count, this.lastUsed);
  final String path;
  final int count;

  /// Zuletzt als Ziel gewählt oder neuestes Foto darin (ms seit Epoche).
  final int lastUsed;
  String get name => folderName(path);
}

String folderName(String? relativePath) {
  final parts = (relativePath ?? '').split('/').where((p) => p.isNotEmpty);
  return parts.isEmpty ? 'Unbekannt' : parts.last;
}

class ApplyResult {
  int trashed = 0, moved = 0, kept = 0, failed = 0;
}

/// Liest die Galerie (MediaStore), merkt sich bereits sortierte Fotos
/// und führt die Wisch-Entscheidungen aus.
class Gallery {
  static const _reviewedKey = 'reviewed_ids';
  static const _usedKey = 'folder_used';
  static const _sortKey = 'folder_sort';
  static const _pageSize = 500;

  List<AssetEntity> _all = [];
  Set<String> _reviewed = {};
  Map<String, int> _used = {};
  FolderSort _folderSort = FolderSort.frequent;

  Future<bool> requestAccess() async {
    final state = await PhotoManager.requestPermissionExtend();
    return state.hasAccess;
  }

  /// Lädt alle Fotos seitenweise; [onProgress] erhält (geladen, gesamt).
  Future<void> load({void Function(int done, int total)? onProgress}) async {
    final prefs = await SharedPreferences.getInstance();
    _reviewed = (prefs.getStringList(_reviewedKey) ?? []).toSet();
    _folderSort = FolderSort.values[prefs.getInt(_sortKey) ?? 0];
    _used = Map<String, int>.from(jsonDecode(prefs.getString(_usedKey) ?? '{}') as Map);
    final paths = await PhotoManager.getAssetPathList(
      type: RequestType.common,
      onlyAll: true,
      filterOption: FilterOptionGroup(
        orders: [const OrderOption(type: OrderOptionType.createDate, asc: true)],
      ),
    );
    if (paths.isEmpty) {
      _all = [];
      return;
    }
    final all = paths.first;
    final total = await all.assetCountAsync;
    final loaded = <AssetEntity>[];
    onProgress?.call(0, total);
    for (var start = 0; start < total; start += _pageSize) {
      loaded.addAll(await all.getAssetListRange(start: start, end: math.min(start + _pageSize, total)));
      onProgress?.call(loaded.length, total);
    }
    _all = loaded;
    // Gemerkte Ordner ohne Fotos (gelöscht oder nie befüllt) vergessen.
    final folderPaths = _all.map((a) => a.relativePath).toSet();
    _used.removeWhere((p, _) => !folderPaths.contains(p));
    // Gelöschte Fotos aus der Merkliste entfernen, damit sie nicht wächst.
    final existing = _all.map((a) => a.id).toSet();
    if (_reviewed.any((id) => !existing.contains(id))) {
      _reviewed = _reviewed.intersection(existing);
      await prefs.setStringList(_reviewedKey, _reviewed.toList());
    }
  }

  bool get isEmpty => _all.isEmpty;

  FolderSort get folderSort => _folderSort;

  Future<void> setFolderSort(FolderSort sort) async {
    _folderSort = sort;
    await (await SharedPreferences.getInstance()).setInt(_sortKey, sort.index);
  }

  /// Merkt sich einen Zielordner für die Sortierung „Letzte“.
  Future<void> markUsed(String path) async {
    _used[path] = DateTime.now().millisecondsSinceEpoch;
    await (await SharedPreferences.getInstance()).setString(_usedKey, jsonEncode(_used));
  }

  /// Alle vorhandenen Ordner (plus in der App neu angelegte), sortiert nach [folderSort].
  List<Folder> get folders {
    final counts = <String, int>{};
    final latest = Map.of(_used);
    for (final a in _all) {
      final p = a.relativePath;
      if (p == null || p.isEmpty) continue;
      counts[p] = (counts[p] ?? 0) + 1;
      latest[p] = math.max(latest[p] ?? 0, a.createDateTime.millisecondsSinceEpoch);
    }
    final list = [for (final p in latest.keys) Folder(p, counts[p] ?? 0, latest[p]!)];
    switch (_folderSort) {
      case FolderSort.frequent:
        list.sort((a, b) => b.count.compareTo(a.count));
      case FolderSort.alphabet:
        list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      case FolderSort.recent:
        list.sort((a, b) => b.lastUsed.compareTo(a.lastUsed));
    }
    return list;
  }

  /// Noch nicht sortierte Fotos, gruppiert. Monate: neueste zuerst.
  List<PhotoGroup> groups(Grouping grouping) {
    final open = _all.where((a) => !_reviewed.contains(a.id));
    final map = <String, List<AssetEntity>>{};
    for (final a in open) {
      final key = grouping == Grouping.month
          ? DateFormat('yyyy-MM').format(a.createDateTime)
          : (a.relativePath ?? '');
      map.putIfAbsent(key, () => []).add(a);
    }
    final keys = map.keys.toList();
    if (grouping == Grouping.month) {
      keys.sort((a, b) => b.compareTo(a));
      return [
        for (final k in keys)
          PhotoGroup(
            DateFormat('MMMM yyyy', 'de').format(DateTime.parse('$k-01')),
            map[k]!,
          ),
      ];
    }
    keys.sort((a, b) => folderName(a).toLowerCase().compareTo(folderName(b).toLowerCase()));
    return [for (final k in keys) PhotoGroup(folderName(k), map[k]!)];
  }

  /// Führt die Entscheidungen aus. Android zeigt je Aktion eine
  /// Bestätigung, außer die App hat "Medienverwaltung" erhalten.
  Future<ApplyResult> apply(List<Decision> decisions) async {
    final result = ApplyResult();
    final done = <String>{};

    final toTrash = [for (final d in decisions) if (d.swipe == Swipe.delete) d.asset];
    if (toTrash.isNotEmpty) {
      final trashed = await PhotoManager.editor.android.moveToTrash(toTrash);
      result.trashed = trashed.length;
      result.failed += toTrash.length - trashed.length;
    }

    final byTarget = <String, List<AssetEntity>>{};
    for (final d in decisions.where((d) => d.swipe == Swipe.move)) {
      byTarget.putIfAbsent(d.targetFolder!, () => []).add(d.asset);
    }
    for (final MapEntry(key: target, value: assets) in byTarget.entries) {
      final ok = await PhotoManager.editor.android
          .moveAssetsToPath(entities: assets, targetPath: target);
      if (ok) {
        result.moved += assets.length;
        done.addAll(assets.map((a) => a.id));
      } else {
        result.failed += assets.length;
      }
    }

    for (final d in decisions.where((d) => d.swipe == Swipe.keep)) {
      done.add(d.asset.id);
      result.kept++;
    }

    if (done.isNotEmpty) {
      _reviewed.addAll(done);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_reviewedKey, _reviewed.toList());
    }
    return result;
  }
}
