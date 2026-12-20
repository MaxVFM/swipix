/// App-Updates über GitHub-Releases: neueste Releases abfragen → APK in den
/// App-Speicher laden (mit Fortschritt) → SHA-256 prüfen → „Installieren“
/// öffnet den Android-Installer (MainActivity, Kanal "swipix/update").
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart' as hash;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Release {
  const Release({
    required this.versionCode,
    required this.versionName,
    required this.apkUrl,
    required this.sha256,
    required this.notes,
  });

  final int versionCode;
  final String versionName;
  final String apkUrl;

  /// Von GitHub zur Datei berechnet; null bei älteren Releases.
  final String? sha256;
  final String notes;

  static final _apkName = RegExp(r'^swipix-([\d.]+)-(\d+)\.apk$');

  /// null, wenn das Release keine passend benannte APK hat.
  static Release? fromJson(Map<String, dynamic> r) {
    for (final a in (r['assets'] as List).cast<Map<String, dynamic>>()) {
      final m = _apkName.firstMatch(a['name'] as String);
      if (m == null) continue;
      final digest = a['digest'] as String?;
      return Release(
        versionName: m[1]!,
        versionCode: int.parse(m[2]!),
        apkUrl: a['browser_download_url'] as String,
        sha256: digest != null && digest.startsWith('sha256:') ? digest.substring(7) : null,
        notes: (r['body'] as String? ?? '').trim(),
      );
    }
    return null;
  }
}

enum UpdateState { idle, checking, upToDate, available, downloading, ready, installing, error }

class Updater extends ChangeNotifier {
  Updater._();

  static final instance = Updater._();

  static const _releasesUrl = 'https://api.github.com/repos/MaxVFM/swipix/releases?per_page=30';
  static const _interval = Duration(hours: 1);
  static const _channel = MethodChannel('swipix/update');
  static const _wifiKey = 'update_wifi_only';

  UpdateState state = UpdateState.idle;
  PackageInfo? installed;

  /// Neueste zuerst: der Änderungsverlauf.
  List<Release> history = const [];
  DateTime? lastCheck;

  /// 0–100 während des Downloads.
  int progress = 0;
  String? error;
  bool wifiOnly = true;
  String? _apk;
  bool _prefsLoaded = false;

  Release? get latest => history.isEmpty ? null : history.first;
  int get installedCode => int.tryParse(installed?.buildNumber ?? '') ?? 0;
  bool get updateAvailable => latest != null && latest!.versionCode > installedCode;

  /// Releases neuer als die installierte Version: „Was ist neu“.
  List<Release> get pending => [
        for (final r in history)
          if (r.versionCode > installedCode) r,
      ];

  /// Beim Start und beim Zurückkehren in die App: höchstens stündlich prüfen,
  /// danach automatisch laden (standardmäßig nur im WLAN).
  Future<void> checkInBackground() async {
    if (!_prefsLoaded) {
      _prefsLoaded = true;
      wifiOnly = (await SharedPreferences.getInstance()).getBool(_wifiKey) ?? true;
    }
    if (state == UpdateState.downloading || state == UpdateState.ready) return;
    if (lastCheck != null && DateTime.now().difference(lastCheck!) < _interval) return;
    await check();
    if (updateAvailable && (!wifiOnly || await _onWifi())) await download();
  }

  Future<void> check() async {
    if (state == UpdateState.downloading) return;
    _set(UpdateState.checking);
    final client = HttpClient();
    try {
      installed ??= await PackageInfo.fromPlatform();
      final req = await client.getUrl(Uri.parse(_releasesUrl));
      req.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'Swipix-App');
      final res = await req.close();
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final list = jsonDecode(await res.transform(utf8.decoder).join()) as List;
      history = [
        for (final r in list.cast<Map<String, dynamic>>())
          if (r['draft'] != true && r['prerelease'] != true) ?Release.fromJson(r),
      ]..sort((a, b) => b.versionCode.compareTo(a.versionCode));
      lastCheck = DateTime.now();
      if (!updateAvailable) {
        await _clearApks();
        _set(UpdateState.upToDate);
      } else {
        _set(await _alreadyDownloaded() ? UpdateState.ready : UpdateState.available);
      }
    } catch (e) {
      error = 'Keine Verbindung zu GitHub.';
      _set(UpdateState.error);
    } finally {
      client.close();
    }
  }

  /// Lädt die APK mit Fortschritt und prüft ihre SHA-256. Installiert nicht: siehe [install].
  Future<void> download() async {
    final r = latest;
    if (r == null || !updateAvailable || state == UpdateState.downloading) return;
    if (await _alreadyDownloaded()) return _set(UpdateState.ready);
    File? file;
    final client = HttpClient();
    try {
      file = File(await _apkPath(r));
      await file.parent.create(recursive: true);
      progress = 0;
      _set(UpdateState.downloading);
      final req = await client.getUrl(Uri.parse(r.apkUrl));
      req.headers.set(HttpHeaders.userAgentHeader, 'Swipix-App');
      final res = await req.close();
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final total = res.contentLength;
      var got = 0;
      final sink = file.openWrite();
      await for (final chunk in res) {
        sink.add(chunk);
        got += chunk.length;
        final p = total > 0 ? got * 100 ~/ total : 0;
        if (p != progress) {
          progress = p;
          notifyListeners();
        }
      }
      await sink.close();
      if (!await _verify(file, r.sha256)) {
        await file.delete();
        error = 'Die heruntergeladene Datei war beschädigt und wurde verworfen.';
        return _set(UpdateState.error);
      }
      _apk = file.path;
      _set(UpdateState.ready);
    } catch (e) {
      if (file != null && await file.exists()) await file.delete();
      error = 'Download fehlgeschlagen. Versuch es später noch einmal.';
      _set(UpdateState.error);
    } finally {
      client.close();
    }
  }

  /// Öffnet den Android-Installationsdialog für die geladene, geprüfte APK.
  Future<void> install() async {
    final path = _apk;
    if (path == null) return;
    try {
      final res = await _channel.invokeMethod<String>('install', path);
      if (res == 'needs_permission') {
        error = 'Erlaube Swipix im folgenden Fenster, Apps zu installieren, '
            'und tippe dann noch einmal auf Installieren.';
        notifyListeners();
      } else {
        error = null;
        _set(UpdateState.installing);
        // Bricht man den Dialog ab, läuft die App weiter: Knopf wieder anbieten.
        Timer(const Duration(seconds: 3), () {
          if (state == UpdateState.installing) _set(UpdateState.ready);
        });
      }
    } catch (e) {
      error = 'Installation konnte nicht gestartet werden.';
      notifyListeners();
    }
  }

  Future<void> setWifiOnly(bool v) async {
    wifiOnly = v;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(_wifiKey, v);
    if (!v && state == UpdateState.available) await download();
  }

  Future<bool> _alreadyDownloaded() async {
    final r = latest;
    if (r == null) return false;
    final f = File(await _apkPath(r));
    if (!await f.exists() || !await _verify(f, r.sha256)) return false;
    _apk = f.path;
    return true;
  }

  /// Ohne Prüfsumme von GitHub reicht eine nicht leere Datei; der Android-
  /// Installer prüft ohnehin die Signatur.
  static Future<bool> _verify(File f, String? sha) async {
    if (sha == null) return await f.length() > 0;
    return (await hash.sha256.bind(f.openRead()).first).toString() == sha.toLowerCase();
  }

  /// In files/updates/, dem Ordner, den der FileProvider freigibt (res/xml/filepaths.xml).
  static Future<String> _apkPath(Release r) async {
    final dir = await _channel.invokeMethod<String>('apkDir');
    return '$dir/swipix-${r.versionCode}.apk';
  }

  /// Installierte APKs werden nicht mehr gebraucht.
  static Future<void> _clearApks() async {
    try {
      final dir = Directory(await _channel.invokeMethod<String>('apkDir') ?? '');
      await for (final f in dir.list()) {
        if (f is File && f.path.endsWith('.apk')) await f.delete();
      }
    } catch (_) {}
  }

  Future<bool> _onWifi() async => (await Connectivity().checkConnectivity()).any(
        (c) => c == ConnectivityResult.wifi || c == ConnectivityResult.ethernet,
      );

  void _set(UpdateState s) {
    state = s;
    notifyListeners();
  }
}
