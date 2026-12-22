import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:learn_chess/app/sound.dart';

/// Board sounds must be short; chimes may ring a little longer.
const _boardSounds = {'move.wav', 'capture.wav', 'check.wav', 'castle.wav'};

class _Recorder implements SoundBackend {
  final played = <Sfx>[];
  final volumes = <double>[];
  int inits = 0;

  @override
  Future<void> init() async => inits++;

  @override
  Future<void> play(Sfx sfx, double volume) async {
    played.add(sfx);
    volumes.add(volume);
  }

  @override
  Future<void> dispose() async {}
}

class _Broken implements SoundBackend {
  @override
  Future<void> init() => Future.error(StateError('no audio device'));

  @override
  Future<void> play(Sfx sfx, double volume) => throw StateError('no audio');

  @override
  Future<void> dispose() => throw StateError('no audio');
}

class _Hanging implements SoundBackend {
  @override
  Future<void> init() async {}

  @override
  Future<void> play(Sfx sfx, double volume) =>
      Future<void>.delayed(const Duration(days: 1));

  @override
  Future<void> dispose() async {}
}

void _allEffects(Sounds s) {
  s.move();
  s.capture();
  s.check();
  s.castle();
  s.correct();
  s.wrong();
  s.star();
  s.lessonComplete();
  s.gameEnd();
  s.notify();
  s.select();
  s.playForMove(capture: true, check: false, castle: false);
}

class _Wav {
  _Wav(this.bytes) : data = ByteData.sublistView(bytes);
  final Uint8List bytes;
  final ByteData data;
  int channels = 0, rate = 0, bits = 0, format = 0, dataBytes = 0;

  String tag(int at) => String.fromCharCodes(bytes.sublist(at, at + 4));

  /// Walks the RIFF chunks; returns null when the file is valid.
  String? parse() {
    if (bytes.length < 44) return 'too short';
    if (tag(0) != 'RIFF' || tag(8) != 'WAVE') return 'not a RIFF/WAVE file';
    if (data.getUint32(4, Endian.little) != bytes.length - 8) {
      return 'bad RIFF size';
    }
    var at = 12;
    while (at + 8 <= bytes.length) {
      final id = tag(at);
      final size = data.getUint32(at + 4, Endian.little);
      if (id == 'fmt ') {
        format = data.getUint16(at + 8, Endian.little);
        channels = data.getUint16(at + 10, Endian.little);
        rate = data.getUint32(at + 12, Endian.little);
        bits = data.getUint16(at + 22, Endian.little);
      } else if (id == 'data') {
        dataBytes = size;
        if (at + 8 + size > bytes.length) return 'truncated data chunk';
      }
      at += 8 + size + (size.isOdd ? 1 : 0);
    }
    if (format != 1) return 'not PCM';
    if (dataBytes == 0) return 'no audio data';
    return null;
  }

  double get millis => dataBytes / (channels * bits ~/ 8) / rate * 1000;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('sound assets', () {
    for (final sfx in Sfx.values) {
      test('${sfx.file} is a short 44.1 kHz 16-bit mono WAV', () {
        final file = File('assets/sounds/${sfx.file}');
        expect(file.existsSync(), isTrue, reason: '${file.path} is missing');
        final wav = _Wav(file.readAsBytesSync());
        expect(wav.parse(), isNull);
        expect(wav.channels, 1);
        expect(wav.bits, 16);
        expect(wav.rate, 44100);
        final board = _boardSounds.contains(sfx.file);
        expect(wav.millis, lessThan(board ? 200 : 900));
        expect(wav.bytes.length, lessThan(board ? 20 * 1024 : 80 * 1024));
        // The service uses the length to know when a player is free again.
        expect((wav.millis - sfx.millis).abs(), lessThan(10));
      });
    }

    test('the sounds folder is registered in pubspec.yaml', () {
      expect(
        File('pubspec.yaml').readAsStringSync(),
        contains('- assets/sounds/'),
      );
    });
  });

  group('Sounds', () {
    test('never throws when no audio plugin is available', () async {
      final s = Sounds(); // under flutter test: silent, no plugin calls
      await s.init();
      _allEffects(s);
      await s.dispose();
    });

    test('never throws when the backend fails', () async {
      final s = Sounds(backend: _Broken());
      await s.init();
      _allEffects(s);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await s.dispose();
    });

    test('returns at once even if playback hangs', () {
      final s = Sounds(backend: _Hanging());
      final watch = Stopwatch()..start();
      _allEffects(s);
      expect(watch.elapsedMilliseconds, lessThan(500));
    });

    test('the audioplayers backend fails quietly without the plugin', () async {
      final s = Sounds(backend: AudioplayersBackend(poolSize: 2));
      s.haptics = false;
      await s.init();
      _allEffects(s);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await s.dispose();
    });

    test('plays each effect once, through init', () async {
      final rec = _Recorder();
      final s = Sounds(backend: rec);
      s.move();
      s.capture();
      s.check();
      s.castle();
      s.correct();
      s.wrong();
      s.star();
      s.lessonComplete();
      s.gameEnd();
      s.notify();
      s.select(); // haptic only
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(rec.played, Sfx.values);
      expect(rec.inits, 1);
    });

    test('playForMove chooses check, then capture, then castle', () async {
      Future<Sfx> pick({
        bool capture = false,
        bool check = false,
        bool castle = false,
      }) async {
        final rec = _Recorder();
        Sounds(backend: rec)
            .playForMove(capture: capture, check: check, castle: castle);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return rec.played.single;
      }

      expect(await pick(), Sfx.move);
      expect(await pick(capture: true), Sfx.capture);
      expect(await pick(castle: true), Sfx.castle);
      expect(await pick(check: true), Sfx.check);
      expect(await pick(capture: true, check: true), Sfx.check);
      expect(await pick(castle: true, check: true), Sfx.check);
    });

    test('respects enabled and volume', () async {
      final rec = _Recorder();
      final s = Sounds(backend: rec);
      expect(s.volume, 0.6);
      expect(s.enabled, isTrue);
      expect(s.haptics, isTrue);
      s.enabled = false;
      s.move();
      s.enabled = true;
      s.volume = 2;
      expect(s.volume, 1.0);
      s.volume = 0;
      s.capture();
      s.volume = 0.5;
      s.correct();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(rec.played, [Sfx.correct]);
      expect(rec.volumes.single, closeTo(0.5 * Sfx.correct.gain, 1e-9));
    });

    test('drops an exact repeat fired within a few milliseconds', () async {
      final rec = _Recorder();
      final s = Sounds(backend: rec);
      s.move();
      s.move();
      s.capture();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      s.move();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(rec.played, [Sfx.move, Sfx.capture, Sfx.move]);
    });
  });
}
