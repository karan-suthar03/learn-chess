import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learn_chess/update/updater.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakePlatform implements UpdatePlatform {
  FakePlatform(this.dir);
  final String dir;
  String version = '0.3.2';
  bool allowed = false;
  final installed = <String>[];
  var settingsOpened = 0;
  @override
  Future<String> installedVersion() async => version;
  @override
  Future<String> downloadDir() async => dir;
  @override
  Future<bool> canInstall() async => allowed;
  @override
  Future<void> openInstallSettings() async => settingsOpened++;
  @override
  Future<void> install(String path) async => installed.add(path);
}

final apkBytes = List<int>.generate(5000, (i) => i % 251);
final apkSha = sha256.convert(apkBytes).toString();

Map<String, dynamic> releaseJson({
  String tag = 'v0.3.3',
  String? digest,
  bool shaFile = false,
  int? size,
  String host = 'github.com',
}) =>
    {
      'tag_name': tag,
      'draft': false,
      'prerelease': false,
      'body': 'Faster lessons.',
      'assets': [
        {
          'name': 'learn-chess-$tag.apk',
          'size': size ?? apkBytes.length,
          'browser_download_url': 'https://$host/karan-suthar03/learn-chess/releases/download/$tag/learn-chess-$tag.apk',
          'digest': ?digest,
        },
        if (shaFile)
          {
            'name': 'learn-chess-$tag.apk.sha256',
            'size': 100,
            'browser_download_url':
                'https://github.com/karan-suthar03/learn-chess/releases/download/$tag/learn-chess-$tag.apk.sha256',
          },
      ],
    };

void main() {
  late Directory tmp;
  late FakePlatform platform;
  late DateTime now;
  var apiCalls = 0;
  Map<String, dynamic> latest = releaseJson(digest: 'sha256:$apkSha');
  List<int> served = apkBytes;
  String shaText = '$apkSha  learn-chess-v0.3.3.apk\n';

  http.Client client() => MockClient.streaming((req, _) async {
        final url = req.url.toString();
        if (url.contains('api.github.com')) {
          apiCalls++;
          return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(latest))), 200);
        }
        if (url.endsWith('.sha256')) {
          return http.StreamedResponse(Stream.value(utf8.encode(shaText)), 200);
        }
        if (url.endsWith('.apk')) {
          // In chunks, like a real download.
          final chunks = [for (var i = 0; i < served.length; i += 1000) served.sublist(i, (i + 1000).clamp(0, served.length))];
          return http.StreamedResponse(Stream.fromIterable(chunks), 200);
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });

  Updater updater() => Updater(platform: platform, client: client(), clock: () => now);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('updates');
    platform = FakePlatform(tmp.path);
    now = DateTime(2026, 12, 23, 12);
    apiCalls = 0;
    latest = releaseJson(digest: 'sha256:$apkSha');
    served = apkBytes;
    shaText = '$apkSha  learn-chess-v0.3.3.apk\n';
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  group('versions', () {
    test('compare by number', () {
      expect(compareVersions('0.3.10', '0.3.9'), 1);
      expect(compareVersions('0.3.3', '0.3.3+6'), 0);
      expect(compareVersions('1.0', '0.9.9'), 1);
      expect(compareVersions('0.3.2', '0.3.3'), -1);
    });
  });

  group('reading a release', () {
    test('takes the APK, its size and its digest', () {
      final r = Release.fromGitHub(releaseJson(digest: 'sha256:$apkSha'))!;
      expect(r.version, '0.3.3');
      expect(r.size, apkBytes.length);
      expect(r.sha256, apkSha);
      expect(r.apkUrl, endsWith('learn-chess-v0.3.3.apk'));
    });
    test('finds the .sha256 file', () {
      final r = Release.fromGitHub(releaseJson(shaFile: true))!;
      expect(r.sha256, isNull);
      expect(r.sha256Url, endsWith('.apk.sha256'));
    });
    test('ignores downloads from anywhere but GitHub', () {
      expect(Release.fromGitHub(releaseJson(host: 'evil.example')), isNull);
    });
    test('ignores drafts, pre-releases and releases without an APK', () {
      expect(Release.fromGitHub({...releaseJson(), 'draft': true}), isNull);
      expect(Release.fromGitHub({...releaseJson(), 'prerelease': true}), isNull);
      expect(Release.fromGitHub({...releaseJson(), 'assets': []}), isNull);
    });
  });

  group('checking', () {
    test('offers a newer version, not the same one', () async {
      expect((await updater().check())?.version, '0.3.3');
      platform.version = '0.3.3';
      expect(await updater().check(force: true), isNull);
    });

    test('asks GitHub at most once a day', () async {
      platform.version = '0.3.3';
      await updater().check();
      now = now.add(const Duration(hours: 5));
      await updater().check();
      expect(apiCalls, 1);
      now = now.add(const Duration(hours: 20));
      await updater().check();
      expect(apiCalls, 2);
    });

    test('Later keeps that version quiet for a day; Settings still finds it', () async {
      final u = updater();
      final r = (await u.check())!;
      await u.postpone(r);
      now = now.add(const Duration(days: 1, minutes: -1));
      final later = Updater(platform: platform, client: client(), clock: () => now, checkEvery: Duration.zero);
      expect(await later.check(), isNull);
      expect((await later.check(force: true))?.version, '0.3.3');
      now = now.add(const Duration(minutes: 2));
      expect((await later.check())?.version, '0.3.3');
    });

    test('a newer release than the postponed one shows at once', () async {
      final u = Updater(platform: platform, client: client(), clock: () => now, checkEvery: Duration.zero);
      await u.postpone((await u.check())!);
      latest = releaseJson(tag: 'v0.3.4');
      expect((await u.check())?.version, '0.3.4');
    });
  });

  group('downloading', () {
    test('checks the digest and reports progress', () async {
      final u = updater();
      final progress = <double>[];
      final path = await u.download((await u.check())!, onProgress: progress.add);
      expect(File(path).readAsBytesSync(), apkBytes);
      expect(progress.last, 1.0);
      expect(progress, hasLength(5));
    });

    test('uses the .sha256 file when GitHub gives no digest', () async {
      latest = releaseJson(shaFile: true);
      final u = updater();
      final path = await u.download((await u.check())!);
      expect(File(path).existsSync(), isTrue);
    });

    test('a download that doesn\'t match is thrown away', () async {
      served = [...apkBytes]..[10] = 0;
      final u = updater();
      final r = (await u.check())!;
      await expectLater(u.download(r), throwsA(isA<UpdateException>()));
      expect(tmp.listSync().whereType<File>(), isEmpty);
    });

    test('a short or oversized download is thrown away', () async {
      served = apkBytes.sublist(0, 4000);
      final u = updater();
      await expectLater(u.download((await u.check())!), throwsA(isA<UpdateException>()));
      served = [...apkBytes, 1, 2, 3];
      await expectLater(u.download((await u.check(force: true))!), throwsA(isA<UpdateException>()));
      expect(tmp.listSync().whereType<File>(), isEmpty);
    });

    test('a wrong .sha256 file stops it too', () async {
      latest = releaseJson(shaFile: true);
      shaText = '${'0' * 64}  learn-chess-v0.3.3.apk';
      final u = updater();
      await expectLater(u.download((await u.check())!), throwsA(isA<UpdateException>()));
    });
  });

  group('installing', () {
    test('asks for the one-time permission first', () async {
      final u = updater();
      final path = await u.download((await u.check())!);
      expect(await u.install(path), InstallResult.needsPermission);
      expect(platform.installed, isEmpty);
      platform.allowed = true;
      expect(await u.install(path), InstallResult.started);
      expect(platform.installed, [path]);
    });
  });
}
