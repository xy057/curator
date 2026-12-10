import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:score_engine/score_engine.dart';

import 'basic_pitch_model.dart';
import 'demo_score.dart';

void main() {
  test('a recording of the demo, its first eight bars repeated and quickening throughout, aligns to every bar', () {
    final starts = [for (var i = 0; i <= 44; i++) i * 3.0];
    final notes = soundingNotes(demoScore(), starts).toList();
    const passes = [ScorePass(0, 24), ScorePass(0, 132)];

    // Played: 1.5 s of silence, then 70 quarters a minute quickening to 110 by the end.
    const rate = 11025, played = 156.0;
    double secondsAt(double p) {
      const a = 70 / 60, k = (110 / 60 - a) / played;
      return 1.5 + math.log((a + k * p) / a) / k;
    }

    // Each note a tone of three harmonics, struck and settling to a sustain (a tie holds it).
    final samples = Float32List(((secondsAt(played) + 1) * rate).ceil());
    var offset = 0.0;
    for (final pass in passes) {
      final struck = <(String, int), double>{};
      for (final n in notes.where((n) => n.start >= pass.start && n.start < pass.end)) {
        final origin = n.tied ? struck[(n.partId, n.midi)] ?? n.start : n.start;
        struck[(n.partId, n.midi)] = origin;
        final hz = 440 * math.pow(2, (n.midi - 69) / 12), from = secondsAt(offset + origin), end = secondsAt(offset + n.end);
        for (var i = (secondsAt(offset + n.start) * rate).round(); i < math.min(samples.length, (end + 0.1) * rate); i++) {
          final t = i / rate;
          final level = (0.4 + 0.6 * math.exp(-2 * (t - from))) * (t > end ? math.exp(-30 * (t - end)) : 1);
          samples[i] += 0.02 * level * (math.sin(2 * math.pi * hz * t) + math.sin(4 * math.pi * hz * t) / 2 + math.sin(6 * math.pi * hz * t) / 3);
        }
      }
      offset += pass.end - pass.start;
    }

    final anchors = AudioAlignment.anchors(
      audio: heardFrames(samples, rate.toDouble()),
      notes: notes,
      measureStarts: starts,
      passes: passes,
    );

    expect([for (final a in anchors) if (a.isWarp) (a.quarter, a.jumpTo)], [(24.0, 0.0)]);
    final sync = SyncMap(measureStarts: starts, defaultTempo: 100)..load(anchors);
    for (final (k, (from, to, at)) in [(0.0, 24.0, 0.0), (0.0, 132.0, 24.0)].indexed) {
      for (final q in starts.where((q) => q >= from && q <= to)) {
        expect(sync.secondsAtQuarter(q, pass: k), closeTo(secondsAt(at + q - from), 0.1), reason: 'pass ${k + 1}, bar ${q ~/ 3 + 1}');
      }
    }

    // Short 10-bar excerpt for robustness checks (applause, A=415 transposition, 3x tempo jump, leading rest).
    final shortStarts = [for (var i = 0; i <= 10; i++) i * 3.0];
    final shortNotes = [for (final n in notes) if (n.start < 30.0) n];
    Float32List renderShort(List<SoundingNote> srcNotes, double Function(double q) tAt, {int shift = 0, double tail = 0.6}) {
      final total = tAt(shortStarts.last) + tail;
      final out = Float32List((total * rate).ceil());
      final held = <(String, int), double>{};
      for (final n in srcNotes) {
        final origin = n.tied ? held[(n.partId, n.midi)] ?? n.start : n.start;
        held[(n.partId, n.midi)] = origin;
        final hz = 440 * math.pow(2, (n.midi + shift - 69) / 12), from = tAt(origin), end = tAt(n.end);
        for (var i = (tAt(n.start) * rate).round(); i < math.min(out.length, (end + 0.08) * rate); i++) {
          final t = i / rate;
          final level = (0.4 + 0.6 * math.exp(-2 * (t - from))) * (t > end ? math.exp(-30 * (t - end)) : 1);
          out[i] += 0.02 * level * (math.sin(2 * math.pi * hz * t) + math.sin(4 * math.pi * hz * t) / 2);
        }
      }
      return out;
    }

    // Leading & trailing broadband noise (applause) is rejected.
    {
      double tAt(double q) => q * 0.6;
      final music = renderShort(shortNotes, tAt);
      const pre = 4 * rate, post = 4 * rate;
      final rng = math.Random(7);
      final noisy = Float32List(pre + music.length + post);
      for (var i = 0; i < pre; i++) {
        noisy[i] = 0.25 * (rng.nextDouble() * 2 - 1);
      }
      noisy.setRange(pre, pre + music.length, music);
      for (var i = 0; i < post; i++) {
        noisy[pre + music.length + i] = 0.25 * (rng.nextDouble() * 2 - 1);
      }
      final got = AudioAlignment.anchors(audio: heardFrames(noisy, rate.toDouble()), notes: shortNotes, measureStarts: shortStarts, passes: const [ScorePass(0, 30)]);
      final m = SyncMap(measureStarts: shortStarts, defaultTempo: 100)..load(got);
      for (final q in shortStarts) {
        expect(m.secondsAtQuarter(q), closeTo(4.0 + tAt(q), 0.12), reason: 'applause q=$q');
      }
    }

    // Global transposition (-1 semitone / Baroque A=415 Hz).
    {
      double tAt(double q) => 1.0 + q * 0.6;
      final got = AudioAlignment.anchors(audio: heardFrames(renderShort(shortNotes, tAt, shift: -1), rate.toDouble()), notes: shortNotes, measureStarts: shortStarts, passes: const [ScorePass(0, 30)]);
      final m = SyncMap(measureStarts: shortStarts, defaultTempo: 100)..load(got);
      for (final q in shortStarts) {
        expect(m.secondsAtQuarter(q), closeTo(tAt(q), 0.12), reason: 'shift -1 q=$q');
      }
    }

    // Extreme 3x tempo contrast (50 -> 150 BPM) and a leading rest bar.
    {
      double tAt(double q) => q <= 15 ? 1.0 + q * 60 / 50 : 1.0 + 15 * 60 / 50 + (q - 15) * 60 / 150;
      final restNotes = [for (final n in shortNotes) if (n.start >= 3.0) n];
      final got = AudioAlignment.anchors(audio: heardFrames(renderShort(restNotes, tAt), rate.toDouble()), notes: restNotes, measureStarts: shortStarts, passes: const [ScorePass(0, 30)]);
      final m = SyncMap(measureStarts: shortStarts, defaultTempo: 100)..load(got);
      for (final q in shortStarts) {
        expect(m.secondsAtQuarter(q), closeTo(tAt(q), 0.12), reason: '3x+rest q=$q');
      }
    }
  });
}
