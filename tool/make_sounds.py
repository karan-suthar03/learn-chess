#!/usr/bin/env python3
"""Synthesise the app's sound effects.

Every sound is made here from scratch (no samples, no third-party audio), so
the whole set is covered by the project's own license. Standard library only.

Usage (from the repository root):

    python3 tool/make_sounds.py            # writes assets/sounds/*.wav
    python3 tool/make_sounds.py --check    # also prints a numeric report

The feel we want: soft, warm and wooden. Moves are short "tocks" made from a
band-limited noise burst plus a few damped wooden resonances; feedback sounds
are marimba / kalimba / small-bell tones with soft attacks and long, gentle
decays. Output: 44.1 kHz, 16-bit, mono WAV, peak-normalised to about -6 dBFS,
with short cosine fades at both ends and no DC offset.
"""

import math
import os
import random
import struct
import sys
import wave

RATE = 44100
PEAK_DBFS = -6.0
PEAK = 10 ** (PEAK_DBFS / 20.0)  # ~0.501 of full scale

OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'assets', 'sounds')

# Fixed seed: the same script always produces byte-identical files.
random.seed(20261222)


# ---------------------------------------------------------------------------
# Building blocks
# ---------------------------------------------------------------------------

def n_samples(seconds):
    return int(round(seconds * RATE))


def silence(seconds):
    return [0.0] * n_samples(seconds)


def mix_into(dest, src, at_seconds=0.0, gain=1.0):
    """Add src into dest starting at a time offset (dest grows if needed)."""
    start = n_samples(at_seconds)
    end = start + len(src)
    if end > len(dest):
        dest.extend([0.0] * (end - len(dest)))
    for i, v in enumerate(src):
        dest[start + i] += v * gain
    return dest


def biquad_bandpass(signal, freq, q):
    """RBJ band-pass (constant 0 dB peak gain)."""
    w0 = 2 * math.pi * freq / RATE
    alpha = math.sin(w0) / (2 * q)
    cosw = math.cos(w0)
    b0, b1, b2 = alpha, 0.0, -alpha
    a0, a1, a2 = 1 + alpha, -2 * cosw, 1 - alpha
    b0, b1, b2, a1, a2 = b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0
    out = []
    x1 = x2 = y1 = y2 = 0.0
    for x in signal:
        y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2, x1 = x1, x
        y2, y1 = y1, y
        out.append(y)
    return out


def one_pole_lowpass(signal, cutoff):
    a = math.exp(-2 * math.pi * cutoff / RATE)
    out = []
    y = 0.0
    for x in signal:
        y = (1 - a) * x + a * y
        out.append(y)
    return out


def dc_block(signal, cutoff=20.0):
    """Gentle high-pass that removes any DC / sub-sonic drift."""
    r = math.exp(-2 * math.pi * cutoff / RATE)
    out = []
    x1 = y1 = 0.0
    for x in signal:
        y = x - x1 + r * y1
        x1, y1 = x, y
        out.append(y)
    return out


def noise_burst(seconds, decay, centre, q):
    """Band-limited noise with a fast exponential decay: the 'contact' click."""
    n = n_samples(seconds)
    raw = [random.uniform(-1.0, 1.0) * math.exp(-i / (decay * RATE)) for i in range(n)]
    return biquad_bandpass(raw, centre, q)


def damped_mode(seconds, freq, decay, amp=1.0, attack=0.0015, glide=0.0):
    """One damped sinusoid (a resonant mode of a wooden or metal body).

    glide: fractional pitch drop over the first ~30 ms (wood 'settling').
    """
    n = n_samples(seconds)
    out = []
    phase = 0.0
    att = max(1, n_samples(attack))
    for i in range(n):
        t = i / RATE
        f = freq * (1.0 + glide * math.exp(-t / 0.03))
        phase += 2 * math.pi * f / RATE
        env = math.exp(-t / decay)
        if i < att:
            env *= 0.5 - 0.5 * math.cos(math.pi * i / att)
        out.append(amp * env * math.sin(phase))
    return out


def tone(seconds, freq, partials, attack=0.004):
    """Sum of damped partials: [(ratio, amp, decay), ...]."""
    out = silence(seconds)
    for ratio, amp, decay in partials:
        if freq * ratio >= RATE / 2 * 0.9:
            continue
        mix_into(out, damped_mode(seconds, freq * ratio, decay, amp, attack))
    return out


# Timbres -------------------------------------------------------------------

def marimba(freq, seconds, decay=0.35):
    # A marimba bar is tuned so its first overtone sits two octaves up (4x),
    # the next near 10x; overtones die away much faster than the fundamental.
    note = tone(seconds, freq, [
        (1.0, 1.0, decay),
        (4.0, 0.28, decay * 0.18),
        (9.9, 0.06, decay * 0.07),
    ], attack=0.003)
    # A tiny soft mallet thump at the start gives it a woody front.
    mix_into(note, noise_burst(0.02, 0.004, freq * 2.0, 1.2), gain=0.08)
    return note


def kalimba(freq, seconds, decay=0.45):
    # Tine: strong fundamental, a bright inharmonic partial that fades fast.
    return tone(seconds, freq, [
        (1.0, 1.0, decay),
        (2.0, 0.12, decay * 0.4),
        (5.93, 0.10, decay * 0.08),
    ], attack=0.002)


def bell(freq, seconds, decay=0.35):
    # Small, soft bell: classic inharmonic ratios, quiet upper partials.
    return tone(seconds, freq, [
        (1.0, 1.0, decay),
        (2.0, 0.35, decay * 0.7),
        (2.76, 0.22, decay * 0.45),
        (5.40, 0.08, decay * 0.25),
        (8.93, 0.03, decay * 0.15),
    ], attack=0.002)


def tock(seconds=0.14, pitch=360.0, body=1.0, click=0.7, brightness=2100.0):
    """A soft wooden piece-on-board 'tock'."""
    out = silence(seconds)
    # Contact noise, band-limited so it reads as wood, not as hiss.
    mix_into(out, noise_burst(seconds, 0.0045, brightness, 0.9), gain=click)
    # Body resonances of the board: a low-mid mode (kept above ~300 Hz so
    # small phone speakers still reproduce it) with a small pitch settle and
    # two quieter, quicker modes above it (wood's modes are inharmonic).
    mix_into(out, damped_mode(seconds, pitch, 0.030, body, attack=0.001, glide=0.06))
    mix_into(out, damped_mode(seconds, pitch * 2.63, 0.012, body * 0.35, attack=0.001))
    mix_into(out, damped_mode(seconds, pitch * 4.9, 0.006, body * 0.15, attack=0.001))
    # Round off any harshness.
    return one_pole_lowpass(out, 5200.0)


# ---------------------------------------------------------------------------
# Finishing: DC removal, fades, normalisation
# ---------------------------------------------------------------------------

def finish(signal, fade_in=0.002, fade_out=0.02):
    sig = dc_block(signal)
    mean = sum(sig) / len(sig)
    sig = [v - mean for v in sig]
    n = len(sig)
    fi = max(1, n_samples(fade_in))
    fo = max(1, n_samples(fade_out))
    for i in range(fi):
        sig[i] *= 0.5 - 0.5 * math.cos(math.pi * i / fi)
    for i in range(fo):
        sig[n - 1 - i] *= 0.5 - 0.5 * math.cos(math.pi * i / fo)
    # Fades shift the mean slightly; take it out with a smooth (Hann-shaped)
    # correction so the ends stay at exactly zero and nothing clicks.
    mean = sum(sig) / n
    window = [0.5 - 0.5 * math.cos(2 * math.pi * i / (n - 1)) for i in range(n)]
    wsum = sum(window)
    sig = [v - mean * n * w / wsum for v, w in zip(sig, window)]
    sig[0] = 0.0
    sig[-1] = 0.0
    peak = max(abs(v) for v in sig) or 1.0
    return [v * PEAK / peak for v in sig]


def write_wav(name, signal):
    path = os.path.join(OUT_DIR, name)
    frames = b''.join(
        struct.pack('<h', max(-32767, min(32767, int(round(v * 32767))))) for v in signal)
    with wave.open(path, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(frames)
    return path


# ---------------------------------------------------------------------------
# The sound set
# ---------------------------------------------------------------------------

# Notes (Hz). Mostly a warm F major / pentatonic palette.
D4, A4 = 293.66, 440.00
C5, E5, F5, G5, A5 = 523.25, 659.25, 698.46, 783.99, 880.00
C6, E6 = 1046.50, 1318.51
F3 = 174.61


def make_move():
    return finish(tock(0.15), fade_out=0.03)


def make_capture():
    # Two layers: the moving piece lands a hair after the taken one is lifted,
    # with a slightly lower, fuller body.
    out = tock(0.18, pitch=300.0, body=1.15, click=0.75, brightness=1800.0)
    mix_into(out, tock(0.15, pitch=400.0, body=0.6, click=0.45, brightness=2400.0),
             at_seconds=0.018, gain=0.75)
    return finish(out[:n_samples(0.185)], fade_out=0.035)


def make_check():
    out = tock(0.19)
    # A gentle, higher wooden tap right after: attention, not alarm.
    tap = tone(0.12, 1480.0, [(1.0, 1.0, 0.035), (2.7, 0.25, 0.012)], attack=0.002)
    mix_into(out, tap, at_seconds=0.055, gain=0.32)
    return finish(out[:n_samples(0.19)], fade_out=0.035)


def make_castle():
    out = tock(0.10, pitch=340.0, body=0.9, click=0.65)
    mix_into(out, tock(0.11, pitch=385.0, body=1.0, click=0.65), at_seconds=0.08)
    return finish(out[:n_samples(0.19)], fade_out=0.03)


def make_correct():
    out = marimba(F5, 0.55, decay=0.18)
    mix_into(out, marimba(A5, 0.50, decay=0.22),
             at_seconds=0.09)
    return finish(out[:n_samples(0.60)], fade_out=0.12)


def make_wrong():
    # One soft, low, muted note (short decay, little overtone): "not quite".
    # D4 rather than lower: small phone speakers barely play below ~250 Hz.
    out = tone(0.40, D4, [
        (1.0, 1.0, 0.11),
        (2.0, 0.28, 0.04),
        (4.0, 0.04, 0.02),
    ], attack=0.008)
    return finish(one_pole_lowpass(out, 1800.0), fade_in=0.006, fade_out=0.12)


def make_star():
    out = bell(E6, 0.50, decay=0.14)
    mix_into(out, bell(E6 * 1.5, 0.35, decay=0.08),
             at_seconds=0.04, gain=0.25)
    return finish(out[:n_samples(0.50)], fade_out=0.15)


def make_lesson_complete():
    out = silence(0.88)
    notes = [(C5, 0.0), (E5, 0.10), (G5, 0.20), (C6, 0.31)]
    for i, (f, t) in enumerate(notes):
        last = i == len(notes) - 1
        dur = 0.88 - t
        voice = marimba(f, dur, decay=0.30 if last else 0.20)
        mix_into(voice, kalimba(f * 2, dur, decay=0.12), gain=0.18)
        mix_into(out, voice, at_seconds=t, gain=1.0 if last else 0.85)
    return finish(out[:n_samples(0.88)], fade_out=0.22)


def make_game_end():
    # Calm, resolved F major chord, gently rolled, kalimba-soft.
    out = silence(0.88)
    for i, f in enumerate([F3 * 2, A4, C5, F5]):
        mix_into(out, kalimba(f, 0.88 - 0.03 * i, decay=0.40), at_seconds=0.03 * i,
                 gain=[0.9, 0.7, 0.65, 0.5][i])
    return finish(one_pole_lowpass(out, 3500.0)[:n_samples(0.88)], fade_in=0.004,
                  fade_out=0.25)


def make_notify():
    return finish(bell(A5, 0.60, decay=0.18), fade_out=0.18)


SOUNDS = {
    'move.wav': make_move,
    'capture.wav': make_capture,
    'check.wav': make_check,
    'castle.wav': make_castle,
    'correct.wav': make_correct,
    'wrong.wav': make_wrong,
    'star.wav': make_star,
    'lesson_complete.wav': make_lesson_complete,
    'game_end.wav': make_game_end,
    'notify.wav': make_notify,
}


# ---------------------------------------------------------------------------
# Numeric check (we cannot listen in CI, so we measure)
# ---------------------------------------------------------------------------

def analyse(path):
    with wave.open(path, 'rb') as w:
        ch, width, rate, n = w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()
        data = w.readframes(n)
    samples = struct.unpack('<%dh' % n, data)
    peak = max(abs(s) for s in samples)
    clipped = sum(1 for s in samples if abs(s) >= 32767)
    dc = sum(samples) / n / 32768.0
    edge = n_samples(0.001)
    head = max(abs(s) for s in samples[:edge]) / 32768.0
    tail = max(abs(s) for s in samples[-edge:]) / 32768.0
    return {
        'channels': ch, 'bits': width * 8, 'rate': rate,
        'ms': 1000.0 * n / rate,
        'bytes': os.path.getsize(path),
        'peak_dbfs': 20 * math.log10(peak / 32768.0) if peak else -999.0,
        'clipped': clipped,
        'dc': dc,
        'first_ms_peak': head,
        'last_ms_peak': tail,
        'first_sample': samples[0],
        'last_sample': samples[-1],
    }


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    for name, fn in SOUNDS.items():
        write_wav(name, fn())
    if '--check' in sys.argv:
        ok = True
        print('%-20s %6s %7s %8s %5s %9s %7s %7s' % (
            'file', 'ms', 'bytes', 'peak dB', 'clip', 'dc', 'head', 'tail'))
        for name in SOUNDS:
            r = analyse(os.path.join(OUT_DIR, name))
            limit_ms = 200 if name in ('move.wav', 'capture.wav', 'check.wav', 'castle.wav') else 900
            good = (r['channels'] == 1 and r['bits'] == 16 and r['rate'] == RATE
                    and r['ms'] < limit_ms and r['bytes'] < 80 * 1024
                    and r['clipped'] == 0 and -6.5 < r['peak_dbfs'] < -5.5
                    and abs(r['dc']) < 1e-3 and r['first_sample'] == 0
                    and r['last_sample'] == 0 and r['last_ms_peak'] < 0.01)
            ok = ok and good
            print('%-20s %6.0f %7d %8.2f %5d %9.2e %7.4f %7.4f %s' % (
                name, r['ms'], r['bytes'], r['peak_dbfs'], r['clipped'], r['dc'],
                r['first_ms_peak'], r['last_ms_peak'], 'ok' if good else 'FAIL'))
        if not ok:
            sys.exit(1)


if __name__ == '__main__':
    main()
