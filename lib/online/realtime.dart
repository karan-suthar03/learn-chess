// Live updates from the Learn Chess server: PocketBase realtime over
// server-sent events.
//
//   GET  /api/realtime                  an SSE stream; its first event,
//                                       PB_CONNECT, carries the clientId
//   POST /api/realtime                  {clientId, subscriptions}, with the
//                                       session token, says what to send
//
// Each event is named after its subscription and carries
// {"action": "create" | "update" | "delete", "record": {...}}.
//
// Screens [watch] a topic with a way to read it again. While the stream is
// up, events arrive as they happen (and each watch is also read again now and
// then, in case the connection died quietly). When it drops, the client
// reconnects with backoff and subscribes again; meanwhile every watch is read
// on its own timer instead (polling), so a game goes on even where streaming
// doesn't work.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// One server-sent event.
class SseMessage {
  const SseMessage({this.event = 'message', this.data = '', this.id});
  final String event;
  final String data;
  final String? id;

  @override
  String toString() => 'SseMessage($event, $data)';
}

/// Splits an SSE byte stream into events (the text/event-stream format).
Stream<SseMessage> parseSse(Stream<List<int>> bytes) async* {
  var event = '';
  final data = <String>[];
  String? id;
  await for (final line in bytes.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.isEmpty) {
      if (data.isNotEmpty || event.isNotEmpty) {
        yield SseMessage(event: event.isEmpty ? 'message' : event, data: data.join('\n'), id: id);
      }
      event = '';
      data.clear();
      continue;
    }
    if (line.startsWith(':')) continue; // a comment
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    switch (field) {
      case 'event':
        event = value;
      case 'data':
        data.add(value);
      case 'id':
        id = value;
    }
  }
}

/// A record change pushed by the server.
class RealtimeEvent {
  const RealtimeEvent({required this.topic, required this.action, required this.record});

  /// The subscription it came for.
  final String topic;

  /// create | update | delete
  final String action;
  final Map<String, dynamic> record;
}

enum RealtimeState {
  /// Nobody is watching anything.
  idle,

  /// Opening the stream.
  connecting,

  /// Events arrive as they happen.
  live,

  /// The stream is down: watches are polled until it comes back.
  polling,
}

/// A topic subscription with "expand" so records come with their players,
/// like `games/abc?options={"query":{"expand":"white,black"}}`.
String topicWithExpand(String topic, String expand) =>
    '$topic?options=${jsonEncode({
          'query': {'expand': expand}
        })}';

/// Something a screen watches. Cancel it when the screen goes.
class RealtimeWatch {
  RealtimeWatch._(this._owner, this.topic, this.onEvent, this.poll, this.pollEvery, this.livePollEvery);

  final Realtime _owner;
  final String topic;
  final void Function(RealtimeEvent e) onEvent;
  final Future<void> Function() poll;
  final Duration pollEvery;
  final Duration livePollEvery;
  Timer? _timer;
  bool _polling = false;
  bool _cancelled = false;

  bool get cancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _timer?.cancel();
    _owner._remove(this);
  }

  Future<void> _poll() async {
    if (_polling || _cancelled) return;
    _polling = true;
    try {
      await poll();
    } catch (_) {
      // The watcher shows its own problems; polling just goes on.
    } finally {
      _polling = false;
    }
  }

  void _schedule(Duration every) {
    _timer?.cancel();
    if (_cancelled) return;
    _timer = Timer.periodic(every, (_) => _poll());
  }
}

/// Opens the event stream. The default uses package:http (which streams with
/// fetch on the web).
typedef SseConnect = Stream<SseMessage> Function();

/// Sends the subscriptions for a clientId.
typedef SseSubscribe = Future<void> Function(String clientId, List<String> topics);

class Realtime {
  Realtime({
    required this.connect,
    required this.subscribe,
    this.minBackoff = const Duration(seconds: 1),
    this.maxBackoff = const Duration(seconds: 30),
    this.subscribeDelay = const Duration(milliseconds: 50),
    this.stallTimeout = const Duration(seconds: 15),
  });

  /// Realtime from a Learn Chess server at [baseUrl].
  factory Realtime.http(String baseUrl, {http.Client? client, required String? Function() token}) {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final c = client ?? http.Client();
    return Realtime(
      connect: () async* {
        final req = http.Request('GET', Uri.parse('$base/api/realtime'));
        req.headers['Accept'] = 'text/event-stream';
        req.headers['Cache-Control'] = 'no-cache';
        final res = await c.send(req);
        if (res.statusCode != 200) {
          throw http.ClientException('Realtime answered ${res.statusCode}');
        }
        yield* parseSse(res.stream);
      },
      subscribe: (clientId, topics) async {
        final req = http.Request('POST', Uri.parse('$base/api/realtime'));
        req.headers['Content-Type'] = 'application/json';
        final t = token();
        if (t != null && t.isNotEmpty) req.headers['Authorization'] = t;
        req.body = jsonEncode({'clientId': clientId, 'subscriptions': topics});
        final res = await http.Response.fromStream(await c.send(req).timeout(const Duration(seconds: 15)));
        if (res.statusCode >= 300) {
          throw http.ClientException('Realtime subscribe answered ${res.statusCode}');
        }
      },
    );
  }

  final SseConnect connect;
  final SseSubscribe subscribe;
  final Duration minBackoff;
  final Duration maxBackoff;

  /// Watches added at once are sent in one request.
  final Duration subscribeDelay;

  /// With no PB_CONNECT this long after opening, the stream counts as failed.
  final Duration stallTimeout;

  final List<RealtimeWatch> _watches = [];
  final ValueNotifier<RealtimeState> state = ValueNotifier(RealtimeState.idle);

  StreamSubscription<SseMessage>? _sub;
  String? _clientId;
  Timer? _retry;
  Timer? _subscribeTimer;
  Timer? _stall;
  int _failures = 0;
  bool _disposed = false;

  /// Times the stream was opened (tests).
  @visibleForTesting
  int connects = 0;

  /// Consecutive failures since the stream last worked.
  int get failures => _failures;

  List<String> get topics => _watches.map((w) => w.topic).toSet().toList()..sort();

  /// Watches [topic]: [onEvent] gets its events while the stream is up, and
  /// [poll] reads it again every [pollEvery] while it isn't (and every
  /// [livePollEvery] while it is, as a safety net). [poll] also runs once each
  /// time the stream comes back, to catch up on what was missed.
  RealtimeWatch watch(
    String topic, {
    required void Function(RealtimeEvent e) onEvent,
    required Future<void> Function() poll,
    Duration pollEvery = const Duration(seconds: 10),
    Duration livePollEvery = const Duration(seconds: 30),
  }) {
    final w = RealtimeWatch._(this, topic, onEvent, poll, pollEvery, livePollEvery);
    _watches.add(w);
    w._schedule(state.value == RealtimeState.live ? livePollEvery : pollEvery);
    if (_sub == null && _retry == null) {
      _open();
    } else if (_clientId != null) {
      _queueSubscribe();
    }
    return w;
  }

  void _remove(RealtimeWatch w) {
    _watches.remove(w);
    if (_watches.isEmpty) {
      _closeStream();
      _retry?.cancel();
      _retry = null;
      _failures = 0;
      _setState(RealtimeState.idle);
    } else if (_clientId != null) {
      _queueSubscribe();
    }
  }

  void _setState(RealtimeState s) {
    if (_disposed || state.value == s) return;
    final wasLive = state.value == RealtimeState.live;
    state.value = s;
    if (s == RealtimeState.live || wasLive) {
      for (final w in _watches) {
        w._schedule(s == RealtimeState.live ? w.livePollEvery : w.pollEvery);
      }
    }
  }

  void _open() {
    if (_disposed || _watches.isEmpty) return;
    _retry = null;
    _closeStream();
    connects++;
    if (state.value != RealtimeState.polling) _setState(RealtimeState.connecting);
    _stall = Timer(stallTimeout, () => _failed());
    try {
      _sub = connect().listen(_onMessage, onError: (Object _) => _failed(), onDone: _failed, cancelOnError: true);
    } catch (_) {
      _failed();
    }
  }

  void _closeStream() {
    _stall?.cancel();
    _stall = null;
    _subscribeTimer?.cancel();
    _subscribeTimer = null;
    _sub?.cancel();
    _sub = null;
    _clientId = null;
  }

  void _onMessage(SseMessage m) {
    if (m.event == 'PB_CONNECT') {
      String? id;
      try {
        final j = jsonDecode(m.data);
        if (j is Map && j['clientId'] is String) id = j['clientId'] as String;
      } catch (_) {}
      id ??= m.id;
      if (id == null || id.isEmpty) return;
      _stall?.cancel();
      _clientId = id;
      _sendSubscriptions(catchUp: true);
      return;
    }
    Map<String, dynamic>? j;
    try {
      final d = jsonDecode(m.data);
      if (d is Map) j = d.map((k, v) => MapEntry('$k', v));
    } catch (_) {}
    final record = j?['record'];
    if (j == null || record is! Map) return;
    final e = RealtimeEvent(
      topic: m.event,
      action: '${j['action'] ?? 'update'}',
      record: record.map((k, v) => MapEntry('$k', v)),
    );
    for (final w in List.of(_watches)) {
      if (w.topic == m.event && !w.cancelled) w.onEvent(e);
    }
  }

  void _queueSubscribe() {
    _subscribeTimer?.cancel();
    _subscribeTimer = Timer(subscribeDelay, () => _sendSubscriptions(catchUp: false));
  }

  Future<void> _sendSubscriptions({required bool catchUp}) async {
    final id = _clientId;
    if (id == null || _disposed) return;
    try {
      await subscribe(id, topics);
    } catch (_) {
      if (_clientId == id) _failed();
      return;
    }
    if (_clientId != id) return;
    _failures = 0;
    _setState(RealtimeState.live);
    if (catchUp) {
      for (final w in List.of(_watches)) {
        unawaited(w._poll());
      }
    }
  }

  void _failed() {
    if (_disposed) return;
    _closeStream();
    if (_watches.isEmpty) return;
    _failures++;
    _setState(RealtimeState.polling);
    final ms = math.min(maxBackoff.inMilliseconds, minBackoff.inMilliseconds * (1 << math.min(_failures - 1, 10)));
    _retry?.cancel();
    _retry = Timer(Duration(milliseconds: ms), _open);
  }

  /// Opens the stream again now (when the app comes back to the front).
  void reconnect() {
    if (_watches.isEmpty || _disposed) return;
    _retry?.cancel();
    _retry = null;
    _open();
  }

  void dispose() {
    if (_disposed) return;
    for (final w in List.of(_watches)) {
      w._timer?.cancel();
      w._cancelled = true;
    }
    _watches.clear();
    _closeStream();
    _retry?.cancel();
    _disposed = true;
    state.dispose();
  }
}
