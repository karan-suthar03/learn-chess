// Sound effects and haptics.
//
// Calm by design: every sound is a short, soft, synthesised wooden or bell
// tone (see tool/make_sounds.py), and every haptic is light. Nothing here may
// ever throw or block the UI: audio is a nicety, so every plugin call is
// guarded, time-limited and its failures swallowed.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The app's sound effects, as files under `assets/sounds/`.
enum Sfx {
  move('move.wav', 150),
  capture('capture.wav', 180),
  check('check.wav', 190),
  castle('castle.wav', 190),
  correct('correct.wav', 590),
  wrong('wrong.wav', 400, gain: 0.85),
  star('star.wav', 500, gain: 0.8),
  lessonComplete('lesson_complete.wav', 880, gain: 0.9),
  gameEnd('game_end.wav', 880, gain: 0.9),
  notify('notify.wav', 600, gain: 0.8);

  const Sfx(this.file, this.millis, {this.gain = 1.0});

  /// File name inside `assets/sounds/`.
  final String file;

  /// Length of the file in milliseconds (used to know when a player is free).
  final int millis;

  /// Relative loudness, multiplied with [Sounds.volume].
  final double gain;

  /// Path relative to the `assets/` prefix that audioplayers uses.
  String get assetPath => 'sounds/$file';
}

/// Something that can play the [Sfx] files. The default one uses the
/// audioplayers plugin; tests can pass their own (or none, for silence).
abstract class SoundBackend {
  Future<void> init();
  Future<void> play(Sfx sfx, double volume);
  Future<void> dispose();
}

/// Plays sounds, and pairs them with light haptics.
///
/// Use the shared [Sounds.instance]; call [init] once at start-up (it is safe
/// to call more than once, and safe to skip: the first sound initialises
/// lazily). All methods return immediately and never throw.
class Sounds {
  Sounds({SoundBackend? backend, bool useDefaultBackend = true})
    : _backend = backend,
      _useDefaultBackend = backend == null && useDefaultBackend;

  /// The app-wide instance.
  static final Sounds instance = Sounds();

  SoundBackend? _backend;
  final bool _useDefaultBackend;
  Future<void>? _initFuture;
  final Map<Sfx, DateTime> _lastPlayed = {};

  /// Master switch for sound effects (haptics are separate: see [haptics]).
  bool enabled = true;

  /// Haptic feedback on supported devices. Always a no-op on the web.
  bool haptics = true;

  double _volume = 0.6;

  /// Effect volume from 0 to 1 (default 0.6).
  double get volume => _volume;
  set volume(double v) =>
      _volume = v.isNaN ? 0.6 : v.clamp(0.0, 1.0).toDouble();

  /// Prepares the players and preloads the sound files. Never throws.
  Future<void> init() => _initFuture ??= _init();

  Future<void> _init() async {
    try {
      if (_backend == null && _useDefaultBackend && !_isFlutterTest) {
        _backend = AudioplayersBackend();
      }
      await _backend?.init().timeout(const Duration(seconds: 5));
    } catch (_) {
      // No audio on this device / in this environment: stay silent.
    }
  }

  /// Releases the players. Never throws.
  Future<void> dispose() async {
    final backend = _backend;
    _backend = null;
    _initFuture = null;
    try {
      await backend?.dispose().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  // ---------------------------------------------------------------- effects

  /// A piece moved (quiet move).
  void move() => _fire(Sfx.move, _Haptic.light);

  /// A piece was captured.
  void capture() => _fire(Sfx.capture, _Haptic.medium);

  /// A move gave check.
  void check() => _fire(Sfx.check, _Haptic.light);

  /// A castling move.
  void castle() => _fire(Sfx.castle, _Haptic.light);

  /// A right answer.
  void correct() => _fire(Sfx.correct, _Haptic.lightDouble);

  /// A wrong answer: a soft "not quite", never a buzzer.
  void wrong() => _fire(Sfx.wrong, _Haptic.veryLight);

  /// A star was earned.
  void star() => _fire(Sfx.star, _Haptic.light);

  /// A lesson was finished.
  void lessonComplete() => _fire(Sfx.lessonComplete, _Haptic.lightDouble);

  /// A game ended (win, loss or draw: the sound stays calm for all of them).
  void gameEnd() => _fire(Sfx.gameEnd, _Haptic.light);

  /// A gentle heads-up (a reminder, a review due, a coach note).
  void notify() => _fire(Sfx.notify, _Haptic.none);

  /// Haptic only: picking up a piece, choosing an option, toggling a setting.
  void select() => _haptic(_Haptic.selection);

  /// Picks the right sound for a played move. Check wins over capture, which
  /// wins over castling (a castling move can never capture).
  void playForMove({
    required bool capture,
    required bool check,
    required bool castle,
  }) {
    if (check) {
      this.check();
    } else if (capture) {
      this.capture();
    } else if (castle) {
      this.castle();
    } else {
      move();
    }
  }

  // --------------------------------------------------------------- internals

  void _fire(Sfx sfx, _Haptic haptic) {
    _haptic(haptic);
    if (!enabled || _volume <= 0) return;
    // The same sound twice within a few milliseconds only sounds phasey.
    final now = DateTime.now();
    final last = _lastPlayed[sfx];
    if (last != null && now.difference(last).inMilliseconds < 35) return;
    _lastPlayed[sfx] = now;
    unawaited(_play(sfx, (_volume * sfx.gain).clamp(0.0, 1.0).toDouble()));
  }

  Future<void> _play(Sfx sfx, double volume) async {
    try {
      await init();
      await _backend?.play(sfx, volume).timeout(const Duration(seconds: 2));
    } catch (_) {
      // E.g. the browser blocks audio before the first tap: ignore it; the
      // next sound after a user gesture will play.
    }
  }

  void _haptic(_Haptic kind) {
    if (!haptics || kind == _Haptic.none || kIsWeb) return;
    try {
      switch (kind) {
        case _Haptic.none:
          break;
        case _Haptic.selection:
        case _Haptic.veryLight:
          _swallow(HapticFeedback.selectionClick());
        case _Haptic.light:
          _swallow(HapticFeedback.lightImpact());
        case _Haptic.medium:
          _swallow(HapticFeedback.mediumImpact());
        case _Haptic.lightDouble:
          _swallow(HapticFeedback.lightImpact());
          _swallow(
            Future<void>.delayed(const Duration(milliseconds: 90), () async {
              if (haptics) await HapticFeedback.lightImpact();
            }),
          );
      }
    } catch (_) {}
  }

  static void _swallow(Future<void> f) {
    unawaited(f.catchError((Object _) {}));
  }

  static bool get _isFlutterTest {
    if (kIsWeb) return false;
    try {
      return Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return false;
    }
  }
}

enum _Haptic { none, selection, veryLight, light, medium, lightDouble }

/// [SoundBackend] on top of the audioplayers plugin.
///
/// Keeps a small shared pool of players. Each player remembers which file it
/// holds, so the common sounds stay loaded and replay at once; when every
/// player is busy the least recently used one is re-pointed, which lets sounds
/// overlap (a capture right after a move, a chime over a tock).
///
/// Android uses the low-latency (SoundPool) mode. The web uses a smaller pool,
/// because each web player owns an HTML audio element and an AudioContext;
/// browsers allow playback only after the first user gesture, and a refused
/// play is simply ignored.
class AudioplayersBackend implements SoundBackend {
  AudioplayersBackend({int? poolSize})
    : _poolSize = poolSize ?? (kIsWeb ? 4 : 6);

  final int _poolSize;
  final List<_Voice> _voices = [];
  bool _ready = false;

  static bool get _lowLatency =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<void> init() async {
    if (_ready) return;
    _ready = true;
    // Sounds mix with the user's music or podcast instead of pausing it.
    await _guard(
      AudioPlayer.global.setAudioContext(
        AudioContext(
          android: const AudioContextAndroid(
            contentType: AndroidContentType.sonification,
            usageType: AndroidUsageType.game,
            audioFocus: AndroidAudioFocus.none,
          ),
          iOS: AudioContextIOS(category: AVAudioSessionCategory.ambient),
        ),
      ),
    );
    // Copy the files into the cache once (native) so the first play is quick.
    if (!kIsWeb) {
      await _guard(
        AudioCache.instance.loadAll([for (final s in Sfx.values) s.assetPath]),
      );
    }
    // Warm the pool with the most frequent sounds.
    const warm = [
      Sfx.move,
      Sfx.capture,
      Sfx.correct,
      Sfx.wrong,
      Sfx.check,
      Sfx.castle,
    ];
    for (var i = 0; i < _poolSize; i++) {
      final voice = _Voice(_newPlayer());
      _voices.add(voice);
      if (i < warm.length) await _guard(voice.load(warm[i]));
    }
  }

  AudioPlayer _newPlayer() {
    final player = AudioPlayer();
    // Attach a listener at once, so a failed native "create" never surfaces
    // as an uncaught async error.
    _swallow(player.setReleaseMode(ReleaseMode.stop));
    if (_lowLatency) _swallow(player.setPlayerMode(PlayerMode.lowLatency));
    return player;
  }

  @override
  Future<void> play(Sfx sfx, double volume) async {
    if (!_ready) await init();
    if (_voices.isEmpty) return;
    final now = DateTime.now();
    // Prefer a free player that already holds this sound, then any free one,
    // then the one that started longest ago.
    _Voice? pick;
    for (final v in _voices) {
      if (v.sfx == sfx && v.isFree(now)) {
        pick = v;
        break;
      }
    }
    pick ??= _voices
        .where((v) => v.isFree(now))
        .fold<_Voice?>(
          null,
          (best, v) =>
              best == null || v.startedAt.isBefore(best.startedAt) ? v : best,
        );
    pick ??= _voices.reduce(
      (a, b) => a.startedAt.isBefore(b.startedAt) ? a : b,
    );
    // Claim it before any await, so overlapping calls pick different players.
    pick.startedAt = now;
    pick.busyUntil = now.add(Duration(milliseconds: sfx.millis + 20));
    await pick.play(sfx, volume);
  }

  @override
  Future<void> dispose() async {
    final voices = List<_Voice>.of(_voices);
    _voices.clear();
    _ready = false;
    for (final v in voices) {
      await _guard(v.player.dispose());
    }
  }

  static void _swallow(Future<void> f) {
    unawaited(f.catchError((Object _) {}));
  }

  static Future<void> _guard(Future<void> f) async {
    try {
      await f.timeout(const Duration(seconds: 3));
    } catch (_) {}
  }
}

class _Voice {
  _Voice(this.player);

  final AudioPlayer player;
  Sfx? sfx;
  DateTime startedAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime busyUntil = DateTime.fromMillisecondsSinceEpoch(0);

  bool isFree(DateTime now) => !now.isBefore(busyUntil);

  Future<void> load(Sfx s) async {
    if (sfx == s) return;
    sfx = null;
    await player
        .setSource(AssetSource(s.assetPath))
        .timeout(const Duration(seconds: 3));
    sfx = s;
  }

  Future<void> play(Sfx s, double volume) async {
    try {
      if (sfx != s) {
        await load(s);
      } else {
        await player.stop();
      }
      await player.setVolume(volume);
      await player.resume();
    } catch (_) {
      // Leave the player usable for the next sound.
      busyUntil = DateTime.fromMillisecondsSinceEpoch(0);
    }
  }
}
