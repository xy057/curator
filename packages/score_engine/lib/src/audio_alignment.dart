import 'dart:math' as math;
import 'dart:typed_data';

import 'basic_pitch.dart';
import 'scroll_map.dart';
import 'sounding_notes.dart';
import 'sync_map.dart';

/// What Align hears of a recording: [BasicPitch]'s notes and onsets, [frameRate] frames a second,
/// frame `a` centred on second `a / frameRate`: for each, [values] numbers, how likely each of
/// the 88 keys is to be sounding (the mean of two of Basic Pitch's frames), then to be starting
/// (the most of the two), then the mean square of the samples.
///
/// A recording is heard a chunk at a time ([chunk], [chunkFrames] frames each), each on its own
/// from the samples about it ([sourceRange]), so the chunks can be heard in any order, at once.
/// They are resampled to Basic Pitch's rate and run as windows a whole number of frames apart,
/// each keeping its frames away from its edges (as the release keeps them, but without its
/// windows' drift of half a percent), so every frame is on one grid.
abstract final class AudioNotes {
  /// Frames a second (about 43.1): one for every two of Basic Pitch's.
  static const frameRate = BasicPitch.framesPerSecond / _pool;

  /// The numbers a frame has.
  static const values = 2 * BasicPitch.keys + 1;

  static const _pool = 2;

  /// Basic Pitch's windows in a chunk, the frames each keeps, and those left at its start (as
  /// many at its end).
  static const _windows = 10, _kept = 142, _trim = 15;

  /// The frames a chunk gives (about 16.5 seconds).
  static const chunkFrames = _windows * _kept ~/ _pool;

  /// From one window's start to the next, and all a chunk's windows span, in samples at Basic
  /// Pitch's rate.
  static const _step = _kept * BasicPitch.hop, _span = (_windows - 1) * _step + BasicPitch.windowLength;

  /// Where chunk [index]'s first window starts, in samples at Basic Pitch's rate from the
  /// recording's start. Basic Pitch's frame `g` is centred 1.5 hops before `g` hops in, so the
  /// pooled frames in `a` are centred on `a / frameRate`.
  static int _start(int index) => (index * _windows * _kept - _trim) * BasicPitch.hop - (_pool - 1) * BasicPitch.hop ~/ 2;

  /// How many chunks a recording [seconds] long takes.
  static int chunks(double seconds) => (seconds * frameRate).floor() ~/ chunkFrames + 1;

  /// The recording's frames (at [sampleRate]) chunk [index] is heard from: `from` up to `to`
  /// (either may be beyond the recording; what is is silence).
  static ({int from, int to}) sourceRange(int index, double sampleRate) {
    final ratio = sampleRate / BasicPitch.sampleRate, reach = _Resampler.reach(sampleRate);
    return (from: (_start(index) * ratio).floor() - reach, to: ((_start(index) + _span) * ratio).ceil() + reach);
  }

  /// Chunk [index]'s [chunkFrames] frames, [values] numbers each, heard by [model] from
  /// [samples] (mono, at [sampleRate]), the recording's from frame [from] on.
  static Float32List chunk(BasicPitch model, int index, Float32List samples, {required int from, required double sampleRate}) {
    const keys = BasicPitch.keys;
    final start = _start(index);
    final heard = _Resampler(sampleRate).run(samples, from, start, _span);
    final out = Float32List(chunkFrames * values);
    for (var w = 0; w < _windows; w++) {
      final frames = model.run(Float32List.sublistView(heard, w * _step, w * _step + BasicPitch.windowLength));
      for (var t = 0; t < _kept; t++) {
        final to = (w * _kept + t) ~/ _pool * values, at = (t + _trim) * keys;
        for (var k = 0; k < keys; k++) {
          out[to + k] += frames.notes[at + k] / _pool;
          out[to + keys + k] = math.max(out[to + keys + k], frames.onsets[at + k]);
        }
      }
    }
    // The mean square of the samples a frame spans.
    const width = _pool * BasicPitch.hop;
    for (var a = 0; a < chunkFrames; a++) {
      final centre = (index * chunkFrames + a) * width - start;
      var sum = 0.0;
      for (var i = centre - width ~/ 2; i < centre + width ~/ 2; i++) {
        sum += heard[i] * heard[i];
      }
      out[a * values + values - 1] = sum / width;
    }
    return out;
  }
}

/// A recording resampled to Basic Pitch's rate: each sample a windowed sinc's sum of those about
/// it (Kaiser, 16 zero crossings either side; below the lower rate's Nyquist frequency, less 5 %).
final class _Resampler {
  _Resampler(double sampleRate)
      : _ratio = sampleRate / BasicPitch.sampleRate,
        _cutoff = 0.95 * math.min(1.0, BasicPitch.sampleRate / sampleRate) {
    _half = _zeros / _cutoff;
    // The kernel from 0 to [_half] source samples, [_resolution] values a sample.
    _table = Float64List((_half * _resolution).ceil() + 2);
    final norm = _bessel(_beta);
    for (var i = 0; i < _table.length; i++) {
      final d = i / _resolution, r = d / _half;
      if (r >= 1) continue;
      final x = math.pi * _cutoff * d;
      _table[i] = _cutoff * (x == 0 ? 1 : math.sin(x) / x) * _bessel(_beta * math.sqrt(1 - r * r)) / norm;
    }
  }

  static const _zeros = 16, _beta = 8.6, _resolution = 512;

  /// The recording's samples (at [sampleRate]) either side of one that its resampling reads.
  static int reach(double sampleRate) => (_zeros / (0.95 * math.min(1.0, BasicPitch.sampleRate / sampleRate))).ceil() + 1;

  final double _ratio, _cutoff;
  late final double _half;
  late final Float64List _table;

  /// [length] samples at Basic Pitch's rate from its sample [start] on, from [samples], the
  /// recording's from frame [from] on (silence where they don't reach).
  Float32List run(Float32List samples, int from, int start, int length) {
    final out = Float32List(length);
    if (_ratio == 1) {
      for (var i = 0; i < length; i++) {
        final k = start + i - from;
        if (k >= 0 && k < samples.length) out[i] = samples[k];
      }
      return out;
    }
    for (var i = 0; i < length; i++) {
      final p = (start + i) * _ratio - from; // in [samples]
      final lo = math.max(0, (p - _half).ceil()), hi = math.min(samples.length - 1, (p + _half).floor());
      var sum = 0.0;
      for (var k = lo; k <= hi; k++) {
        final d = (p - k).abs() * _resolution, j = d.floor(), f = d - j;
        sum += samples[k] * (_table[j] + f * (_table[j + 1] - _table[j]));
      }
      out[i] = sum;
    }
    return out;
  }

  /// The modified Bessel function of the first kind, order 0.
  static double _bessel(double x) {
    var sum = 1.0, term = 1.0;
    for (var k = 1; k < 50; k++) {
      term *= (x / (2 * k)) * (x / (2 * k));
      sum += term;
      if (term < 1e-12 * sum) break;
    }
    return sum;
  }
}

/// Lines a recording up with the score (Align, the Audio tab): the score's notes are laid out
/// as played ([passes], the repeats taken) and made into what [AudioNotes] would hear of them,
/// both are matched frame by frame by multiscale dynamic time warping, refined at note-attack
/// barlines, and fitted into a [SyncMap]'s anchors: one at a bar where the tempo changes, a warp
/// where a pass ends, one at the end.
abstract final class AudioAlignment {
  /// The anchors for [audio] ([AudioNotes]' frames) against [notes], in a score of
  /// [measureStarts] (the end of the last bar included) played as [passes]. Bars whose times a
  /// straight line through their neighbours' puts within [tolerance] seconds get none. Empty when
  /// the recording is silent or the score has no notes.
  static List<SyncAnchor> anchors({
    required Float32List audio,
    required List<SoundingNote> notes,
    required List<double> measureStarts,
    required List<ScorePass> passes,
    double tolerance = 0.03,
  }) {
    const v = AudioNotes.values, keys = BasicPitch.keys, frameRate = AudioNotes.frameRate;
    final frames = audio.length ~/ v;
    final played = passes.fold(0.0, (sum, p) => sum + p.end - p.start);
    if (frames < 8 || played <= 0 || notes.isEmpty) return const [];

    // Musical-activity boundary detection: separate silence and broadband noise (applause)
    // from pitched music, while keeping quiet ppp passages (-60 dB).
    final bounds = _activeBounds(audio, frames);
    if (bounds == null) return const [];
    final (:first, :last) = bounds;
    final heard = last - first + 1;
    if (heard < 8) return const [];

    var sounding = Float32List(heard * keys), starting = Float32List(heard * keys);
    for (var f = 0; f < heard; f++) {
      final at = (first + f) * v;
      sounding.setRange(f * keys, (f + 1) * keys, audio, at);
      starting.setRange(f * keys, (f + 1) * keys, audio, at + keys);
    }

    // Leading / trailing rests in the score: trim before pass 0's first note and after the
    // last pass's final note so rests aren't pinned to the first/last sound.
    final (leadTrim, trailTrim) = _scoreRestTrim(notes, passes);
    final activePlayed = played - leadTrim - trailTrim;
    if (activePlayed <= 1e-6) return const [];

    final perFrame = activePlayed / heard;
    final score = _scoreFrames(notes, passes, perFrame, heard, leadTrim: leadTrim);
    final scoreUnit = _unit(score.sounding, heard);
    final scoreOnsets = _onsets(_compressed(score.onsets, heard), heard);

    // Detect global pitch shift / tuning offset (e.g. Baroque A=415 Hz = -1 st) in [-6, +6],
    // reusing the computed audio feature vectors so large recordings aren't processed twice.
    final aligned = _alignPitch(sounding, starting, heard, scoreUnit, scoreOnsets, score.sounding);
    sounding = aligned.sounding;
    starting = aligned.starting;

    final path = _Warping.path(
      scoreUnit,
      aligned.audioUnit,
      heard,
      heard,
      onsets: (scoreOnsets, aligned.audioOnsets),
      minSkip: (0.8 * frameRate).round(),
    );

    // When each active score frame sounds, smoothed gently (±3 frames ≈ ±70 ms) to remove
    // quantization jitter without smearing tempo corners or fermatas.
    final sum = Float64List(heard), count = Int32List(heard);
    for (var k = 0; k < path.length; k += 2) {
      sum[path[k]] += path[k + 1];
      count[path[k]]++;
    }
    final raw = Float64List(heard);
    for (var i = 0; i < heard; i++) {
      raw[i] = count[i] > 0 ? sum[i] / count[i] : (i > 0 ? raw[i - 1] : 0.0);
    }
    final reach = math.max(1, (frameRate / 10).round());
    final times = Float64List(heard);
    for (var i = 0; i < heard; i++) {
      final r = math.min(reach, math.min(i, heard - 1 - i));
      var s = 0.0, wSum = 0.0;
      for (var k = i - r; k <= i + r; k++) {
        final w = (r + 1 - (k - i).abs()).toDouble();
        s += w * raw[k];
        wSum += w;
      }
      times[i] = (first + s / wSum) / frameRate;
    }

    final openReach = math.min(8.0, activePlayed);
    final openAt0 = times[0];
    final openI = (openReach / perFrame).clamp(0.0, heard - 1.0);
    final openDt = times[openI.floor()] + (openI - openI.floor()) * (times[math.min(heard - 1, openI.floor() + 1)] - times[openI.floor()]) - openAt0;
    final openRate = openReach > 0 && openDt > 0.05 ? openReach / openDt : 100 / 60;

    final closeReach = math.min(8.0, activePlayed);
    final closeAtEnd = times[heard - 1];
    final closeI = ((activePlayed - closeReach) / perFrame).clamp(0.0, heard - 1.0);
    final closeDt = closeAtEnd - (times[closeI.floor()] + (closeI - closeI.floor()) * (times[math.min(heard - 1, closeI.floor() + 1)] - times[closeI.floor()]));
    final closeRate = closeReach > 0 && closeDt > 0.05 ? closeReach / closeDt : 100 / 60;

    double secondsAt(double performed) {
      if (performed <= leadTrim) {
        return math.max(0.0, openAt0 - (leadTrim - performed) / openRate);
      }
      if (performed >= played - trailTrim) {
        return closeAtEnd + (performed - (played - trailTrim)) / closeRate;
      }
      final i = ((performed - leadTrim) / perFrame).clamp(0.0, heard - 1.0);
      final lo = i.floor(), hi = math.min(heard - 1, lo + 1);
      return times[lo] + (i - lo) * (times[hi] - times[lo]);
    }

    // Build per-barline points and map non-tied note attack keys (already in score-key space,
    // since [sounding] and [starting] have been shifted by -shift above).
    final attackMap = _barlineAttacks(notes);
    final points = <_Point>[];
    var offset = 0.0;
    for (final (k, pass) in passes.indexed) {
      for (final start in measureStarts) {
        if (start < pass.start - 1e-9 || start >= pass.end - 1e-9 || (k > 0 && start <= pass.start + 1e-9)) continue;
        final p = offset + start - pass.start;
        final attackKeys = _attackKeys(attackMap, start);
        points.add(_Point(p, SyncAnchor(start, secondsAt(p)), hasAttack: attackKeys.isNotEmpty, attackKeys: attackKeys));
      }
      offset += pass.end - pass.start;
      final next = k + 1 < passes.length ? passes[k + 1].start : null;
      final seconds = secondsAt(offset);
      final attackKeys = next != null ? _attackKeys(attackMap, next) : const <int>[];
      points.add(_Point(offset, SyncAnchor(pass.end, seconds, jumpTo: next), keep: true, hasAttack: attackKeys.isNotEmpty, attackKeys: attackKeys));
    }
    points.first.keep = true;

    // Pitch-aware sub-frame barline refinement against Basic Pitch onsets & note rises.
    _refineBarlines(points, sounding, starting, first, heard, frameRate);

    // Top-down Douglas-Peucker breakpoint selection + tridiagonal weighted least-squares
    // refitting within each pass.
    final kept = _fitPasses(points, tolerance);

    // Strictly later each time, as a sync map keeps them.
    final out = <SyncAnchor>[];
    for (final p in kept) {
      final a = p.anchor;
      out.add(out.isEmpty || a.seconds > out.last.seconds + 0.01 ? a : a.at(out.last.seconds + 0.01));
    }
    return out;
  }

  /// Active musical bounds `[first, last]` in [audio], rejecting silence and broadband noise
  /// (applause) via smoothed Basic Pitch peak-to-mean tonality while keeping quiet ppp openings.
  static ({int first, int last})? _activeBounds(Float32List audio, int frames) {
    const v = AudioNotes.values, keys = BasicPitch.keys, frameRate = AudioNotes.frameRate;
    final loudness = Float64List(frames);
    final maxNote = Float64List(frames);
    final meanNote = Float64List(frames);
    for (var f = 0; f < frames; f++) {
      final at = f * v;
      loudness[f] = audio[at + v - 1];
      var m = 0.0, sum = 0.0;
      for (var k = 0; k < keys; k++) {
        final val = audio[at + k];
        if (val > m) m = val;
        sum += val;
      }
      maxNote[f] = m;
      meanNote[f] = sum / keys;
    }
    final loud = _percentile(loudness, 0.95);
    if (loud <= 0) return null;

    final smoothHalf = math.max(1, (0.075 * frameRate).round());
    final smoothMax = Float64List(frames);
    final smoothMean = Float64List(frames);
    for (var f = 0; f < frames; f++) {
      final a = math.max(0, f - smoothHalf), b = math.min(frames - 1, f + smoothHalf);
      var sMax = 0.0, sMean = 0.0;
      for (var k = a; k <= b; k++) {
        sMax += maxNote[k];
        sMean += meanNote[k];
      }
      final n = b - a + 1;
      smoothMax[f] = sMax / n;
      smoothMean[f] = sMean / n;
    }

    bool isMusical(int f) =>
        loudness[f] >= loud * 1e-8 && smoothMax[f] >= 0.35 && (smoothMax[f] - 2.5 * smoothMean[f]) >= 0.12;
    final win = math.max(2, (0.25 * frameRate).round());
    // Forward window at start and backward window at end avoid pulling bounds inward.
    bool sustainedFrom(int f) {
      final b = math.min(frames - 1, f + win);
      var hits = 0;
      for (var k = f; k <= b; k++) {
        if (isMusical(k)) hits++;
      }
      return hits * 10 >= (b - f + 1) * 7;
    }

    bool sustainedTo(int f) {
      final a = math.max(0, f - win);
      var hits = 0;
      for (var k = a; k <= f; k++) {
        if (isMusical(k)) hits++;
      }
      return hits * 10 >= (f - a + 1) * 7;
    }

    var first = 0, last = frames - 1;
    while (first <= last && !sustainedFrom(first)) {
      first++;
    }
    while (last >= first && !sustainedTo(last)) {
      last--;
    }
    while (first <= last && !isMusical(first)) {
      first++;
    }
    while (last >= first && !isMusical(last)) {
      last--;
    }
    if (first > last) {
      // Fallback to -50 dB energy gate if pitched activations are unusually low.
      first = 0;
      last = frames - 1;
      while (first < last && loudness[first] < loud * 1e-5) {
        first++;
      }
      while (last > first && loudness[last] < loud * 1e-5) {
        last--;
      }
      if (loudness[first] < loud * 1e-5 && loudness[last] < loud * 1e-5) return null;
    }

    final pad = (0.025 * frameRate).round();
    first = math.max(0, first - pad);
    while (first < last && loudness[first] < loud * 1e-8) {
      first++;
    }
    while (last > first && loudness[last] < loud * 1e-5) {
      last--;
    }
    return (first: first, last: last);
  }

  /// Leading rest in pass 0 and trailing rest in the last pass, in score quarters.
  static (double lead, double trail) _scoreRestTrim(List<SoundingNote> notes, List<ScorePass> passes) {
    final firstPass = passes.first, lastPass = passes.last;
    var firstStart = firstPass.end;
    for (final n in notes) {
      final s = math.max(n.start, firstPass.start), e = math.min(n.end, firstPass.end);
      if (e > s && s < firstStart) firstStart = s;
    }
    var lastEnd = lastPass.start;
    for (final n in notes) {
      final s = math.max(n.start, lastPass.start), e = math.min(n.end, lastPass.end);
      if (e > s && e > lastEnd) lastEnd = e;
    }
    final lead = math.max(0.0, firstStart - firstPass.start);
    final trail = math.max(0.0, lastPass.end - lastEnd);
    return (lead, trail);
  }

  /// Detects a global semitone shift in `[-6, +6]` (e.g. Baroque A=415 = -1 st) by key
  /// histogram correlation confirmed by coarse DTW cost reduction, returning the audio features
  /// aligned into score-key space along with their unit/onset representations.
  static ({Float32List sounding, Float32List starting, Float32List audioUnit, Float32List audioOnsets}) _alignPitch(
    Float32List audioSounding,
    Float32List audioStarting,
    int frames,
    Float32List scoreUnit,
    Float32List scoreOnsets,
    Float32List scoreRaw,
  ) {
    const keys = BasicPitch.keys;
    final aHist = Float64List(keys), sHist = Float64List(keys);
    for (var f = 0; f < frames; f++) {
      for (var k = 0; k < keys; k++) {
        aHist[k] += audioSounding[f * keys + k];
        sHist[k] += scoreRaw[f * keys + k];
      }
    }
    double norm(Float64List h) {
      var s = 0.0;
      for (final x in h) {
        s += x * x;
      }
      s = math.sqrt(s);
      if (s > 0) {
        for (var i = 0; i < h.length; i++) {
          h[i] /= s;
        }
      }
      return s;
    }

    final audioUnit = _unit(audioSounding, frames);
    final audioOnsets = _onsets(audioStarting, frames);
    if (norm(aHist) == 0 || norm(sHist) == 0) {
      return (sounding: audioSounding, starting: audioStarting, audioUnit: audioUnit, audioOnsets: audioOnsets);
    }

    double simAt(int s) {
      var dot = 0.0;
      for (var k = 0; k < keys; k++) {
        final ak = k + s;
        if (ak >= 0 && ak < keys) dot += aHist[ak] * sHist[k];
      }
      return dot;
    }

    final sim0 = simAt(0);
    var bestS = 0, bestSim = sim0;
    for (var s = -6; s <= 6; s++) {
      if (s == 0) continue;
      final sim = simAt(s);
      if (sim > bestSim) {
        bestSim = sim;
        bestS = s;
      }
    }
    if (bestS == 0 || bestSim <= sim0 * 1.15 || bestSim <= 0.35) {
      return (sounding: audioSounding, starting: audioStarting, audioUnit: audioUnit, audioOnsets: audioOnsets);
    }

    final c0 = _Warping.coarseCost(scoreUnit, audioUnit, frames, frames, onsets: (scoreOnsets, audioOnsets));
    final shiftedSounding = _shiftKeys(audioSounding, frames, -bestS);
    final shiftedStarting = _shiftKeys(audioStarting, frames, -bestS);
    final shiftedUnit = _unit(shiftedSounding, frames);
    final shiftedOnsets = _onsets(shiftedStarting, frames);
    final cS = _Warping.coarseCost(scoreUnit, shiftedUnit, frames, frames, onsets: (scoreOnsets, shiftedOnsets));
    if (cS < c0 * 0.90) {
      return (sounding: shiftedSounding, starting: shiftedStarting, audioUnit: shiftedUnit, audioOnsets: shiftedOnsets);
    }
    return (sounding: audioSounding, starting: audioStarting, audioUnit: audioUnit, audioOnsets: audioOnsets);
  }

  /// Shifts every frame's 88 keys by [delta] semitones (key `k` gets key `k - delta`).
  static Float32List _shiftKeys(Float32List values, int frames, int delta) {
    if (delta == 0) return values;
    const keys = BasicPitch.keys;
    final out = Float32List(values.length);
    for (var f = 0; f < frames; f++) {
      final base = f * keys;
      for (var k = 0; k < keys; k++) {
        final src = k - delta;
        if (src >= 0 && src < keys) out[base + k] = values[base + src];
      }
    }
    return out;
  }

  /// Maps each barline start quarter (quantized to 1e-4 q) to its non-tied MIDI keys.
  static Map<int, Set<int>> _barlineAttacks(List<SoundingNote> notes) {
    final map = <int, Set<int>>{};
    for (final n in notes) {
      if (n.tied) continue;
      final key = n.midi - BasicPitch.lowestKey;
      if (key < 0 || key >= BasicPitch.keys) continue;
      map.putIfAbsent((n.start * 1e4).round(), () => {}).add(key);
    }
    return map;
  }

  static List<int> _attackKeys(Map<int, Set<int>> map, double quarter) {
    final raw = map[(quarter * 1e4).round()];
    if (raw == null || raw.isEmpty) return const [];
    return raw.toList(growable: false);
  }

  /// Refines each non-final note-attack barline within ±45 ms using matched Basic Pitch
  /// onset prominence and parabolic sub-frame interpolation.
  static void _refineBarlines(
    List<_Point> points,
    Float32List sounding,
    Float32List starting,
    int first,
    int heard,
    double frameRate,
  ) {
    const keys = BasicPitch.keys;
    final maxStep = (0.045 * frameRate).round();
    const minGap = 0.015;
    for (var i = 0; i < points.length - 1; i++) {
      final p = points[i];
      if (!p.hasAttack || p.attackKeys.isEmpty) continue;
      final tDtw = p.anchor.seconds;
      final loSec = i > 0 ? math.max(tDtw - 0.045, (points[i - 1].anchor.seconds + tDtw) * 0.5 + minGap) : math.max(0.0, tDtw - 0.045);
      final hiSec = math.min(tDtw + 0.045, (tDtw + points[i + 1].anchor.seconds) * 0.5 - minGap);
      if (hiSec <= loSec) continue;
      final fCenter = (tDtw * frameRate - first).round().clamp(0, heard - 1);
      final fLo = math.max(0, math.max(fCenter - maxStep, (loSec * frameRate - first).ceil()));
      final fHi = math.min(heard - 1, math.min(fCenter + maxStep, (hiSec * frameRate - first).floor()));
      if (fLo > fHi) continue;

      double salienceAt(int f) {
        var sum = 0.0, best = 0.0;
        for (final k in p.attackKeys) {
          final onset = starting[f * keys + k];
          final rise = f > 0 ? math.max(0.0, sounding[f * keys + k] - sounding[(f - 1) * keys + k]) : sounding[f * keys + k];
          final v = onset + 0.15 * rise;
          sum += v;
          if (v > best) best = v;
        }
        return 0.5 * best + 0.5 * (sum / p.attackKeys.length);
      }

      var bestF = fCenter;
      var bestScore = -1.0;
      var bestSalience = 0.0;
      var salSum = 0.0;
      final salCenter = salienceAt(fCenter);
      for (var f = fLo; f <= fHi; f++) {
        final sal = salienceAt(f);
        salSum += sal;
        final dt = (first + f) / frameRate - tDtw;
        final prior = math.exp(-0.5 * (dt / 0.025) * (dt / 0.025));
        final score = sal * prior;
        if (score > bestScore) {
          bestScore = score;
          bestF = f;
          bestSalience = sal;
        }
      }

      final salMean = salSum / (fHi - fLo + 1);
      if (bestSalience < 0.12 || bestSalience <= salMean * 1.10) continue;
      if (bestF != fCenter && bestSalience <= salCenter * 1.05 && (bestF - fCenter).abs() > 1) continue;

      var frac = 0.0;
      if (bestF > fLo && bestF < fHi) {
        final sL = salienceAt(bestF - 1), sM = bestSalience, sR = salienceAt(bestF + 1);
        if (sM >= sL && sM >= sR) {
          final denom = sL - 2 * sM + sR;
          if (denom < -1e-9) frac = (0.5 * (sL - sR) / denom).clamp(-0.5, 0.5);
        }
      }
      final refined = ((first + bestF + frac) / frameRate).clamp(loSec, hiSec);
      p.anchor = p.anchor.at(refined);
    }
  }

  /// Selects breakpoints via top-down Douglas-Peucker within each pass (between forced [keep]
  /// anchors) and refits their times via tridiagonal weighted least squares.
  static List<_Point> _fitPasses(List<_Point> points, double tolerance) {
    final kept = <_Point>[points.first];
    var start = 0;
    while (start < points.length - 1) {
      var end = start + 1;
      while (end < points.length - 1 && !points[end].keep) {
        end++;
      }
      final indices = <int>{start, end};
      void split(int a, int b) {
        if (b - a <= 1) return;
        final pa = points[a].performed, pb = points[b].performed;
        final ta = points[a].anchor.seconds, tb = points[b].anchor.seconds;
        var worst = -1, worstErr = 0.0;
        for (var m = a + 1; m < b; m++) {
          final tLin = ta + (points[m].performed - pa) / (pb - pa) * (tb - ta);
          final err = (tLin - points[m].anchor.seconds).abs();
          if (err > worstErr) {
            worstErr = err;
            worst = m;
          }
        }
        if (worst >= 0 && worstErr > tolerance) {
          indices.add(worst);
          split(a, worst);
          split(worst, b);
        }
      }

      split(start, end);
      final sorted = indices.toList()..sort();
      final fixStart = start > 0;
      final fixEnd = end == points.length - 1;
      _refitPass(points, sorted, fixStart: fixStart, fixEnd: fixEnd);
      for (var k = 1; k < sorted.length; k++) {
        kept.add(points[sorted[k]]);
      }
      start = end;
    }
    return kept;
  }

  /// Solves the tridiagonal weighted least-squares normal equations for the piecewise-linear
  /// anchor times at [idx] within one pass. Fixed endpoints ([fixStart]/[fixEnd]) stay anchored
  /// so shared repeat boundaries aren't overwritten by later passes. Falls back if monotonicity
  /// would be broken.
  static void _refitPass(List<_Point> points, List<int> idx, {required bool fixStart, required bool fixEnd}) {
    final n = idx.length;
    if (n < 2) return;
    final k0 = fixStart ? 1 : 0;
    final k1 = fixEnd ? n - 2 : n - 1;
    final m = k1 - k0 + 1;
    if (m <= 0) return;

    final d = Float64List(m), u = Float64List(math.max(0, m - 1)), l = Float64List(math.max(0, m - 1)), b = Float64List(m);
    for (var j = 0; j < m; j++) {
      d[j] = 1e-6;
      b[j] = 1e-6 * points[idx[k0 + j]].anchor.seconds;
    }

    final tStart = points[idx.first].anchor.seconds;
    final tEnd = points[idx.last].anchor.seconds;
    for (var seg = 0; seg < n - 1; seg++) {
      final a = idx[seg], z = idx[seg + 1];
      final pa = points[a].performed, span = points[z].performed - pa;
      if (span <= 1e-9) continue;
      final u0 = seg - k0, u1 = seg + 1 - k0;
      for (var r = a; r <= z; r++) {
        if (r == z && seg < n - 2) continue; // avoid double-counting interior knots
        final w = points[r].hasAttack ? 1.0 : 0.25;
        final frac = ((points[r].performed - pa) / span).clamp(0.0, 1.0);
        final c0 = 1.0 - frac, c1 = frac;
        var rhs = points[r].anchor.seconds;
        if (u0 < 0) rhs -= c0 * tStart;
        if (u1 >= m) rhs -= c1 * tEnd;
        if (u0 >= 0 && u0 < m) {
          d[u0] += w * c0 * c0;
          b[u0] += w * c0 * rhs;
        }
        if (u1 >= 0 && u1 < m) {
          d[u1] += w * c1 * c1;
          b[u1] += w * c1 * rhs;
        }
        if (u0 >= 0 && u1 < m) {
          u[u0] += w * c0 * c1;
          l[u0] += w * c0 * c1;
        }
      }
    }

    // Thomas algorithm for symmetric positive-definite tridiagonal system.
    for (var k = 1; k < m; k++) {
      final factor = l[k - 1] / d[k - 1];
      d[k] -= factor * u[k - 1];
      b[k] -= factor * b[k - 1];
    }
    final solved = Float64List(m);
    solved[m - 1] = b[m - 1] / d[m - 1];
    for (var k = m - 2; k >= 0; k--) {
      solved[k] = (b[k] - u[k] * solved[k + 1]) / d[k];
    }

    // Verify finiteness, bounds, and strict monotonicity before applying.
    if (!solved[0].isFinite) return;
    if (!fixStart && solved[0] < 0) solved[0] = 0;
    if (fixStart && solved[0] <= tStart + 0.015) return;
    for (var k = 1; k < m; k++) {
      if (!solved[k].isFinite || solved[k] <= solved[k - 1] + 0.015) return;
    }
    if (fixEnd && tEnd <= solved[m - 1] + 0.015) return;
    for (var k = 0; k < m; k++) {
      points[idx[k0 + k]].anchor = points[idx[k0 + k]].anchor.at(solved[k]);
    }
  }

  /// At each of [frames] score frames, [perFrame] played quarters apart (starting after
  /// [leadTrim]): fractional key overlap (`sounding`), and linearly split note starts (`onsets`,
  /// a tie's carrying on not one). Notes beyond the piano's keys are left out.
  static ({Float32List sounding, Float32List onsets}) _scoreFrames(
    List<SoundingNote> notes,
    List<ScorePass> passes,
    double perFrame,
    int frames, {
    double leadTrim = 0,
  }) {
    const keys = BasicPitch.keys;
    final sounding = Float32List(frames * keys), onsets = Float32List(frames * keys);
    var offset = 0.0;
    for (final pass in passes) {
      for (final n in notes) {
        final key = n.midi - BasicPitch.lowestKey;
        final start = math.max(n.start, pass.start), end = math.min(n.end, pass.end);
        if (key < 0 || key >= keys || end <= start) continue;
        final p0 = (offset + start - pass.start - leadTrim) / perFrame;
        final p1 = (offset + end - pass.start - leadTrim) / perFrame;
        if (p1 <= -0.5 || p0 >= frames - 0.5) continue;
        final f0 = math.max(0, (p0 - 0.5).floor()), f1 = math.min(frames - 1, (p1 + 0.5).floor());
        for (var f = f0; f <= f1; f++) {
          final overlap = math.min(f + 0.5, p1) - math.max(f - 0.5, p0);
          if (overlap > 0) sounding[f * keys + key] += overlap;
        }
        if (!n.tied && start == n.start && p0 >= -0.5 && p0 < frames - 0.5) {
          final lo = p0.floor(), frac = p0 - lo;
          if (lo >= 0 && lo < frames) onsets[lo * keys + key] += 1 - frac;
          if (lo + 1 >= 0 && lo + 1 < frames) onsets[(lo + 1) * keys + key] += frac;
        }
      }
      offset += pass.end - pass.start;
    }
    return (sounding: sounding, onsets: onsets);
  }

  /// [values]' [frames] frames log-compressed against its loud frames: 1 + 100 × the share of
  /// a loud frame's total, as a log.
  static Float32List _compressed(Float32List values, int frames) {
    const keys = BasicPitch.keys;
    final totals = Float64List(frames);
    for (var f = 0; f < frames; f++) {
      for (var k = 0; k < keys; k++) {
        totals[f] += values[f * keys + k];
      }
    }
    final loud = math.max(1e-12, _percentile(totals, 0.95));
    final out = Float32List(values.length);
    final scale = 100.0 / loud;
    for (var i = 0; i < values.length; i++) {
      out[i] = math.log(1 + scale * values[i]);
    }
    return out;
  }

  /// [values]' frames as unit vectors; a silent frame is every key alike.
  static Float32List _unit(Float32List values, int frames) {
    const keys = BasicPitch.keys;
    final out = Float32List.fromList(values);
    for (var f = 0; f < frames; f++) {
      var norm = 0.0;
      for (var k = 0; k < keys; k++) {
        norm += out[f * keys + k] * out[f * keys + k];
      }
      norm = math.sqrt(norm);
      for (var k = 0; k < keys; k++) {
        out[f * keys + k] = norm < 1e-3 ? 1 / math.sqrt(keys) : out[f * keys + k] / norm;
      }
    }
    return out;
  }

  /// Onset features from [onsets]: zero-phase triangular smoothing over ±6 frames (~±140 ms)
  /// via two fast boxcar passes, scaled by the largest within 1.5 s either side, never by less
  /// than a fifth of a loud frame.
  static Float32List _onsets(Float32List onsets, int frames) {
    const keys = BasicPitch.keys, half = 3;
    final box = Float32List(frames * keys);
    final col = Float64List(frames + 1);
    for (var k = 0; k < keys; k++) {
      for (var f = 0; f < frames; f++) {
        col[f + 1] = col[f] + onsets[f * keys + k];
      }
      for (var f = 0; f < frames; f++) {
        final a = math.max(0, f - half), b = math.min(frames - 1, f + half);
        box[f * keys + k] = (col[b + 1] - col[a]) / (2 * half + 1);
      }
    }
    final held = Float32List(frames * keys);
    for (var k = 0; k < keys; k++) {
      for (var f = 0; f < frames; f++) {
        col[f + 1] = col[f] + box[f * keys + k];
      }
      for (var f = 0; f < frames; f++) {
        final a = math.max(0, f - half), b = math.min(frames - 1, f + half);
        held[f * keys + k] = (col[b + 1] - col[a]) / (2 * half + 1);
      }
    }
    final norms = Float64List(frames);
    for (var f = 0; f < frames; f++) {
      var norm = 0.0;
      for (var k = 0; k < keys; k++) {
        final v = held[f * keys + k];
        norm += v * v;
      }
      norms[f] = math.sqrt(norm);
    }
    final floor = math.max(1e-6, 0.2 * _percentile(norms, 0.95));
    final reach = (1.5 * AudioNotes.frameRate).round();
    for (var f = 0; f < frames; f++) {
      var most = floor;
      for (var g = math.max(0, f - reach); g <= math.min(frames - 1, f + reach); g++) {
        most = math.max(most, norms[g]);
      }
      for (var k = 0; k < keys; k++) {
        held[f * keys + k] /= most;
      }
    }
    return held;
  }

  static double _percentile(Float64List values, double p) {
    final sorted = Float64List.fromList(values)..sort();
    return sorted[((sorted.length - 1) * p).round()];
  }
}

class _Point {
  _Point(this.performed, this.anchor, {this.keep = false, this.hasAttack = false, this.attackKeys = const []});

  /// Played quarters from the start.
  final double performed;
  SyncAnchor anchor;
  bool keep;
  final bool hasAttack;
  final List<int> attackKeys;
}

/// Dynamic time warping of two feature sequences, solved coarse to fine (multiscale DTW): a full
/// table at a frame rate low enough to afford, then at each finer one only a band around the
/// path the coarser found.
abstract final class _Warping {
  static const _factor = 4, _coarsest = 2000, _radius = 24, _keys = BasicPitch.keys, _skipCost = 1.45;

  /// Average per-step cost at the coarsest scale, used to confirm global pitch transposition.
  static double coarseCost(Float32List x, Float32List y, int n, int m, {(Float32List, Float32List)? onsets}) {
    while (math.max(n, m) > _coarsest && math.min(n, m) >= 2 * _factor) {
      x = _pooled(x, n);
      y = _pooled(y, m);
      n = (n + _factor - 1) ~/ _factor;
      m = (m + _factor - 1) ~/ _factor;
      onsets = onsets == null ? null : (_strongest(onsets.$1, n * _factor), _strongest(onsets.$2, m * _factor));
    }
    final lo = Int32List(n), hi = Int32List(n)..fillRange(0, n, m - 1);
    final res = _solveBanded(x, y, n, m, lo, hi, onsets, minSkip: 0);
    return res.cost / math.max(1, n + m);
  }

  /// The path from row `0` to row `n - 1` pairing [x]'s [n] frames with [y]'s [m] (unit
  /// vectors, a value a key each), as `(i, j)` pairs in order. When [minSkip] > 0, allows
  /// soft-skipping at least [minSkip] mismatched leading audio frames at [_skipCost] each.
  static Int32List path(
    Float32List x,
    Float32List y,
    int n,
    int m, {
    (Float32List, Float32List)? onsets,
    int minSkip = 0,
  }) {
    if (math.max(n, m) <= _coarsest || math.min(n, m) < 2 * _factor) {
      return _solveBanded(x, y, n, m, Int32List(n), Int32List(n)..fillRange(0, n, m - 1), onsets, minSkip: minSkip).path;
    }
    final cn = (n + _factor - 1) ~/ _factor, cm = (m + _factor - 1) ~/ _factor;
    final coarse = path(
      _pooled(x, n),
      _pooled(y, m),
      cn,
      cm,
      onsets: onsets == null ? null : (_strongest(onsets.$1, n), _strongest(onsets.$2, m)),
      minSkip: (minSkip + _factor - 1) ~/ _factor,
    );
    final lo = Int32List(n)..fillRange(0, n, m), hi = Int32List(n)..fillRange(0, n, -1);
    for (var k = 0; k < coarse.length; k += 2) {
      final i = coarse[k], j = coarse[k + 1];
      for (var a = i * _factor; a < math.min(n, (i + 1) * _factor); a++) {
        lo[a] = math.min(lo[a], j * _factor);
        hi[a] = math.max(hi[a], math.min(m - 1, (j + 1) * _factor - 1));
      }
    }
    final wideLo = Int32List(n), wideHi = Int32List(n);
    for (var i = 0; i < n; i++) {
      var l = m, h = -1;
      for (var a = math.max(0, i - _radius); a <= math.min(n - 1, i + _radius); a++) {
        l = math.min(l, lo[a]);
        h = math.max(h, hi[a]);
      }
      wideLo[i] = math.max(0, l - _radius);
      wideHi[i] = math.min(m - 1, h + _radius);
    }
    if (minSkip <= 0) wideLo[0] = 0;
    wideHi[n - 1] = m - 1;
    // Allow fine level to refine around coarse open-begin start (or 0 if coarse started at 0).
    final fineMinSkip = coarse[1] == 0 ? 0 : math.max(0, wideLo[0]);
    return _solveBanded(x, y, n, m, wideLo, wideHi, onsets, minSkip: coarse[1] == 0 ? 0 : math.max(1, fineMinSkip), freeStartInBand: coarse[1] > 0).path;
  }

  /// [frames] frames averaged [_factor] at a time and made unit vectors again.
  static Float32List _pooled(Float32List f, int frames) {
    final count = (frames + _factor - 1) ~/ _factor;
    final out = Float32List(count * _keys);
    for (var i = 0; i < frames; i++) {
      for (var c = 0; c < _keys; c++) {
        out[i ~/ _factor * _keys + c] += f[i * _keys + c];
      }
    }
    for (var i = 0; i < count; i++) {
      var norm = 0.0;
      for (var c = 0; c < _keys; c++) {
        norm += out[i * _keys + c] * out[i * _keys + c];
      }
      norm = math.sqrt(norm);
      for (var c = 0; c < _keys; c++) {
        out[i * _keys + c] = norm < 1e-9 ? 1 / math.sqrt(_keys) : out[i * _keys + c] / norm;
      }
    }
    return out;
  }

  /// [frames] frames of onsets, the strongest of each key in every [_factor].
  static Float32List _strongest(Float32List f, int frames) {
    final limit = f.length ~/ _keys;
    final count = (frames + _factor - 1) ~/ _factor;
    final out = Float32List(count * _keys);
    for (var i = 0; i < limit; i++) {
      for (var c = 0; c < _keys; c++) {
        final k = i ~/ _factor * _keys + c;
        if (k < out.length) out[k] = math.max(out[k], f[i * _keys + c]);
      }
    }
    return out;
  }

  /// Manhattan-normalized DTW through band `[lo[i], hi[i]]`: steps `(1,1)` (`2*c`), `(2,1)`
  /// (`1.5*c(i-1,j)+1.5*c(i,j)`), `(1,2)` (`1.5*c(i,j-1)+1.5*c(i,j)`), with `(1,0)` and `(0,1)`
  /// (`1.5*c`) as fallbacks for >2x tempo shifts and fermatas.
  static ({Int32List path, double cost}) _solveBanded(
    Float32List x,
    Float32List y,
    int n,
    int m,
    Int32List lo,
    Int32List hi,
    (Float32List, Float32List)? onsets, {
    required int minSkip,
    bool freeStartInBand = false,
  }) {
    final starts = Int32List(n + 1);
    for (var i = 0; i < n; i++) {
      starts[i + 1] = starts[i] + math.max(0, hi[i] - lo[i] + 1);
    }
    // step codes: 0=(1,1), 1=(2,1), 2=(1,2), 3=(1,0), 4=(0,1), 255=open-begin start
    final steps = Uint8List(starts[n]);
    var prev2 = Float64List(0), prev1 = Float64List(0);
    var prevCosts = Float64List(0);
    var p2l = 0, p2h = -1, pl = 0, ph = -1;
    final maxBegin = minSkip > 0 ? math.min(hi[0], math.max(lo[0], m ~/ 3)) : lo[0];

    for (var i = 0; i < n; i++) {
      final l = lo[i], h = hi[i];
      final width = math.max(0, h - l + 1);
      final current = Float64List(width);
      final currCosts = Float64List(width);
      for (var j = l; j <= h; j++) {
        var dot = 0.0;
        for (var c = 0; c < _keys; c++) {
          dot += x[i * _keys + c] * y[j * _keys + c];
        }
        var cost = math.max(0.0, 1 - dot);
        if (onsets case (final ox, final oy)) {
          var d = 0.0;
          for (var c = 0; c < _keys; c++) {
            final e = ox[i * _keys + c] - oy[j * _keys + c];
            d += e * e;
          }
          cost += 1.5 * d;
        }
        currCosts[j - l] = cost;

        var best = double.infinity, step = 0;
        if (i == 0 && (j == lo[0] || (minSkip > 0 && j <= maxBegin && (freeStartInBand || j >= minSkip)))) {
          best = (j - lo[0]) * _skipCost + cost;
          step = 255;
        }
        if (i > 0 && j > 0 && j - 1 >= pl && j - 1 <= ph) {
          final v = prev1[j - 1 - pl] + 2.0 * cost;
          if (v < best) {
            best = v;
            step = 0;
          }
        }
        if (i > 1 && j > 0 && j - 1 >= p2l && j - 1 <= p2h && j >= pl && j <= ph) {
          final v = prev2[j - 1 - p2l] + 1.5 * prevCosts[j - pl] + 1.5 * cost;
          if (v < best) {
            best = v;
            step = 1;
          }
        }
        if (i > 0 && j > 1 && j - 2 >= pl && j - 2 <= ph && j - 1 >= l) {
          final v = prev1[j - 2 - pl] + 1.5 * currCosts[j - 1 - l] + 1.5 * cost;
          if (v < best) {
            best = v;
            step = 2;
          }
        }
        if (i > 0 && j >= pl && j <= ph) {
          final v = prev1[j - pl] + 1.5 * cost;
          if (v < best) {
            best = v;
            step = 3;
          }
        }
        if (j > l) {
          final v = current[j - 1 - l] + 1.5 * cost;
          if (v < best) {
            best = v;
            step = 4;
          }
        }
        current[j - l] = best;
        steps[starts[i] + j - l] = step;
      }
      p2l = pl;
      p2h = ph;
      prev2 = prev1;
      pl = l;
      ph = h;
      prev1 = current;
      prevCosts = currCosts;
    }

    final jEnd = hi[n - 1];
    final totalCost = prev1[jEnd - lo[n - 1]];

    final out = <int>[];
    var i = n - 1, j = jEnd;
    backtrack:
    while (i >= 0 && j >= lo[i] && j <= hi[i]) {
      out
        ..add(j)
        ..add(i);
      final s = steps[starts[i] + j - lo[i]];
      if (i == 0 && (j == 0 || s == 255)) break;
      switch (s) {
        case 0:
          i--;
          j--;
        case 1:
          out
            ..add(j)
            ..add(i - 1);
          i -= 2;
          j--;
        case 2:
          out
            ..add(j - 1)
            ..add(i);
          i--;
          j -= 2;
        case 3:
          i--;
        case 4:
          j--;
        default:
          break backtrack;
      }
    }
    return (path: Int32List.fromList(out.reversed.toList()), cost: totalCost);
  }
}
