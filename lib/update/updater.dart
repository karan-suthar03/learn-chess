// Updates for the Android app, which is installed from GitHub Releases rather
// than a store. Once a day (and when asked from Settings) the app reads the
// latest release, and if it is newer it offers to download the APK, checks
// its size and SHA-256, and hands it to Android's installer. Android itself
// only accepts the update when it is signed with the same key.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const releasesRepo = 'karan-suthar03/learn-chess';

/// A release that can be installed.
class Release {
  const Release({
    required this.version,
    required this.apkUrl,
    required this.size,
    this.sha256,
    this.sha256Url,
    this.notes = '',
  });

  /// Like "0.3.3" (the tag without its "v").
  final String version;
  final String apkUrl;
  final int size;

  /// From GitHub's asset digest, when it gives one.
  final String? sha256;

  /// A `.sha256` file published next to the APK.
  final String? sha256Url;
  final String notes;

  /// Reads GitHub's "latest release" answer. Null when it has no APK.
  static Release? fromGitHub(Map<String, dynamic> j) {
    final tag = j['tag_name'];
    if (tag is! String || j['draft'] == true || j['prerelease'] == true) return null;
    final assets = (j['assets'] as List?)?.whereType<Map>().toList() ?? const [];
    Map? apk;
    String? shaUrl;
    for (final a in assets) {
      final name = a['name'];
      if (name is! String) continue;
      if (name.endsWith('.apk') && apk == null) apk = a;
    }
    if (apk == null) return null;
    for (final a in assets) {
      if (a['name'] == '${apk['name']}.sha256') shaUrl = a['browser_download_url'] as String?;
    }
    final url = apk['browser_download_url'];
    final size = apk['size'];
    if (url is! String || size is! int || size <= 0) return null;
    if (!_isGitHubUrl(url) || (shaUrl != null && !_isGitHubUrl(shaUrl))) return null;
    String? digest;
    final d = apk['digest'];
    if (d is String && d.startsWith('sha256:')) digest = d.substring(7).toLowerCase();
    return Release(
      version: tag.startsWith('v') ? tag.substring(1) : tag,
      apkUrl: url,
      size: size,
      sha256: digest,
      sha256Url: shaUrl,
      notes: (j['body'] as String?)?.trim() ?? '',
    );
  }

  static bool _isGitHubUrl(String url) {
    final u = Uri.tryParse(url);
    return u != null && u.scheme == 'https' && u.host == 'github.com';
  }
}

/// Compares "1.2.3" style versions (anything after "+" or "-" is ignored).
int compareVersions(String a, String b) {
  List<int> parts(String v) => v
      .split(RegExp(r'[+-]'))
      .first
      .split('.')
      .map((p) => int.tryParse(p) ?? 0)
      .toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d.sign;
  }
  return 0;
}

class UpdateException implements Exception {
  UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// What the app needs from Android, behind an interface so tests can fake it.
abstract class UpdatePlatform {
  Future<String> installedVersion();

  /// A folder the installer can read the APK from.
  Future<String> downloadDir();

  /// Whether Android lets this app install updates ("Install unknown apps").
  Future<bool> canInstall();

  /// Opens the "Install unknown apps" switch for this app.
  Future<void> openInstallSettings();

  /// Opens Android's installer for the APK.
  Future<void> install(String path);
}

class AndroidUpdatePlatform implements UpdatePlatform {
  static const _channel = MethodChannel('learn_chess/updater');

  @override
  Future<String> installedVersion() async => (await _channel.invokeMethod<String>('version'))!;
  @override
  Future<String> downloadDir() async => (await _channel.invokeMethod<String>('downloadDir'))!;
  @override
  Future<bool> canInstall() async => await _channel.invokeMethod<bool>('canInstall') ?? false;
  @override
  Future<void> openInstallSettings() => _channel.invokeMethod('openInstallSettings');
  @override
  Future<void> install(String path) => _channel.invokeMethod('install', {'path': path});
}

enum InstallResult {
  /// Android's installer is open.
  started,

  /// The learner has to allow installs from this app first.
  needsPermission,
}

class Updater {
  Updater({
    required this.platform,
    http.Client? client,
    DateTime Function()? clock,
    this.checkEvery = const Duration(hours: 24),
    this.postponeFor = const Duration(days: 1),
  })  : _client = client ?? http.Client(),
        _clock = clock ?? DateTime.now;

  /// The app's updater, set on Android only.
  static Updater? instance;

  final UpdatePlatform platform;
  final http.Client _client;
  final DateTime Function() _clock;
  final Duration checkEvery;
  final Duration postponeFor;

  static const _lastCheckKey = 'update_last_check';
  static const _postponeKey = 'update_postponed';

  /// The newest release, if it is newer than the installed app. With
  /// [force] (from Settings) it always asks and ignores "Later"; otherwise it
  /// asks at most once per [checkEvery] and stays quiet about a version the
  /// learner postponed until the postponement ends.
  Future<Release?> check({bool force = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final now = _clock();
    if (!force) {
      final last = DateTime.tryParse(prefs.getString(_lastCheckKey) ?? '');
      if (last != null && now.difference(last) < checkEvery && now.isAfter(last)) return null;
    }
    final res = await _client.get(
      Uri.parse('https://api.github.com/repos/$releasesRepo/releases/latest'),
      headers: {'Accept': 'application/vnd.github+json', 'User-Agent': 'learn-chess-app'},
    ).timeout(const Duration(seconds: 20));
    if (res.statusCode == 404) return null; // no release yet
    if (res.statusCode != 200) throw UpdateException('Couldn\'t check for updates (error ${res.statusCode}).');
    await prefs.setString(_lastCheckKey, now.toIso8601String());
    final release = Release.fromGitHub(jsonDecode(res.body) as Map<String, dynamic>);
    if (release == null) return null;
    if (compareVersions(release.version, await platform.installedVersion()) <= 0) return null;
    if (!force) {
      final p = prefs.getString(_postponeKey)?.split('|');
      if (p != null && p.length == 2 && p[0] == release.version) {
        final until = DateTime.tryParse(p[1]);
        if (until != null && now.isBefore(until)) return null;
      }
    }
    return release;
  }

  /// "Later": this version stays quiet for [postponeFor].
  Future<void> postpone(Release r) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_postponeKey, '${r.version}|${_clock().add(postponeFor).toIso8601String()}');
  }

  /// Downloads the APK and checks it. Returns its path.
  Future<String> download(Release r, {void Function(double progress)? onProgress}) async {
    final expected = r.sha256 ?? await _fetchSha(r);
    final dir = Directory(await platform.downloadDir());
    await dir.create(recursive: true);
    // Earlier downloads are no longer needed.
    for (final f in dir.listSync().whereType<File>()) {
      if (f.path.endsWith('.apk')) f.deleteSync();
    }
    final file = File('${dir.path}/learn-chess-${r.version}.apk');
    final req = http.Request('GET', Uri.parse(r.apkUrl))..headers['User-Agent'] = 'learn-chess-app';
    final res = await _client.send(req).timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw UpdateException('The download failed (error ${res.statusCode}). Try again later.');
    final sink = file.openWrite();
    final digestOut = _DigestSink();
    final hasher = sha256.startChunkedConversion(digestOut);
    var received = 0;
    try {
      await for (final chunk in res.stream.timeout(const Duration(seconds: 60))) {
        received += chunk.length;
        if (received > r.size) throw UpdateException('The download is bigger than expected, so it wasn\'t installed.');
        sink.add(chunk);
        hasher.add(chunk);
        onProgress?.call(received / r.size);
      }
    } on TimeoutException {
      await sink.close();
      if (file.existsSync()) file.deleteSync();
      throw UpdateException('The download stalled. Check your connection and try again.');
    } catch (_) {
      await sink.close();
      if (file.existsSync()) file.deleteSync();
      rethrow;
    }
    await sink.close();
    hasher.close();
    if (received != r.size) {
      file.deleteSync();
      throw UpdateException('The download was incomplete. Try again.');
    }
    if (expected != null && digestOut.value.toString() != expected) {
      file.deleteSync();
      throw UpdateException('The download didn\'t match the release, so it wasn\'t installed.');
    }
    return file.path;
  }

  Future<String?> _fetchSha(Release r) async {
    final url = r.sha256Url;
    if (url == null) return null;
    final res = await _client.get(Uri.parse(url), headers: {'User-Agent': 'learn-chess-app'})
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) return null;
    final hex = res.body.trim().split(RegExp(r'\s+')).first.toLowerCase();
    return RegExp(r'^[0-9a-f]{64}$').hasMatch(hex) ? hex : null;
  }

  /// Opens Android's installer, or says the learner must allow it first.
  Future<InstallResult> install(String path) async {
    if (!await platform.canInstall()) return InstallResult.needsPermission;
    await platform.install(path);
    return InstallResult.started;
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

/// True on Android builds (not the web, not tests on the desktop).
bool get updatesSupported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
