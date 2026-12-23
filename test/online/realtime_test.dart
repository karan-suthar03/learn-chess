// Realtime: parsing server-sent events, subscribing, reconnecting with
// backoff, and polling while the stream is down.

import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/online/realtime.dart';

/// A pretend realtime endpoint: each connect opens a new controlled stream.
class FakeSse {
  final streams = <StreamController<SseMessage>>[];
  final subscribed = <(String, List<String>)>[];
  bool failSubscribe = false;
  bool failConnect = false;

  Stream<SseMessage> connect() {
    if (failConnect) return Stream.error(Exception('down'));
    final c = StreamController<SseMessage>();
    streams.add(c);
    return c.stream;
  }

  Future<void> subscribe(String id, List<String> topics) async {
    if (failSubscribe) throw Exception('refused');
    subscribed.add((id, topics));
  }

  void hello(String id) => streams.last.add(SseMessage(event: 'PB_CONNECT', data: jsonEncode({'clientId': id}), id: id));

  void send(String topic, Map<String, dynamic> record, [String action = 'update']) =>
      streams.last.add(SseMessage(event: topic, data: jsonEncode({'action': action, 'record': record})));
}

void main() {
  group('parseSse', () {
    test('splits events, joins data lines, skips comments', () async {
      const text = 'id:abc\nevent:PB_CONNECT\ndata:{"clientId":"abc"}\n\n'
          ': keep-alive\n\n'
          'event: games/g1\ndata: {"action":"update",\ndata: "record":{"id":"g1"}}\n\n'
          'data:plain\r\n\r\n';
      // Split across chunks in awkward places.
      final bytes = utf8.encode(text);
      final chunks = [bytes.sublist(0, 7), bytes.sublist(7, 40), bytes.sublist(40)];
      final events = await parseSse(Stream.fromIterable(chunks)).toList();
      expect(events, hasLength(3));
      expect(events[0].event, 'PB_CONNECT');
      expect(events[0].id, 'abc');
      expect(jsonDecode(events[0].data), {'clientId': 'abc'});
      expect(events[1].event, 'games/g1');
      expect(jsonDecode(events[1].data)['record'], {'id': 'g1'});
      expect(events[2].event, 'message');
      expect(events[2].data, 'plain');
    });
  });

  test('topicWithExpand', () {
    expect(topicWithExpand('games/g1', 'white,black'), 'games/g1?options={"query":{"expand":"white,black"}}');
  });

  test('subscribes after PB_CONNECT and delivers events by topic', () {
    fakeAsync((async) {
      final sse = FakeSse();
      final rt = Realtime(connect: sse.connect, subscribe: sse.subscribe);
      final got = <String>[];
      var polls = 0;
      final w = rt.watch('games/g1', onEvent: (e) => got.add('${e.action} ${e.record['id']}'), poll: () async => polls++);
      rt.watch('friends', onEvent: (e) => got.add('friend ${e.record['id']}'), poll: () async {});
      async.flushMicrotasks();
      expect(rt.state.value, RealtimeState.connecting);
      expect(sse.streams, hasLength(1));

      sse.hello('client1');
      async.flushMicrotasks();
      expect(sse.subscribed.single.$1, 'client1');
      expect(sse.subscribed.single.$2, ['friends', 'games/g1']);
      expect(rt.state.value, RealtimeState.live);
      expect(polls, 1); // caught up once on connect

      sse.send('games/g1', {'id': 'g1'});
      sse.send('games/g2', {'id': 'g2'});
      sse.send('friends', {'id': 'f1'}, 'create');
      async.flushMicrotasks();
      expect(got, ['update g1', 'friend f1']);

      // Removing a watch sends the shorter list.
      w.cancel();
      async.elapse(const Duration(milliseconds: 100));
      expect(sse.subscribed.last.$2, ['friends']);
      rt.dispose();
    });
  });

  test('reconnects with backoff and resubscribes; polls while down', () {
    fakeAsync((async) {
      final sse = FakeSse();
      final rt = Realtime(connect: sse.connect, subscribe: sse.subscribe);
      var polls = 0;
      rt.watch('games/g1',
          onEvent: (_) {},
          poll: () async => polls++,
          pollEvery: const Duration(milliseconds: 1500),
          livePollEvery: const Duration(seconds: 30));
      sse.hello('one');
      async.flushMicrotasks();
      expect(rt.state.value, RealtimeState.live);
      polls = 0;

      // While live, only the slow safety poll runs.
      async.elapse(const Duration(seconds: 10));
      expect(polls, 0);

      // The stream drops: polling every 1.5 s, reconnect after 1 s, 2 s, 4 s...
      sse.failConnect = true;
      sse.streams.last.close();
      async.flushMicrotasks();
      expect(rt.state.value, RealtimeState.polling);
      async.elapse(const Duration(seconds: 3));
      expect(polls, 2);
      expect(rt.connects, 3); // first + retries at 1 s and 3 s
      async.elapse(const Duration(seconds: 4));
      expect(rt.connects, 4); // next at 7 s
      expect(rt.failures, 4);

      // Back: the next try connects, resubscribes and catches up.
      sse.failConnect = false;
      async.elapse(const Duration(seconds: 8));
      expect(sse.streams, hasLength(2));
      sse.hello('two');
      async.flushMicrotasks();
      expect(sse.subscribed.last.$1, 'two');
      expect(sse.subscribed.last.$2, ['games/g1']);
      expect(rt.state.value, RealtimeState.live);
      expect(rt.failures, 0);
      final before = polls;
      async.elapse(const Duration(seconds: 10));
      expect(polls, before); // no fast polling once live again
      rt.dispose();
    });
  });

  test('a refused subscription counts as a failure', () {
    fakeAsync((async) {
      final sse = FakeSse()..failSubscribe = true;
      final rt = Realtime(connect: sse.connect, subscribe: sse.subscribe);
      rt.watch('games', onEvent: (_) {}, poll: () async {});
      sse.hello('x');
      async.flushMicrotasks();
      expect(rt.state.value, RealtimeState.polling);
      sse.failSubscribe = false;
      async.elapse(const Duration(seconds: 1));
      sse.hello('y');
      async.flushMicrotasks();
      expect(rt.state.value, RealtimeState.live);
      rt.dispose();
    });
  });

  test('a stream that never says hello times out', () {
    fakeAsync((async) {
      final sse = FakeSse();
      final rt = Realtime(connect: sse.connect, subscribe: sse.subscribe, stallTimeout: const Duration(seconds: 5));
      var polls = 0;
      rt.watch('games', onEvent: (_) {}, poll: () async => polls++, pollEvery: const Duration(seconds: 2));
      async.elapse(const Duration(seconds: 5));
      expect(rt.state.value, RealtimeState.polling);
      async.elapse(const Duration(seconds: 4));
      expect(polls, greaterThanOrEqualTo(2));
      rt.dispose();
    });
  });

  test('the last watch going closes the stream', () {
    fakeAsync((async) {
      final sse = FakeSse();
      final rt = Realtime(connect: sse.connect, subscribe: sse.subscribe);
      final w = rt.watch('games', onEvent: (_) {}, poll: () async {});
      sse.hello('x');
      async.flushMicrotasks();
      w.cancel();
      async.flushMicrotasks();
      expect(rt.state.value, RealtimeState.idle);
      expect(sse.streams.single.hasListener, isFalse);
      rt.dispose();
    });
  });
}
