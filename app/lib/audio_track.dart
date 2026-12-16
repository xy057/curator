import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_soloud/flutter_soloud.dart';
// The binding its readSamplesFromFile wraps: that keeps the buffer it reads into (never freed,
// four times the samples asked for, and the file's name too), so every read here is the binding's.
// ignore: implementation_imports
import 'package:flutter_soloud/src/bindings/flutter_soloud_ffigen.dart' as soloud;
import 'package:score_engine/score_engine.dart';

import 'audio_format.dart';
import 'file_names.dart';
import 'media_converter.dart';
import 'scratch_space.dart';

/// Amplitude envelope and note onsets of a recording, for drawing and snapping.
class Waveform {
  Waveform._(this.rate, this.levels, this.onsets);

  /// Envelope values per second at level 0.
  final double rate;

  /// Level 0 is |sample|; each next level is the max of two from the level below, so any
  /// zoom draws from a level with about one value per pixel.
  final List<Float32List> levels;

  /// Detected note onsets, seconds.
  final List<double> onsets;

  /// Peak amplitude (0…1) between two times.
  double peak(double t0, double t1) {
    final span = (t1 - t0) * rate;
    // The coarsest level whose buckets are still at most a quarter of the range.
    var level = 0;
    while (level + 1 < levels.length && (2 << level) * 4 <= span) {
      level++;
    }
    final values = levels[level];
    final scale = rate / (1 << level);
    final a = math.max(0, (t0 * scale).floor()), b = math.min(values.length, (t1 * scale).ceil());
    var m = 0.0;
    for (var i = a; i < b; i++) {
      if (values[i] > m) m = values[i];
    }
    return m;
  }

  /// The onset nearest to [t] within [window] seconds, if any.
  double? nearestOnset(double t, double window) {
    double? best;
    for (final o in onsets) {
      if ((o - t).abs() <= window && (best == null || (o - t).abs() < (best - t).abs())) best = o;
      if (o > t + window) break;
    }
    return best;
  }

  static Future<Waveform> analyze(Float32List samples, double rate) =>
      compute(_analyze, (samples: samples, rate: rate));

  static Waveform _analyze(({Float32List samples, double rate}) input) {
    final samples = input.samples, rate = input.rate;
    final levels = <Float32List>[Float32List.fromList([for (final s in samples) s.abs()])];
    while (levels.last.length > 64) {
      final below = levels.last;
      final up = Float32List((below.length + 1) ~/ 2);
      for (var i = 0; i < up.length; i++) {
        up[i] = math.max(below[2 * i], 2 * i + 1 < below.length ? below[2 * i + 1] : 0);
      }
      levels.add(up);
    }

    // Onsets: rises in log energy over 10 ms frames, peak-picked above a local average.
    final frame = math.max(1, (rate * 0.01).round());
    final energy = <double>[];
    for (var i = 0; i + frame <= samples.length; i += frame) {
      var e = 0.0;
      for (var j = i; j < i + frame; j++) {
        e += samples[j] * samples[j];
      }
      energy.add(math.log(1e-6 + e / frame));
    }
    final flux = [for (var i = 0; i < energy.length; i++) i == 0 ? 0.0 : math.max(0.0, energy[i] - energy[i - 1])];
    final onsets = <double>[];
    const half = 25; // ±250 ms local window
    var last = -1.0;
    for (var i = 1; i + 1 < flux.length; i++) {
      if (flux[i] < flux[i - 1] || flux[i] < flux[i + 1]) continue;
      var mean = 0.0, n = 0;
      for (var j = math.max(0, i - half); j < math.min(flux.length, i + half); j++) {
        mean += flux[j];
        n++;
      }
      mean /= n;
      final t = i * frame / rate;
      if (flux[i] > mean * 2.2 + 0.4 && t - last > 0.06) {
        onsets.add(t);
        last = t;
      }
    }
    return Waveform._(rate, levels, onsets);
  }
}

/// How many tracks hold each recording's sound. SoLoud keeps one sound per file, so two projects
/// open on the same recording (a linked file) share it: the last to let go of it disposes it.
final _holders = <SoundHash, int>{};

Future<AudioSource> _load(String path, LoadMode mode) async {
  final source = await SoLoud.instance.loadFile(path, mode: mode);
  _holders.update(source.soundHash, (n) => n + 1, ifAbsent: () => 1);
  return source;
}

Future<void> _letGo(AudioSource source) async {
  final left = (_holders.remove(source.soundHash) ?? 1) - 1;
  if (left > 0) {
    _holders[source.soundHash] = left;
  } else {
    await SoLoud.instance.disposeSource(source);
  }
}

/// A loaded recording. For a video, it is the soundtrack taken out of it.
class AudioTrack {
  AudioTrack._(this.path, this.name, this.source, this.length, this.waveform, this._samples, this._sampleRate, this._scratch,
      {required this.decodedBytes, this._kept})
      : _notesForTesting = null {
    _open.add(this);
  }

  /// The recordings loaded now, in every project open.
  static final _open = <AudioTrack>{};

  /// The files the recordings loaded now are played and saved from, in every project open: what
  /// clearing a cache must leave (`AttaccaCache.clear`).
  static Set<String> get filesInUse => {for (final t in _open) ...[t.path, t._samples]};

  /// A silent track (no playback) for tests and previews.
  @visibleForTesting
  AudioTrack.forTesting({required this.name, required this.length, required this.waveform, Float32List? notes})
      : _notesForTesting = notes,
        path = name,
        source = null,
        _samples = name,
        _sampleRate = null,
        _scratch = null,
        _kept = null,
        decodedBytes = 0;

  /// Files converted for it; deleted with it.
  final Directory? _scratch;

  /// What it holds in memory, decoded (0: read from disk as it plays).
  final int decodedBytes;

  /// Lets go of its sound and its converted files.
  Future<void> _dispose() async {
    _open.remove(this);
    _cachedNotes = null;
    if (source case final source?) await _letGo(source);
    ScratchSpace.release(_scratch);
  }

  /// The recording's audio file: what a project embeds (a video's extracted soundtrack).
  final String path;

  /// [path] linked in the track's scratch folder as it was read ([AudioEngine.linked]): the same
  /// file, there still when [path] is moved, renamed or deleted; null where it couldn't be.
  final String? _kept;

  /// The file to embed or read the recording from: [path], or where it was linked once it is gone
  /// from there.
  String get file => _kept != null && !File(path).existsSync() ? _kept : path;
  final String name;
  final AudioSource? source;
  final double length; // seconds
  final Waveform waveform;

  /// The file SoLoud reads (FLAC where [path] is a format it can't), and its sample rate when
  /// its header says.
  final String _samples;
  final int? _sampleRate;

  /// The recording heard as Align hears it ([AudioNotes]' frames, Basic Pitch's), on several
  /// isolates at once, each taking the next stretch of about half a minute as it is free (some
  /// cores are slower than others) and reading it from the file itself, so the recording is never
  /// held whole; [progress] hears how far it has got (0–1). Null when there is no sound to read,
  /// or its sample rate isn't known.
  Future<Float32List?> notes({void Function(double done)? progress}) async {
    if (_notesForTesting != null) return _notesForTesting;
    if (_cachedNotes case final cached?) {
      progress?.call(1);
      return cached;
    }
    final rate = _sampleRate;
    if (source == null || rate == null) return null;
    final weights = await (_weights ??= rootBundle.load(BasicPitch.asset).then((d) => d.buffer.asUint8List(d.offsetInBytes, d.lengthInBytes)));
    final chunks = AudioNotes.chunks(length), stretches = (chunks + _together - 1) ~/ _together;
    final frames = Float32List(((length * AudioNotes.frameRate).floor() + 1) * AudioNotes.values);
    var next = 0, done = 0, failed = false;
    Future<void> work() async {
      while (next < stretches) {
        final first = next++ * _together, end = math.min(chunks, first + _together);
        final Float32List heard;
        try {
          heard = await _readNotes(_samples, rate, length, weights, first, end);
        } catch (_) {
          next = stretches; // the others take no more
          failed = true;
          rethrow;
        }
        if (failed) return; // another's failure ended it: what this one heard goes nowhere, and no more is told
        final at = first * AudioNotes.chunkFrames * AudioNotes.values;
        if (at < frames.length) frames.setRange(at, math.min(frames.length, at + heard.length), heard);
        progress?.call((done += end - first) / chunks);
      }
    }

    // Half the cores: the rest keep the window, playback and the system going.
    await Future.wait([for (var w = 0; w < math.max(1, math.min(stretches, Platform.numberOfProcessors ~/ 2)); w++) work()], eagerError: true);
    return _cachedNotes = frames;
  }

  /// Cached Basic Pitch features once [notes] finishes cleanly.
  Float32List? _cachedNotes;

  /// What a track made for a test is heard as.
  final Float32List? _notesForTesting;

  /// Basic Pitch's weights (the app's asset), read once.
  static Future<Uint8List>? _weights;

  /// The chunks read from the file at once (about half a minute).
  static const _together = 2;

  /// Chunks [first] up to [end] of the recording at [path], heard on an isolate (from a static
  /// function: a closure made beside one that uses the track would take it along).
  static Future<Float32List> _readNotes(String path, int rate, double length, Uint8List weights, int first, int end) => Isolate.run(() {
        const slack = 64; // frames read beyond what the chunks need, either side
        // As miniaudio works out a time's frame: in single precision.
        int frameAt(double seconds) => (Float32List.fromList([Float32List.fromList([seconds])[0] * rate])[0]).floor();
        const size = AudioNotes.chunkFrames * AudioNotes.values;
        final out = Float32List((end - first) * size), total = (length * rate).round();
        final from = math.max(0, AudioNotes.sourceRange(first, rate.toDouble()).from - slack);
        final to = math.min(total, AudioNotes.sourceRange(end - 1, rate.toDouble()).to + slack);
        final whole = to >= total, at = frameAt(from / rate);
        final count = to > from ? (whole ? total : frameAt(to / rate)) - at : 0;
        if (count <= 0) return out; // past the recording's end: silence
        _withSamples(path, from / rate, whole ? -1 : to / rate, count, (samples) {
          final model = BasicPitch(weights);
          for (var c = first; c < end; c++) {
            out.setAll((c - first) * size, AudioNotes.chunk(model, c, samples, from: at, sampleRate: rate.toDouble()));
          }
        });
        return out;
      });
}

/// A stretch of a recording as it plays in the performance ([SoundChunk], resolved): take
/// [take] from [from] seconds into its file at [at] seconds of the performance, until [end],
/// rising over [fadeIn] and dying away over [fadeOut].
typedef PlayChunk = ({String take, double from, double at, double end, double fadeIn, double fadeOut});

/// Playback through SoLoud (native, cross-platform). The engine's own position is the master
/// clock, so the score stays locked to what is heard.
///
/// It holds every recording of the score at once (its takes, by id) and plays the performance
/// as [PlayChunk]s say: each a voice of its own, started as its time comes ([follow]) and faded
/// by SoLoud itself, to the sample, so one recording crossfades into the next.
class AudioEngine {
  static Future<void>? _initializing;
  final _tracks = <String, AudioTrack>{};
  String? _focus;
  double _speed = 1;

  /// The focus's recording (whose sync the Audio tab edits).
  AudioTrack? get track => _tracks[_focus];

  /// Which take [track] is.
  set focus(String? id) => _focus = id;

  /// The recording of take [id]; null when it has none.
  AudioTrack? trackOf(String id) => _tracks[id];

  /// Recordings that couldn't be read, by take id: their files, kept as they came ([keepUnread]).
  final _unread = <String, String>{};

  /// The file of take [id]'s recording when it couldn't be read; null otherwise.
  String? unreadOf(String id) => _unread[id];

  /// Keeps the file at [path] as take [id]'s recording, unread (silent): the project still saves
  /// it. One [put] in its place lets it go.
  void keepUnread(String id, String path) => _unread[id] = path;

  static Future<void> _ensureInitialized() => _initializing ??= () async {
        if (SoLoud.instance.isInitialized) return;
        try {
          await SoLoud.instance.init();
        } catch (_) {
          // Not kept: the next recording tries again (a sound device may be there by then).
          _initializing = null;
          rethrow;
        }
      }();

  /// What the recordings held may take in memory, decoded, together; past it a recording is
  /// read from disk as it plays (a 70-minute symphony decoded is about 1.5 GB).
  static const memoryBudget = 2 << 30;

  /// Reads a recording: audio, or a video whose soundtrack becomes the track. Anything SoLoud
  /// can't read, or draw ([MediaFormats.readsAsIs]), is converted to FLAC first, into a scratch
  /// folder that goes with the track; a file read as it is linked there ([linked]), played and
  /// saved from there once it is gone from where it was ([AudioTrack.file]).
  /// Nothing changes until it is [put] in.
  Future<AudioTrack> read(String path) async {
    final scratch = ScratchSpace.folder('recording');
    AudioSource? source;
    try {
      final audio = MediaFormats.isVideo(path) ? await MediaConverter.toFlac(path, scratch.path) : path;
      final kept = audio == path ? linked(path, '${scratch.path}${Platform.pathSeparator}${fileNameOf(path)}') : null;
      final playable = MediaFormats.readsAsIs(audio) ? kept ?? audio : await MediaConverter.toFlac(audio, scratch.path);
      await _ensureInitialized();
      source = await _load(playable, LoadMode.disk);
      final length = SoLoud.instance.getLength(source).inMicroseconds / 1e6;
      // A whole number of frames between samples, or the waveform drifts from the audio.
      final format = AudioFormat.of(playable);
      final rate = format?.rate;
      // Decoded in memory while the others leave room: a float a sample, of every channel
      // (two where the header doesn't say), though SoLoud keeps the first 8: so counted, a file
      // past 4 GB, which can't be held (it's read whole first), is past the budget.
      final decoded = (length * (rate ?? 48000) * (format?.channels ?? 2) * 4).ceil();
      final held = _tracks.values.fold(0, (sum, t) => sum + t.decodedBytes);
      final inMemory = held + decoded <= memoryBudget;
      if (inMemory) {
        await _letGo(source);
        source = null;
        source = await _load(playable, LoadMode.memory);
      }
      final plan = AudioFormat.samplingPlan(length, rate);
      final samples = await readEvenly(playable, plan.count);
      final waveform = await Waveform.analyze(samples, plan.rate);
      return AudioTrack._(audio, fileNameOf(audio), source, length, waveform, playable, rate, scratch,
          decodedBytes: inMemory ? decoded : 0, kept: kept);
    } catch (_) {
      if (source != null) await _letGo(source);
      ScratchSpace.release(scratch);
      rethrow;
    }
  }

  /// [path] at [to] too, a second name of the same file (a hard link), which stays when the first
  /// is moved, renamed or deleted; null where it can't be (another disk, a file system without
  /// links).
  @visibleForTesting
  static String? linked(String path, String to) {
    try {
      final made = using((arena) {
        if (Platform.isWindows) {
          final link = DynamicLibrary.open('kernel32.dll').lookupFunction<Int32 Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<Void>),
              int Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<Void>)>('CreateHardLinkW');
          return link(to.toNativeUtf16(allocator: arena), path.toNativeUtf16(allocator: arena), nullptr) != 0;
        }
        final link = DynamicLibrary.process().lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Utf8>), int Function(Pointer<Utf8>, Pointer<Utf8>)>('link');
        return link(path.toNativeUtf8(allocator: arena), to.toNativeUtf8(allocator: arena)) == 0;
      });
      return made ? to : null;
    } on Object {
      return null;
    }
  }

  /// [count] samples of the recording at [path], spread evenly over it, on an isolate.
  @visibleForTesting
  static Future<Float32List> readEvenly(String path, int count) => Isolate.run(
      () => count <= 0 ? Float32List(0) : _withSamples(path, 0, -1, count, Float32List.fromList));

  /// Makes [track] take [id]'s recording, letting go of the one it had. Once [close]d, lets go
  /// of [track] instead: one read as its window closed is held by nothing.
  Future<void> put(String id, AudioTrack track) async {
    if (_closed) return track._dispose();
    stop();
    _unread.remove(id);
    final before = _tracks[id];
    _tracks[id] = track;
    if (before != null && before != track) await before._dispose();
  }

  /// Lets go of take [id]'s recording.
  Future<void> remove(String id) async {
    stop();
    if (id == _focus) _focus = null;
    _unread.remove(id);
    await _tracks.remove(id)?._dispose();
  }

  bool _closed = false;

  /// Lets go of every recording for good, and of each one [put] in after (its window closed).
  Future<void> close() {
    _closed = true;
    return unload();
  }

  /// Lets go of every recording.
  Future<void> unload() async {
    stop();
    _focus = null;
    _chunks = const [];
    _unread.clear();
    final all = [..._tracks.values];
    _tracks.clear();
    for (final t in all) {
      await t._dispose();
    }
  }

  // MARK: The performance

  List<PlayChunk> _chunks = const [];

  /// The voices sounding, by index into [_chunks]; whether each is fading out already.
  final _voices = <int, ({SoundHandle handle, bool fading})>{};

  /// The first chunk not yet started.
  int _next = 0;

  /// What plays from now on. Whether it changed (playing, [play] it again to hear it).
  bool setChunks(List<PlayChunk> chunks) {
    if (listEquals(chunks, _chunks)) return false;
    stop();
    _chunks = chunks;
    return true;
  }

  /// Plays the performance from [fromSeconds]: every chunk sounding there, faded as far as it
  /// has got. Past the last nothing sounds (the clock then runs on alone).
  void play(double fromSeconds) {
    stop();
    _next = 0;
    while (_next < _chunks.length && _chunks[_next].at <= fromSeconds) {
      if (_chunks[_next].end > fromSeconds) _start(_next, fromSeconds);
      _next++;
    }
  }

  /// The performance has got to [seconds] (each frame while playing): chunks whose time has
  /// come start, those ending fade out.
  void follow(double seconds) {
    while (_next < _chunks.length && _chunks[_next].at <= seconds) {
      if (_chunks[_next].end > seconds) _start(_next, seconds);
      _next++;
    }
    for (final MapEntry(key: i, value: v) in [..._voices.entries]) {
      final c = _chunks[i];
      if (!SoLoud.instance.getIsValidVoiceHandle(v.handle)) {
        _voices.remove(i);
      } else if (!v.fading && seconds >= c.end - c.fadeOut) {
        _fadeOut(i, v.handle, c, seconds);
      }
    }
  }

  void _start(int i, double seconds) {
    final c = _chunks[i];
    final track = _tracks[c.take], source = track?.source;
    final offset = c.from + seconds - c.at;
    if (track == null || source == null || offset >= track.length) return;
    final gain = gainAt((take: 0, from: c.from, at: c.at, length: c.end - c.at, fadeIn: c.fadeIn, fadeOut: c.fadeOut), seconds);
    final handle = SoLoud.instance.play(source, volume: gain, paused: true);
    SoLoud.instance.seek(handle, Duration(microseconds: (math.max(0.0, offset) * 1e6).round()));
    SoLoud.instance.setRelativePlaySpeed(handle, _speed);
    SoLoud.instance.setPause(handle, false);
    _voices[i] = (handle: handle, fading: false);
    if (seconds < c.at + c.fadeIn) SoLoud.instance.fadeVolume(handle, 1, _real(c.at + c.fadeIn - seconds));
    if (seconds >= c.end - c.fadeOut) _fadeOut(i, handle, c, seconds);
  }

  void _fadeOut(int i, SoundHandle handle, PlayChunk c, double seconds) {
    final left = _real(math.max(0, c.end - seconds));
    SoLoud.instance
      ..fadeVolume(handle, 0, left)
      ..scheduleStop(handle, left);
    _voices[i] = (handle: handle, fading: true);
  }

  /// [seconds] of the performance as heard at the playback speed.
  Duration _real(double seconds) => Duration(microseconds: (seconds / _speed * 1e6).round());

  void stop() {
    for (final v in _voices.values) {
      if (SoLoud.instance.getIsValidVoiceHandle(v.handle)) SoLoud.instance.stop(v.handle);
    }
    _voices.clear();
  }

  /// Playback speed (0.5 = half speed, lower pitch): handy for tapping fast passages.
  double get speed => _speed;
  set speed(double value) {
    _speed = value;
    for (final v in _voices.values) {
      if (SoLoud.instance.getIsValidVoiceHandle(v.handle)) SoLoud.instance.setRelativePlaySpeed(v.handle, value);
    }
  }

  /// Where the performance is, as the voice not fading out hears it; null when none sounds.
  double? get position {
    for (final MapEntry(key: i, value: v) in _voices.entries) {
      if (v.fading || !SoLoud.instance.getIsValidVoiceHandle(v.handle)) continue;
      final c = _chunks[i];
      return c.at + SoLoud.instance.getPosition(v.handle).inMicroseconds / 1e6 - c.from;
    }
    return null;
  }

  // MARK: Metronome

  /// The metronome's two clicks (a bar's first beat, the others), made once, on first use.
  Future<({AudioSource accent, AudioSource beat})>? _clicks;
  bool _clicksFailed = false;

  /// Loads the clicks ahead of the first beat, so it isn't late.
  void prepareClicks() {
    // Failed with the engine (no output device then): made again once it has started (with a
    // recording added), not tried at every beat meanwhile.
    if (_clicksFailed && SoLoud.instance.isInitialized) {
      _clicks = null;
      _clicksFailed = false;
    }
    _clicks ??= () async {
      try {
        await _ensureInitialized();
        return (
          accent: await SoLoud.instance.loadMem('click-accent.wav', clickWav(1760)),
          beat: await SoLoud.instance.loadMem('click-beat.wav', clickWav(1320)),
        );
      } catch (_) {
        _clicksFailed = true;
        rethrow;
      }
    }();
    _clicks!.ignore();
  }

  /// One click now, at full speed whatever the playback's; none while the clicks are loading.
  void click({required bool accent}) {
    prepareClicks();
    unawaited(_clicks!.then((clicks) {
      SoLoud.instance.play(accent ? clicks.accent : clicks.beat, volume: 0.6);
    }, onError: (_) {}));
  }

  /// A 16-bit mono WAV: a sine at [hertz] struck and dying away over 40 ms.
  @visibleForTesting
  static Uint8List clickWav(double hertz) {
    const rate = 44100, length = rate * 40 ~/ 1000;
    final data = ByteData(44 + length * 2);
    void text(int at, String s) {
      for (var i = 0; i < s.length; i++) {
        data.setUint8(at + i, s.codeUnitAt(i));
      }
    }

    text(0, 'RIFF');
    data.setUint32(4, 36 + length * 2, Endian.little);
    text(8, 'WAVE');
    text(12, 'fmt ');
    data
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little) // PCM
      ..setUint16(22, 1, Endian.little) // mono
      ..setUint32(24, rate, Endian.little)
      ..setUint32(28, rate * 2, Endian.little)
      ..setUint16(32, 2, Endian.little)
      ..setUint16(34, 16, Endian.little);
    text(36, 'data');
    data.setUint32(40, length * 2, Endian.little);
    for (var i = 0; i < length; i++) {
      final t = i / rate;
      final attack = math.min(1.0, t / 0.001);
      final v = math.sin(2 * math.pi * hertz * t) * attack * math.exp(-t / 0.008);
      data.setInt16(44 + i * 2, (v * 32767).round(), Endian.little);
    }
    return data.buffer.asUint8List();
  }

  // MARK: Pitch audition

  static Future<AudioSource>? _auditionTone;
  static bool _auditionFailed = false;

  /// Plays one or more MIDI pitches (up to 8 simultaneously) using a lightweight synthesized tone
  /// so score editing gives immediate concert-pitch feedback. Fails silently without an audio device.
  static void auditionPitches(Iterable<int> midis) {
    final pitches = midis.where((m) => m >= 21 && m <= 108).take(8).toList();
    if (pitches.isEmpty) return;
    if (_auditionFailed && SoLoud.instance.isInitialized) {
      _auditionTone = null;
      _auditionFailed = false;
    }
    _auditionTone ??= () async {
      try {
        await _ensureInitialized();
        return await SoLoud.instance.loadMem('audition-a4.wav', toneWav(440));
      } catch (_) {
        _auditionFailed = true;
        rethrow;
      }
    }();
    final volume = 0.36 / math.sqrt(pitches.length);
    unawaited(_auditionTone!.then((source) {
      try {
        for (final midi in pitches) {
          final handle = SoLoud.instance.play(source, volume: volume, paused: true);
          SoLoud.instance.setRelativePlaySpeed(handle, math.pow(2.0, (midi - 69) / 12.0).toDouble());
          SoLoud.instance.setPause(handle, false);
        }
      } catch (_) {}
    }, onError: (_) {}));
  }

  /// A 16-bit mono WAV: warm fundamental + soft 2nd/3rd harmonics at [hertz], decaying over 300 ms.
  @visibleForTesting
  static Uint8List toneWav(double hertz) {
    const rate = 44100, length = rate * 300 ~/ 1000;
    final data = ByteData(44 + length * 2);
    void text(int at, String s) {
      for (var i = 0; i < s.length; i++) {
        data.setUint8(at + i, s.codeUnitAt(i));
      }
    }

    text(0, 'RIFF');
    data.setUint32(4, 36 + length * 2, Endian.little);
    text(8, 'WAVE');
    text(12, 'fmt ');
    data
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, 1, Endian.little)
      ..setUint32(24, rate, Endian.little)
      ..setUint32(28, rate * 2, Endian.little)
      ..setUint16(32, 2, Endian.little)
      ..setUint16(34, 16, Endian.little);
    text(36, 'data');
    data.setUint32(40, length * 2, Endian.little);
    for (var i = 0; i < length; i++) {
      final t = i / rate;
      final attack = math.min(1.0, t / 0.004);
      final env = attack * math.exp(-t / 0.095);
      final w = 2 * math.pi * hertz * t;
      final v = (math.sin(w) + 0.35 * math.sin(2 * w) + 0.12 * math.sin(3 * w)) / 1.47 * env;
      data.setInt16(44 + i * 2, (v * 32767).round().clamp(-32768, 32767), Endian.little);
    }
    return data.buffer.asUint8List();
  }
}

/// [use] given [count] samples of the recording at [path] from [from] to [to] seconds (-1:
/// its end), spread evenly, as SoLoud's readSamplesFromFile reads them: into memory of our
/// own, freed after (its own wrapper never frees what it reads into: 14 MB for five minutes,
/// every time a recording is read). Each is a frame's channels mixed to one, their mean (as
/// patched, patches/flutter_soloud/: released, it reads the first channel alone). Throws what
/// it says went wrong.
T _withSamples<T>(String path, double from, double to, int count, T Function(Float32List samples) use) {
  final buffer = malloc<Float>(count), name = path.toNativeUtf8();
  try {
    final samples = buffer.asTypedList(count)..fillRange(0, count, 0);
    final error = soloud.readSamplesFromFile(name.cast(), from, to, count, false, buffer);
    if (error != soloud.ReadSamplesErrors.readSamplesNoError) {
      throw SoLoudCppException.fromReadSampleError(ReadSamplesErrors.fromValue(error.value));
    }
    return use(samples);
  } finally {
    malloc
      ..free(buffer)
      ..free(name);
  }
}
