import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:swipix/album_screen.dart';
import 'package:swipix/gallery.dart';
import 'package:swipix/photo_tile.dart';
import 'package:swipix/swipe_screen.dart';

import 'sample_jpeg.dart';

const _channel = MethodChannel('swipix/album');
final _screen = GlobalKey();

/// Komprimierte Bilddaten ab „Start of Scan“, also alles außer Metadaten.
Uint8List _imageData(Uint8List jpeg) {
  var i = 2;
  while (jpeg[i + 1] != 0xDA) {
    i += 2 + (jpeg[i + 2] << 8 | jpeg[i + 3]);
  }
  return jpeg.sublist(i);
}

Future<AssetEntity> _save(Uint8List bytes, String name) => PhotoManager.editor
    .saveImage(bytes, filename: name, relativePath: 'Pictures/SwipixTest');

Future<bool?> _copy(AssetEntity a, String name, DateTime taken) => _channel.invokeMethod<bool>('copy', {
      'id': int.parse(a.id),
      'name': name,
      'folder': Gallery.albumFolder,
      'takenMs': taken.millisecondsSinceEpoch,
    });

Future<List<AssetEntity>> _copies() async {
  final all = (await PhotoManager.getAssetPathList(type: RequestType.image, onlyAll: true)).first;
  final list = await all.getAssetListRange(start: 0, end: await all.assetCountAsync);
  return [for (final a in list) if (a.relativePath == Gallery.albumFolder) a];
}

/// Wartet auf echte Hintergrundarbeit (Android), nicht nur auf Animationen.
Future<void> _until(WidgetTester t, Finder f) async {
  for (var i = 0; i < 100 && f.evaluate().isEmpty; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  expect(f, findsOneWidget);
  await t.pump(const Duration(milliseconds: 500));
}

Future<void> _screenshot(String name) async {
  final image = await (_screen.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
  final png = (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
  await PhotoManager.editor.saveImage(png, filename: '$name.png', relativePath: 'Pictures/SwipixShots');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final sample = base64Decode(sampleJpeg);

  setUpAll(() async {
    await initializeDateFormatting('de');
    await PhotoManager.setIgnorePermissionCheck(true); // Nur eigene Testfotos.
  });

  testWidgets('Kopie: Bilddaten unverändert, Aufnahmezeit erhalten, keine Dubletten', (t) async {
    final taken = DateTime(2019, 5, 4, 13, 14, 15);
    final source = await _save(sample, 'ohne_exif.jpg');
    expect(await _copy(source, 'test_a', taken), isTrue);
    expect(await _copy(source, 'test_a', taken), isFalse);

    final copy = (await _copies()).single;
    final bytes = (await copy.originBytes)!;
    expect(copy.createDateTime, taken);
    expect(_imageData(bytes), _imageData(sample));

    // Hat das Foto schon eine Aufnahmezeit, bleibt die ganze Datei gleich,
    // auch wenn eine andere Zeit übergeben wird.
    final dated = await _save(bytes, 'mit_exif.jpg');
    expect(await _copy(dated, 'test_b', DateTime(2001)), isTrue);
    final second = (await _copies()).firstWhere((a) => a.id != copy.id);
    expect(await second.originBytes, bytes);
    expect(second.createDateTime, taken);

    // Fehlendes Foto: Fehler statt leerer Datei.
    await expectLater(
      _channel.invokeMethod('copy', {'id': 999999999, 'name': 'x', 'folder': Gallery.albumFolder, 'takenMs': 0}),
      throwsA(isA<PlatformException>()),
    );
    expect(await _copies(), hasLength(2));
  });

  testWidgets('Sammeln beim Sortieren, Löschschutz, Album kopieren', (t) async {
    final gallery = Gallery();
    await gallery.loadCache();
    await gallery.refresh();
    expect(gallery.folders.map((f) => f.path), isNot(contains(Gallery.albumFolder)));

    Future<void> show(Widget w) => t.pumpWidget(RepaintBoundary(key: _screen, child: MaterialApp(home: w)));
    final group = gallery.groups(Grouping.folder).firstWhere((g) => g.title == 'SwipixTest');
    await show(SwipeScreen(gallery: gallery, group: group));
    await _until(t, find.text('Album'));
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('Album'));
    await _until(t, find.text('Im Album'));
    await _screenshot('1_sortieren');

    await t.tap(find.byIcon(Icons.delete_rounded));
    await _until(t, find.text('Fürs Fotoalbum gesammelt'));
    await t.tap(find.text('Nicht löschen'));
    await t.pumpAndSettle();
    expect(find.text('Im Album'), findsOneWidget);

    // Übersteht einen Neustart der App.
    final restarted = Gallery();
    await restarted.loadCache();
    expect(restarted.album, hasLength(1));

    await show(AlbumScreen(gallery: restarted));
    await _until(t, find.text('Fotoalbum (1)'));
    await t.pump(const Duration(seconds: 1));
    await _screenshot('2_album');
    await t.tap(find.textContaining('in Album-Ordner kopieren'));
    await _until(t, find.textContaining('1 kopiert.'));
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('in Album-Ordner kopieren'));
    await _until(t, find.textContaining('waren schon im Ordner'));
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    expect(await _copies(), hasLength(3));

    await t.longPress(find.byType(PhotoTile));
    await t.pumpAndSettle();
    expect(find.text('1 ausgewählt'), findsOneWidget);
    await t.tap(find.byTooltip('Aus der Sammlung entfernen'));
    await _until(t, find.text('Fotoalbum (0)'));
  });
}
