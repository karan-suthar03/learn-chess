// Logging in when this device and the account both have progress: the
// learner chooses, and the replaced copy is kept so the choice can be undone.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/lessons/model.dart';
import 'package:learn_chess/progress/progress.dart';
import 'package:learn_chess/sync/api.dart';
import 'package:learn_chess/sync/sync_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_server.dart';

Lesson lesson(String id) => Lesson(id: id, title: 'Lesson $id', goal: 'A goal.', exercises: const []);

void main() {
  late FakeServer server;
  var t = DateTime.utc(2026, 12, 23, 10);

  setUp(() {
    server = FakeServer();
    t = DateTime.utc(2026, 12, 23, 10);
    SharedPreferences.setMockInitialValues({});
    server.users['ann@example.test'] = (id: 'u0', password: 'a good password');
  });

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

  Map<String, dynamic> account() => server.recordFor('u0')!['data'] as Map<String, dynamic>;
  Set<String> accountLessons() => (account()['lessons'] as Map).keys.cast<String>().toSet();

  /// The account already holds lesson a1 (saved by another device).
  void accountHas(String id) => server.writeAs('ann@example.test', {
        'ep': 0,
        'onboarded': true,
        'lessons': {id: {'s': 3, 'a': 1, 't': '2026-12-20T10:00:00.000Z'}},
        'by': {'app': 'the web app', 'v': '0.3.2', 't': '2026-12-20T10:00:00.000Z'},
      });

  test('different progress on both sides waits for a choice and changes nothing', () async {
    accountHas('a1');
    final (p, s) = await device();
    await learn(p, 'd1');
    final before = jsonEncode(account());
    await s.logIn('ann@example.test', 'a good password');
    expect(s.state, SyncState.needsChoice);
    expect(s.choice, isNotNull);
    expect((s.choice!.account['lessons'] as Map).keys, ['a1']);
    expect((s.choice!.device['lessons'] as Map).keys, ['d1']);
    expect(jsonEncode(account()), before, reason: 'the account is untouched');
    expect(p.lessons.keys, ['d1'], reason: 'the device is untouched');
    // Saving and syncing don't slip through while the choice is open.
    await learn(p, 'd2');
    await s.syncNow();
    expect(jsonEncode(account()), before);
  });

  test('Combine both keeps everything', () async {
    accountHas('a1');
    final (p, s) = await device();
    await learn(p, 'd1');
    await s.logIn('ann@example.test', 'a good password');
    await s.choose(ProgressPick.combine);
    expect(s.choice, isNull);
    expect(s.state, SyncState.idle);
    expect(p.lessons.keys.toSet(), {'a1', 'd1'});
    expect(accountLessons(), {'a1', 'd1'});
    expect(s.replacedCopy()?.from, 'device');
  });

  test('Keep this device replaces the account, and can be undone', () async {
    accountHas('a1');
    final (p, s) = await device();
    await learn(p, 'd1');
    await s.logIn('ann@example.test', 'a good password');
    await s.choose(ProgressPick.keepDevice);
    expect(p.lessons.keys, ['d1']);
    expect(accountLessons(), {'d1'});
    final backup = s.replacedCopy()!;
    expect(backup.from, 'account');
    expect((backup.data['lessons'] as Map).keys, ['a1']);

    t = t.add(const Duration(minutes: 5));
    expect(await s.restoreReplaced(), isTrue);
    expect(p.lessons.keys, ['a1']);
    expect(accountLessons(), {'a1'});
    // And back again.
    expect((s.replacedCopy()!.data['lessons'] as Map).keys, ['d1']);
  });

  test('Use my account replaces this device', () async {
    accountHas('a1');
    final (p, s) = await device();
    await learn(p, 'd1');
    await s.logIn('ann@example.test', 'a good password');
    await s.choose(ProgressPick.useAccount);
    expect(p.lessons.keys, ['a1']);
    expect(accountLessons(), {'a1'});
    expect((s.replacedCopy()!.data['lessons'] as Map).keys, ['d1']);
  });

  test('no question when only one side has progress', () async {
    accountHas('a1');
    final (p, s) = await device();
    await s.logIn('ann@example.test', 'a good password');
    expect(s.choice, isNull);
    expect(p.lessons.keys, ['a1']);

    server.users['bo@example.test'] = (id: 'u1', password: 'a good password');
    final (p2, s2) = await device();
    await p2.clearLocal();
    await learn(p2, 'd1');
    await s2.logIn('bo@example.test', 'a good password');
    expect(s2.choice, isNull);
    expect((server.recordFor('u1')!['data']['lessons'] as Map).keys, ['d1']);
  });

  test('uploads say which app saved them', () async {
    final (p, s) = await device();
    await learn(p, 'd1');
    await s.signUp('cy@example.test', 'a good password');
    final by = server.records.values.single['data']['by'] as Map;
    expect(by['v'], isNotEmpty);
    expect(by['app'], isNotEmpty);
  });
}
