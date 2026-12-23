import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum Grouping { month, folder }

/// skip = später: bleibt unsortiert und taucht beim nächsten Mal wieder auf.
enum Swipe { delete, keep, move, skip }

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
  PhotoGroup(this.title, this.all, this.open);
  final String title;

  /// Alle Fotos der Gruppe und die noch nicht sortierten, je nach Aufnahmezeit aufsteigend.
  final List<AssetEntity> all;
  final List<AssetEntity> open;
  bool get done => open.isEmpty;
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
  static const _albumKey = 'album_ids';
  static const _pageSize = 500;

  /// Ziel der Album-Kopien. Swipix blendet den Ordner beim Sortieren aus,
  /// sonst käme jedes gesammelte Foto doppelt vor.
  static const albumFolder = 'Pictures/Swipix Fotoalbum/';
  static const _albumChannel = MethodChannel('swipix/album');

  List<AssetEntity> _all = [];
  Set<String> _reviewed = {};
  Map<String, int> _used = {};
  Set<String> _album = {};
  FolderSort _folderSort = FolderSort.frequent;

  /// [PermissionState.limited]: Nur ausgewählte Fotos freigegeben (Android 14+).
  Future<PermissionState> requestAccess() => PhotoManager.requestPermissionExtend();

  /// Wie die Samsung-Galerie: nach Aufnahmezeit aufsteigend. MediaStore
  /// sortiert nur nach „hinzugefügt am“, darum hier.
  static int _byDate(AssetEntity a, AssetEntity b) {
    final c = (a.createDateSecond ?? 0).compareTo(b.createDateSecond ?? 0);
    return c != 0 ? c : a.id.compareTo(b.id);
  }

  /// Fotos, die in dieser Sitzung gelöscht wurden. Ein gerade laufender
  /// Abgleich könnte sie noch gelesen haben.
  final Set<String> _trashedIds = {};

  /// In dieser Sitzung verschobene Fotos (id → Zielordner), aus demselben Grund.
  final Map<String, String> _movedTo = {};

  Future<File> get _cacheFile async =>
      File('${(await getApplicationSupportDirectory()).path}/assets_cache.json');

  /// Lädt Einstellungen und die zuletzt gespeicherte Fotoliste.
  /// Gibt true zurück, wenn es eine gespeicherte Liste gab.
  Future<bool> loadCache() async {
    final prefs = await SharedPreferences.getInstance();
    _reviewed = (prefs.getStringList(_reviewedKey) ?? []).toSet();
    _album = (prefs.getStringList(_albumKey) ?? []).toSet();
    _folderSort = FolderSort.values[prefs.getInt(_sortKey) ?? 0];
    _used = Map<String, int>.from(jsonDecode(prefs.getString(_usedKey) ?? '{}') as Map);
    try {
      final file = await _cacheFile;
      if (!await file.exists()) return false;
      final text = await file.readAsString();
      final rows = await Isolate.run(() => jsonDecode(text) as List);
      _all = [for (final r in rows) _fromRow(r as List)]..sort(_byDate);
      return _all.isNotEmpty;
    } catch (_) {
      return false; // Kaputter Cache: einfach neu einlesen.
    }
  }

  /// Gleicht die Fotoliste mit der Galerie ab (seitenweise);
  /// [onProgress] erhält (geladen, gesamt).
  Future<void> refresh({void Function(int done, int total)? onProgress}) async {
    final paths = await PhotoManager.getAssetPathList(
      type: RequestType.common,
      onlyAll: true,
      // Ohne ignoreSize fehlen Fotos, deren Größe MediaStore (noch) nicht kennt.
      filterOption: FilterOptionGroup(
        imageOption: const FilterOption(sizeConstraint: SizeConstraint(ignoreSize: true)),
        videoOption: const FilterOption(sizeConstraint: SizeConstraint(ignoreSize: true)),
      ),
    );
    final loaded = <AssetEntity>[];
    if (paths.isNotEmpty) {
      final all = paths.first;
      final total = await all.assetCountAsync;
      onProgress?.call(0, total);
      for (var start = 0; start < total; start += _pageSize) {
        loaded.addAll(await all.getAssetListRange(start: start, end: math.min(start + _pageSize, total)));
        onProgress?.call(loaded.length, total);
      }
    }
    // Während des Abgleichs gespeicherte Änderungen nicht überschreiben.
    _all = [
      for (final a in loaded)
        if (!_trashedIds.contains(a.id) && a.relativePath != albumFolder)
          _movedTo.containsKey(a.id) ? a.copyWith(relativePath: _movedTo[a.id]) : a,
    ]..sort(_byDate);
    await _saveCache();

    // Gemerkte Ordner ohne Fotos (gelöscht oder nie befüllt) vergessen.
    final folderPaths = _all.map((a) => a.relativePath).toSet();
    _used.removeWhere((p, _) => !folderPaths.contains(p));
    // Gelöschte Fotos aus der Merkliste entfernen, damit sie nicht wächst.
    final existing = _all.map((a) => a.id).toSet();
    if (_reviewed.any((id) => !existing.contains(id))) {
      _reviewed = _reviewed.intersection(existing);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_reviewedKey, _reviewed.toList());
    }
  }

  Future<void> _saveCache() async {
    final rows = [for (final a in _all) _toRow(a)];
    final text = await Isolate.run(() => jsonEncode(rows));
    final file = await _cacheFile;
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(file.path); // atomar, damit kein halber Cache entsteht
  }

  static List<Object?> _toRow(AssetEntity a) => [
        a.id, a.typeInt, a.width, a.height, a.duration, a.orientation,
        a.createDateSecond, a.modifiedDateSecond, a.relativePath, a.title, a.mimeType, a.subtype,
      ];

  static AssetEntity _fromRow(List r) => AssetEntity(
        id: r[0] as String,
        typeInt: r[1] as int,
        width: r[2] as int,
        height: r[3] as int,
        duration: r[4] as int,
        orientation: r[5] as int,
        createDateSecond: r[6] as int?,
        modifiedDateSecond: r[7] as int?,
        relativePath: r[8] as String?,
        title: r[9] as String?,
        mimeType: r[10] as String?,
        subtype: r[11] as int,
      );

  bool get isEmpty => _all.isEmpty;

  // ---------- Fotoalbum-Sammlung ----------

  bool inAlbum(AssetEntity a) => _album.contains(a.id);

  /// Gesammelte Fotos nach Aufnahmezeit. Markierungen nicht auffindbarer Fotos
  /// bleiben gespeichert: aus dem Papierkorb zurückgeholt, sind sie wieder da.
  List<AssetEntity> get album => [for (final a in _all) if (_album.contains(a.id)) a];

  Future<void> setInAlbum(Set<String> ids, bool value) async {
    value ? _album.addAll(ids) : _album.removeAll(ids);
    await (await SharedPreferences.getInstance()).setStringList(_albumKey, _album.toList());
  }

  /// Kopiert die Originaldateien ohne Neukomprimierung nach [albumFolder].
  /// Der Dateiname beginnt mit der Aufnahmezeit, damit die Reihenfolge auch am
  /// PC und beim Druckdienst stimmt. Schon Kopiertes wird übersprungen.
  Future<({int copied, int existing, int failed})> copyToAlbumFolder(
    List<AssetEntity> photos, {
    void Function(int done)? onProgress,
  }) async {
    var copied = 0, existing = 0, failed = 0;
    for (final a in photos) {
      try {
        final isNew = await _albumChannel.invokeMethod<bool>('copy', {
          'id': int.parse(a.id),
          'name': '${DateFormat('yyyy-MM-dd_HH-mm-ss').format(a.createDateTime)}_${a.id}',
          'folder': albumFolder,
          'takenMs': a.createDateTime.millisecondsSinceEpoch,
        });
        isNew! ? copied++ : existing++;
      } on PlatformException {
        failed++;
      }
      onProgress?.call(copied + existing + failed);
    }
    return (copied: copied, existing: existing, failed: failed);
  }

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

  /// Alle Fotos gruppiert, mit den jeweils noch offenen. Monate: neueste zuerst.
  List<PhotoGroup> groups(Grouping grouping) {
    final map = <String, List<AssetEntity>>{};
    for (final a in _all) {
      final key = grouping == Grouping.month
          ? DateFormat('yyyy-MM').format(a.createDateTime)
          : (a.relativePath ?? '');
      map.putIfAbsent(key, () => []).add(a);
    }
    PhotoGroup group(String title, List<AssetEntity> all) =>
        PhotoGroup(title, all, [for (final a in all) if (!_reviewed.contains(a.id)) a]);
    final keys = map.keys.toList();
    if (grouping == Grouping.month) {
      keys.sort((a, b) => b.compareTo(a));
      return [
        for (final k in keys) group(DateFormat('MMMM yyyy', 'de').format(DateTime.parse('$k-01')), map[k]!),
      ];
    }
    keys.sort((a, b) => folderName(a).toLowerCase().compareTo(folderName(b).toLowerCase()));
    return [for (final k in keys) group(folderName(k), map[k]!)];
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
      _trashedIds.addAll(trashed);
      _all.removeWhere((a) => _trashedIds.contains(a.id));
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
        final ids = assets.map((a) => a.id).toSet();
        done.addAll(ids);
        for (final id in ids) {
          _movedTo[id] = target;
        }
        _all = [for (final a in _all) ids.contains(a.id) ? a.copyWith(relativePath: target) : a];
      } else {
        result.failed += assets.length;
      }
    }

    for (final d in decisions.where((d) => d.swipe == Swipe.keep)) {
      done.add(d.asset.id);
      result.kept++;
    }

    if (result.trashed + result.moved > 0) await _saveCache();
    if (done.isNotEmpty) {
      _reviewed.addAll(done);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_reviewedKey, _reviewed.toList());
    }
    return result;
  }
}
