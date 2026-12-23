// Merging two copies of the learner's saved progress (the JSON made by
// Progress.toJson), for example the one on this phone and the one in the
// account that another phone or the web saved.
//
// The merge keeps everything either copy learned: a lesson finished on one
// device stays finished, games and notes from both are kept, a review card
// keeps the copy that has seen more reviews. It gives the same answer in
// either order (merge(a, b) equals merge(b, a)), so devices that sync in any
// order end up with the same progress.
//
// "Start over" and "Restore a backup" replace progress instead of adding to
// it: they raise the copy's epoch, and a copy with a higher epoch wins whole.

import 'dart:convert';

typedef Json = Map<String, dynamic>;

/// Keys merged below. Anything else (from a newer app version) is taken from
/// the more recently saved copy.
const _known = {
  'ep', 'ua', 'onboarded', 'start', 'settings', 'lessons', 'cards',
  'personal', 'games', 'days', 'minutes', 'gr', 'pr', 'lra', 'ps', 'pst',
  'pd', 'alog', 'notes', 'rev', 'vb',
};

/// Caps that match the ones in Progress.
const maxGames = 200;
const maxSeenPuzzles = 4000;
const maxLogEntries = 600;
const maxReviews = 150;

/// Merges two saved copies of progress.
Json mergeProgress(Json a, Json b) {
  final ea = _int(a['ep']), eb = _int(b['ep']);
  if (ea != eb) return _copy(ea > eb ? a : b);

  // The more recently saved copy breaks ties.
  final aNewer = _compare(_time(a['ua']), _time(b['ua'])) > 0 ||
      (_time(a['ua']) == _time(b['ua']) && canonical(a).compareTo(canonical(b)) >= 0);
  final newer = aNewer ? a : b, older = aNewer ? b : a;

  final out = <String, dynamic>{};
  for (final k in older.keys) {
    if (!_known.contains(k)) out[k] = older[k];
  }
  for (final k in newer.keys) {
    if (!_known.contains(k)) out[k] = newer[k];
  }

  out['ep'] = ea;
  out['ua'] = _later(a['ua'], b['ua']);

  // Onboarding and settings.
  final oa = a['onboarded'] == true, ob = b['onboarded'] == true;
  out['onboarded'] = oa || ob;
  out['start'] = (oa && !ob)
      ? a['start']
      : (ob && !oa)
          ? b['start']
          // Both onboarded: keep the place a learner chose to start from.
          : (newer['start'] ?? older['start']);
  out['settings'] = _copy(_map(newer['settings']).isNotEmpty
      ? _map(newer['settings'])
      : _map(older['settings']));

  // Lessons: best stars and accuracy, latest finish time.
  out['lessons'] = _mergeMaps(_map(a['lessons']), _map(b['lessons']), (x, y) {
    final mx = _map(x), my = _map(y);
    return {
      's': _max(mx['s'], my['s']),
      'a': _max(mx['a'], my['a']),
      't': _later(mx['t'], my['t']),
    };
  });

  // Review cards: the copy with more reviews knows more; then the later one.
  out['cards'] = _mergeMaps(_map(a['cards']), _map(b['cards']), (x, y) {
    final mx = _map(x), my = _map(y);
    final rx = _int(mx['r']), ry = _int(my['r']);
    if (rx != ry) return _copy(rx > ry ? mx : my);
    final lx = _time(_map(mx['c'])['lastReview']);
    final ly = _time(_map(my['c'])['lastReview']);
    final c = _compare(lx, ly);
    if (c != 0) return _copy(c > 0 ? mx : my);
    return _copy(_pick(mx, my));
  });

  out['personal'] = _mergeMaps(_map(a['personal']), _map(b['personal']),
      (x, y) => _copy(_pick(_map(x), _map(y))));

  // Games: both lists, newest first.
  out['games'] = _union(
    _list(a['games']),
    _list(b['games']),
    key: (g) => '${g['t']}|${g['bn']}',
    newestFirst: true,
    time: (g) => g['t'],
    cap: maxGames,
  );

  out['days'] = ({..._strings(a['days']), ..._strings(b['days'])}.toList()
    ..sort());
  out['minutes'] = _mergeMaps(
      _map(a['minutes']), _map(b['minutes']), (x, y) => _max(x, y));

  // Game rating: from the copy that rated a game last.
  final lraCmp = _compare(_time(a['lra']), _time(b['lra']));
  final ratedBy = lraCmp > 0 ? a : (lraCmp < 0 ? b : newer);
  if (ratedBy['gr'] != null) out['gr'] = _copy(_map(ratedBy['gr']));
  out['lra'] = _later(a['lra'], b['lra']);

  // Puzzle rating and counts: from the copy that has tried more puzzles.
  final ta = _int(_map(a['pst'])['t']), tb = _int(_map(b['pst'])['t']);
  final puzzler = ta > tb ? a : (tb > ta ? b : newer);
  if (puzzler['pr'] != null) out['pr'] = _copy(_map(puzzler['pr']));
  out['pst'] = _copy(_map(puzzler['pst']));
  final seenBase = _strings(puzzler['ps']);
  final seenOther = _strings(identical(puzzler, a) ? b['ps'] : a['ps']);
  final seen = <String>{...seenBase};
  for (final id in seenOther) {
    seen.add(id);
  }
  var seenList = seen.toList();
  if (seenList.length > maxSeenPuzzles) {
    seenList = seenList.sublist(seenList.length - maxSeenPuzzles);
  }
  out['ps'] = seenList;

  // Daily puzzle: the later day; finished if either copy finished it.
  final da = _map(a['pd']), db = _map(b['pd']);
  final dayCmp = '${da['d'] ?? ''}'.compareTo('${db['d'] ?? ''}');
  if (dayCmp != 0) {
    out['pd'] = _copy(dayCmp > 0 ? da : db);
  } else {
    final base = _map(newer['pd']);
    final sameId = da['id'] == db['id'];
    out['pd'] = {
      'd': base['d'],
      'id': base['id'],
      's': sameId ? (da['s'] == true || db['s'] == true) : base['s'] == true,
    };
  }

  // Training log: entries keyed by when they started; the longer copy of an
  // entry wins (sittings grow as they're merged).
  out['alog'] = _union(
    _list(a['alog']),
    _list(b['alog']),
    key: (e) => '${e['s']}|${e['a']}|${e['d'] ?? ''}',
    prefer: (x, y) {
      final c = _compare(_time(x['e']), _time(y['e']));
      if (c != 0) return c > 0 ? x : y;
      return _pick(x, y);
    },
    newestFirst: false,
    time: (e) => e['e'],
    cap: maxLogEntries,
  );

  out['notes'] = {
    ..._map(older['notes']),
    ..._map(newer['notes']),
  };

  out['rev'] = _union(
    _list(a['rev']),
    _list(b['rev']),
    key: (r) => '${r['t']}|${r['o']}',
    newestFirst: true,
    time: (r) => r['t'],
    cap: maxReviews,
  );

  out['vb'] = _mergeMaps(_map(a['vb']), _map(b['vb']), (x, y) => _max(x, y));
  return out;
}

/// The same JSON with object keys sorted and whole numbers written without a
/// decimal point, so two copies can be compared as text (a server may turn
/// 3.0 into 3).
String canonical(Object? value) => jsonEncode(_canon(value));

/// True when two copies hold the same progress.
bool sameProgress(Json a, Json b) => canonical(a) == canonical(b);

Object? _canon(Object? v) {
  if (v is Map) {
    final keys = v.keys.map((k) => '$k').toList()..sort();
    return {for (final k in keys) k: _canon(v[k])};
  }
  if (v is List) return v.map(_canon).toList();
  if (v is double && v.isFinite && v == v.truncateToDouble()) return v.toInt();
  return v;
}

// Helpers -------------------------------------------------------------------

Json _map(Object? v) =>
    v is Map ? v.map((k, v) => MapEntry('$k', v)) : <String, dynamic>{};

List<Json> _list(Object? v) =>
    v is List ? [for (final e in v) if (e is Map) _map(e)] : const [];

List<String> _strings(Object? v) =>
    v is List ? [for (final e in v) if (e is String) e] : const [];

int _int(Object? v) => v is num ? v.toInt() : 0;

num? _max(Object? x, Object? y) {
  if (x is! num) return y is num ? y : null;
  if (y is! num) return x;
  return x >= y ? x : y;
}

Json _copy(Json m) => jsonDecode(jsonEncode(m)) as Json;

/// A deterministic pick between two equal-ranked values.
Json _pick(Json x, Json y) => canonical(x).compareTo(canonical(y)) >= 0 ? x : y;

DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v) : null;

int _compare(DateTime? x, DateTime? y) {
  if (x == null) return y == null ? 0 : -1;
  if (y == null) return 1;
  return x.compareTo(y);
}

Object? _later(Object? x, Object? y) {
  final c = _compare(_time(x), _time(y));
  if (c != 0) return c > 0 ? x : y;
  if (x is String && y is String) return x.compareTo(y) >= 0 ? x : y;
  return x ?? y;
}

Json _mergeMaps(Json a, Json b, Object? Function(Object? x, Object? y) both) {
  final out = <String, dynamic>{};
  final keys = {...a.keys, ...b.keys}.toList()..sort();
  for (final k in keys) {
    if (!a.containsKey(k)) {
      out[k] = b[k];
    } else if (!b.containsKey(k)) {
      out[k] = a[k];
    } else {
      out[k] = both(a[k], b[k]);
    }
  }
  return out;
}

List<Json> _union(
  List<Json> a,
  List<Json> b, {
  required String Function(Json) key,
  Json Function(Json x, Json y)? prefer,
  required bool newestFirst,
  required Object? Function(Json) time,
  required int cap,
}) {
  final byKey = <String, Json>{};
  for (final e in [...a, ...b]) {
    final k = key(e);
    final had = byKey[k];
    byKey[k] = had == null ? e : (prefer ?? _pick)(had, e);
  }
  final list = byKey.entries.toList()
    ..sort((x, y) {
      final c = _compare(_time(time(x.value)), _time(time(y.value)));
      return c != 0 ? c : x.key.compareTo(y.key);
    });
  var values = [for (final e in list) _copy(e.value)];
  if (values.length > cap) values = values.sublist(values.length - cap);
  return newestFirst ? values.reversed.toList() : values;
}
