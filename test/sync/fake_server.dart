// An in-memory stand-in for the Learn Chess server (server/), with the same
// answers for the calls the app makes: sign up, log in, refresh, delete an
// account, and the progress record with its rev check.

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class FakeServer {
  final users = <String, ({String id, String password})>{};
  final tokens = <String, String>{}; // token -> user id
  final records = <String, Map<String, dynamic>>{}; // record id -> record
  var online = true;
  var calls = 0;
  var _n = 0;

  /// Runs before each progress write is applied, to simulate another device
  /// saving at the same moment.
  void Function()? beforeWrite;

  http.Client client() => MockClient(_handle);

  String _id(String prefix) => '$prefix${++_n}';

  Map<String, dynamic>? recordFor(String userId) {
    for (final r in records.values) {
      if (r['user'] == userId) return r;
    }
    return null;
  }

  /// Saves progress as another device would.
  void writeAs(String email, Map<String, dynamic> data) {
    final uid = users[email]!.id;
    final r = recordFor(uid);
    if (r == null) {
      final id = _id('rec');
      records[id] = {'id': id, 'user': uid, 'rev': 1, 'data': _round(data)};
    } else {
      r['rev'] = (r['rev'] as int) + 1;
      r['data'] = _round(data);
    }
  }

  /// What a real server does to JSON: 3.0 comes back as 3.
  static Map<String, dynamic> _round(Map<String, dynamic> j) =>
      jsonDecode(jsonEncode(_strip(j))) as Map<String, dynamic>;

  static Object? _strip(Object? v) {
    if (v is Map) return v.map((k, v) => MapEntry('$k', _strip(v)));
    if (v is List) return v.map(_strip).toList();
    if (v is double && v == v.truncateToDouble()) return v.toInt();
    return v;
  }

  http.Response _json(int code, Object body) =>
      http.Response(jsonEncode(body), code, headers: {'content-type': 'application/json'});

  Future<http.Response> _handle(http.Request req) async {
    calls++;
    if (!online) throw http.ClientException('offline');
    final path = req.url.path;
    final body = req.body.isEmpty ? <String, dynamic>{} : jsonDecode(req.body) as Map<String, dynamic>;
    final uid = tokens[req.headers['Authorization'] ?? ''];

    if (req.method == 'POST' && path == '/api/collections/users/records') {
      final email = body['email'] as String;
      if (users.containsKey(email)) {
        return _json(400, {
          'data': {'email': {'code': 'validation_not_unique', 'message': 'Value must be unique.'}}
        });
      }
      if ((body['password'] as String).length < 8) {
        return _json(400, {
          'data': {'password': {'code': 'validation_min_text_constraint'}}
        });
      }
      final id = _id('u');
      users[email] = (id: id, password: body['password'] as String);
      return _json(200, {'id': id, 'email': email});
    }
    if (req.method == 'POST' && path == '/api/collections/users/auth-with-password') {
      final u = users[body['identity']];
      if (u == null || u.password != body['password']) {
        return _json(400, {'message': 'Failed to authenticate.'});
      }
      final token = _id('t');
      tokens[token] = u.id;
      return _json(200, {
        'token': token,
        'record': {'id': u.id, 'email': body['identity']}
      });
    }
    if (req.method == 'POST' && path == '/api/collections/users/auth-refresh') {
      if (uid == null) return _json(401, {'message': 'The request requires valid record authorization token.'});
      final token = _id('t');
      tokens[token] = uid;
      final email = users.entries.firstWhere((e) => e.value.id == uid).key;
      return _json(200, {
        'token': token,
        'record': {'id': uid, 'email': email}
      });
    }
    if (req.method == 'POST' && path == '/api/collections/users/request-password-reset') {
      return http.Response('', 204);
    }
    if (req.method == 'DELETE' && path.startsWith('/api/collections/users/records/')) {
      final id = path.split('/').last;
      if (uid != id) return _json(404, {'message': 'Not found.'});
      users.removeWhere((_, u) => u.id == id);
      records.removeWhere((_, r) => r['user'] == id);
      tokens.removeWhere((_, u) => u == id);
      return http.Response('', 204);
    }
    if (path == '/api/collections/progress/records' && req.method == 'GET') {
      final r = uid == null ? null : recordFor(uid);
      return _json(200, {'items': [if (r != null) r]});
    }
    if (path == '/api/collections/progress/records' && req.method == 'POST') {
      if (uid == null || body['user'] != uid) return _json(400, {'message': 'Failed to create record.'});
      beforeWrite?.call();
      if (recordFor(uid) != null) {
        return _json(400, {
          'data': {'user': {'code': 'validation_not_unique'}}
        });
      }
      if (body['rev'] != 1) return _json(409, {'message': 'stale'});
      final id = _id('rec');
      records[id] = {'id': id, 'user': uid, 'rev': 1, 'data': _round(body['data'] as Map<String, dynamic>)};
      return _json(200, records[id]!);
    }
    if (path.startsWith('/api/collections/progress/records/') && req.method == 'PATCH') {
      final r = records[path.split('/').last];
      if (uid == null || r == null || r['user'] != uid) return _json(404, {'message': 'Not found.'});
      beforeWrite?.call();
      if (body['rev'] != (r['rev'] as int) + 1) return _json(409, {'message': 'stale'});
      r['rev'] = body['rev'];
      r['data'] = _round(body['data'] as Map<String, dynamic>);
      return _json(200, r);
    }
    return _json(404, {'message': 'Not found.'});
  }
}
