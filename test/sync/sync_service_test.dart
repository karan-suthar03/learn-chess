import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:learn_chess/sync/api.dart';
import 'package:learn_chess/sync/sync_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_server.dart';

Lesson lesson(String id) =>
    Lesson(id: id, title: 'Lesson $id', goal: 'A goal.', exercises: const []);

void main() {
  late FakeServer server;
  var t = DateTime.utc(2026, 12, 23, 10);

  setUp(() {
    server = FakeServer();
    t = DateTime.utc(2026, 12, 23, 10);
    SharedPreferences.setMockInitialValues({});
  });

  /// One device: its own progress and sync, sharing the fake server.
  /// SharedPreferences is shared in tests, so each device is started fresh
  /// and keeps its state in memory.
  Future<(Progress, SyncService)> device() async {
    final p = Progress(clock: () => t);
    await p.load();
    final s = SyncService(
      api: ChessApi('https://chess.test', client: server.client()),
      progress: p,
      clock: () => t,
      debounce: Duration.zero,
      interval: Duration.zero,
    );
    await s.start();
    return (p, s);
  }

  Future<void> learn(Progress p, String id) async {
    p.onboarded = true;
    p.completeLesson(lesson(id), stars: 3, accuracy: 1);
    await p.save();
  }

  test('a guest who creates an account keeps their progress', () async {
    final (p, s) = await device();
    await learn(p, 'u01-l1');
    expect(s.state, SyncState.signedOut);

    await s.signUp('ann@example.test', 'a good password');
    expect(s.signedIn, isTrue);
    expect(s.state, SyncState.idle);
    final r = server.recordFor(server.users['ann@example.test']!.id)!;
    expect(r['rev'], 1);
    expect((r['data']['lessons'] as Map).keys, ['u01-l1']);
  });

  test('saves go up, and a second device gets them', () async {
    final (p1, s1) = await device();
    await s1.signUp('ann@example.test', 'a good password');
    await learn(p1, 'u01-l1');
    await s1.syncNow();

    final (p2, s2) = await device();
    await p2.clearLocal();
    await s2.logIn('ann@example.test', 'a good password');
    expect(p2.isDone('u01-l1'), isTrue);
    expect(p2.onboarded, isTrue);

    t = t.add(const Duration(hours: 1));
    await learn(p2, 'u01-l2');
    await s2.syncNow();
    await s1.syncNow();
    expect(p1.isDone('u01-l2'), isTrue);
    expect(server.recordFor(server.users['ann@example.test']!.id)!['rev'], 3);
  });

  test('two devices offline at once both keep their work', () async {
    final (p1, s1) = await device();
    await s1.signUp('ann@example.test', 'a good password');
    final (p2, s2) = await device();
    await p2.clearLocal();
    await s2.logIn('ann@example.test', 'a good password');

    server.online = false;
    await learn(p1, 'phone-lesson');
    await learn(p2, 'web-lesson');
    await s1.syncNow();
    expect(s1.state, SyncState.offline);
    expect(s1.message, contains('connection'));

    server.online = true;
    await s1.syncNow();
    await s2.syncNow();
    await s1.syncNow();
    for (final p in [p1, p2]) {
      expect(p.lessons.keys, containsAll(['phone-lesson', 'web-lesson']));
    }
  });

  test('when another device saves at the same moment, it merges again', () async {
    final (p, s) = await device();
    await s.signUp('ann@example.test', 'a good password');
    var once = true;
    server.beforeWrite = () {
      if (!once) return;
      once = false;
      server.writeAs('ann@example.test', {
        'ep': 0,
        'onboarded': true,
        'lessons': {
          'other': {'s': 2, 'a': 0.5, 't': '2026-12-23T09:00:00.000Z'}
        },
      });
    };
    await learn(p, 'mine');
    await s.syncNow();
    expect(s.state, SyncState.idle);
    expect(p.lessons.keys, containsAll(['mine', 'other']));
    final data = server.recordFor(server.users['ann@example.test']!.id)!['data'];
    expect((data['lessons'] as Map).keys, containsAll(['mine', 'other']));
  });

  test('starting over clears the account on every device', () async {
    final (p1, s1) = await device();
    await learn(p1, 'u01-l1');
    await s1.signUp('ann@example.test', 'a good password');
    final (p2, s2) = await device();
    await p2.clearLocal();
    await s2.logIn('ann@example.test', 'a good password');
    expect(p2.isDone('u01-l1'), isTrue);

    await p1.reset();
    await s1.syncNow();
    await s2.syncNow();
    expect(p2.lessons, isEmpty);
    expect(p2.onboarded, isFalse);
  });

  test('logging out clears this device; logging in brings it back', () async {
    final (p, s) = await device();
    await learn(p, 'u01-l1');
    await s.signUp('ann@example.test', 'a good password');
    expect(await s.logOut(), isTrue);
    expect(s.signedIn, isFalse);
    expect(p.lessons, isEmpty);

    await s.logIn('ann@example.test', 'a good password');
    expect(p.isDone('u01-l1'), isTrue);
  });

  test('logging out while offline asks first', () async {
    final (p, s) = await device();
    await s.signUp('ann@example.test', 'a good password');
    server.online = false;
    await learn(p, 'u01-l1');
    expect(await s.logOut(), isFalse);
    expect(s.signedIn, isTrue);
    expect(p.isDone('u01-l1'), isTrue);
    expect(await s.logOut(force: true), isTrue);
    expect(s.signedIn, isFalse);
  });

  test('clear messages for sign-up and log-in problems', () async {
    final (_, s) = await device();
    await s.signUp('ann@example.test', 'a good password');
    await s.logOut();
    await expectLater(
        s.signUp('ann@example.test', 'another password'),
        throwsA(isA<ApiException>()
            .having((e) => e.message, 'message', contains('already an account'))));
    await expectLater(
        s.logIn('ann@example.test', 'wrong password'),
        throwsA(isA<ApiException>().having((e) => e.kind, 'kind', ApiError.badLogin)));
    await expectLater(s.signUp('bob@example.test', 'short'),
        throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('8 characters'))));
    expect(s.signedIn, isFalse);
  });

  test('an ended session asks to log in again and keeps progress', () async {
    final (p, s) = await device();
    await learn(p, 'u01-l1');
    await s.signUp('ann@example.test', 'a good password');
    server.tokens.clear();
    t = t.add(const Duration(days: 1)); // old enough to refresh the session
    await learn(p, 'u01-l2');
    await s.syncNow();
    expect(s.state, SyncState.needsLogin);
    expect(p.isDone('u01-l2'), isTrue);

    await s.logIn('ann@example.test', 'a good password');
    expect(s.state, SyncState.idle);
    final data = server.recordFor(server.users['ann@example.test']!.id)!['data'];
    expect((data['lessons'] as Map).keys, containsAll(['u01-l1', 'u01-l2']));
  });

  test('a saved session comes back when the app opens again', () async {
    final (p1, s1) = await device();
    await s1.signUp('ann@example.test', 'a good password');
    await learn(p1, 'u01-l1');
    await s1.syncNow();
    s1.dispose();

    final (p2, s2) = await device();
    expect(s2.signedIn, isTrue);
    expect(s2.email, 'ann@example.test');
    await s2.syncNow();
    expect(s2.state, SyncState.idle);
    expect(p2.isDone('u01-l1'), isTrue);
  });

  test('deleting the account removes it from the server', () async {
    final (p, s) = await device();
    await learn(p, 'u01-l1');
    await s.signUp('ann@example.test', 'a good password');
    await s.deleteAccount();
    expect(s.signedIn, isFalse);
    expect(server.users, isEmpty);
    expect(server.records, isEmpty);
    expect(p.isDone('u01-l1'), isTrue, reason: 'progress stays on the device');
  });

  test('nothing is sent when nothing changed', () async {
    final (p, s) = await device();
    await learn(p, 'u01-l1');
    await s.signUp('ann@example.test', 'a good password');
    final rev = server.recordFor(server.users['ann@example.test']!.id)!['rev'];
    await s.syncNow();
    await s.syncNow();
    expect(server.recordFor(server.users['ann@example.test']!.id)!['rev'], rev);
  });
}
