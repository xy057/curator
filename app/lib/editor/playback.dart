part of '../editor_controller.dart';

/// The playback clock and the transport.
///
/// While a recording plays, the audio engine's position is the master clock; everything
/// downstream only asks "what does the frame look like at time t".
class Playback {
  Playback._(this._editor, TickerProvider vsync) {
    _ticker = vsync.createTicker(_onTick)..start();
  }

  final EditorController _editor;

  /// Runs while playing, or for one frame after something needs repainting; idle otherwise,
  /// so an open project that isn't playing costs no frames.
  late final Ticker _ticker;

  /// The clock (the ticker's own time restarts whenever it wakes).
  final _clock = Stopwatch()..start();
  Duration get _now => _clock.elapsed;

  /// Playback position in seconds; the score view repaints whenever it or a fade changes.
  final time = ValueNotifier<double>(0);
  final repaint = RepaintSignal();

  bool _playing = false;
  bool get isPlaying => _playing;

  /// Whether the clock runs: Curator plays, or the DAW followed does ([followsDaw]).
  bool get runs => _playing || _daw;

  /// The clock started or stopped: what the preview shows may be another view (the View lane's
  /// while it runs, [AutomationEditing.playsViews]).
  void _ranChanged() {
    if (_editor._disposed) return;
    _editor.automation._followTime();
    _markDirty();
    _editor._changed();
  }
  Duration _playAnchor = Duration.zero;
  double _timeAnchor = 0;

  AudioEngine get _audio => _editor.audio;

  /// The whole of what is heard, or the whole piece (after any repeats; the score then comes to rest
  /// and fades out: [CuratedScene.endOf]), whichever is longer.
  double get duration {
    if (_editor.score == null) return 0;
    return math.max(CuratedScene.endOf(_editor.timeline, _editor.motion), _editor.soundEnd);
  }

  /// Playback speed (0.5 = half speed, lower pitch): handy for tapping fast passages.
  double get speed => _audio.speed;
  set speed(double value) {
    _audio.speed = value;
    _timeAnchor = time.value;
    _playAnchor = _now;
    _editor._changed();
  }

  void play() {
    if (_editor.score == null) return;
    // Following a DAW that lets it: the DAW plays from here (its transport then runs the clock).
    if (_editor.daw.drives) {
      if (time.value >= duration) _seekHere(0);
      _editor.daw._drive('play', seconds: time.value);
      return;
    }
    if (time.value >= duration) seek(0);
    _playing = true;
    _wake();
    _playAnchor = _now;
    _timeAnchor = time.value;
    _ranFrom(time.value);
    if (!_scrubbing) _audio.play(time.value);
    _ranChanged();
  }

  void pause() {
    if (_daw && _editor.daw.drives) _editor.daw._drive('stop');
    _pauseHere();
  }

  /// Curator's own playing stops (the DAW's, if it plays, goes on).
  void _pauseHere() {
    _playing = false;
    _audio.stop();
    _ranChanged();
  }

  /// Playing (or the DAW playing, followed): pauses; else plays.
  void togglePlay() => runs ? pause() : play();

  // MARK: The DAW's clock

  /// Whether the DAW followed is playing (Attacca, [DawEditing]): the clock runs on its
  /// transport, Curator silent, the DAW heard.
  bool get followsDaw => _daw;
  bool _daw = false;
  double? _dawAt;

  /// Where the DAW is in the recording, as its transport says (some 30 times a second while it
  /// plays): playing, the clock runs from there and glides towards each word, as it does towards
  /// the audio engine's; stopped, the playhead is where it stopped, or was put.
  void _fromDaw({required bool playing, required double seconds}) {
    final elapsed = _now;
    if (playing) {
      if (_playing) _pauseHere(); // the DAW is heard, not both
      if (!_daw) {
        _daw = true;
        _timeAnchor = seconds;
        _playAnchor = elapsed;
        _ranFrom(seconds);
        _ranChanged();
      } else if (!_scrubbing) {
        _glide(seconds, _clockAt(elapsed), elapsed, jump: 0.1, rate: 0.2);
      }
    } else if (_daw || seconds != _dawAt) {
      final ran = _daw;
      _daw = false;
      if (!_scrubbing) {
        _seekHere(seconds);
        _editor.viewport.follow(time.value);
      }
      if (ran) _ranChanged();
    }
    _dawAt = seconds;
  }

  /// The DAW is no longer followed (or gone): the clock is Curator's again, where it is.
  void _dawStopped() {
    if (!_daw) return;
    _daw = false;
    _ranChanged();
  }

  // MARK: Metronome

  /// Clicks every beat while playing (C, or the toolbar), the bar's first louder: an aid for
  /// aligning the tempo. Neither saved nor an edit.
  bool get metronome => _metronome;
  bool _metronome = false;
  set metronome(bool on) {
    if (on == _metronome) return;
    _metronome = on;
    _ranFrom(time.value);
    if (on) _audio.prepareClicks();
    _editor._changed();
  }

  /// The beat last clicked (or reached without a click), and the pass it was in.
  ({int pass, double beat})? _clicked;

  /// Where the clock was at the last frame, or ran on from (a play, a seek): a beat begun
  /// since was crossed, and clicks, even in a late frame; one begun before was sought into.
  double _clickedTo = 0;

  void _ranFrom(double t) {
    _clicked = null;
    _clickedTo = t;
  }

  void _clickAt(double t) {
    if (_editor.score == null) return;
    // The clock corrected back towards the audio's: what it crosses again has clicked.
    if (t < _clickedTo) return;
    final from = _clickedTo;
    _clickedTo = t;
    final timeline = _editor.timeline, beats = _editor.beats;
    final q = timeline.quarterAtSeconds(t);
    if (q < -1e-9 || q >= beats.totalQuarters) {
      _clicked = null;
      return;
    }
    final now = (pass: timeline.passAt(t), beat: beats.beatAt(q).start);
    if (now == _clicked) return;
    _clicked = now;
    if (timeline.secondsAtQuarter(now.beat, pass: now.pass) < from - 1e-6) return;
    _audio.click(accent: now.beat == beats.measureStarts[beats.measureAt(now.beat)]);
  }

  /// Moves the playhead to [seconds]; following a DAW that lets it, the DAW's too.
  void seek(double seconds) {
    _seekHere(seconds);
    _editor.daw._drive('seek', seconds: time.value);
  }

  void _seekHere(double seconds) {
    time.value = seconds.clamp(0, math.max(0, duration));
    _playAnchor = _now;
    _timeAnchor = time.value;
    _ranFrom(time.value);
    if (_playing && !_scrubbing) _audio.play(time.value);
    _markDirty();
  }

  void skip(double seconds) {
    seek(time.value + seconds);
    _editor.viewport.follow(time.value);
  }

  bool _scrubbing = false;

  /// A drag along the timeline (the ruler, a lane): the playhead follows the pointer and,
  /// playing, the music waits for it to be let go ([endScrub]) and goes on from there: the
  /// recording starts again once, not at every move.
  void scrub(double seconds) {
    if (!_scrubbing && _playing) _audio.stop();
    _scrubbing = true;
    time.value = seconds.clamp(0, math.max(0, duration));
    _playAnchor = _now;
    _timeAnchor = time.value;
    _markDirty();
  }

  /// The drag of [scrub] is over: playing, the music goes on from where it was let go.
  void endScrub() {
    if (!_scrubbing || _editor.isDisposed) return;
    _scrubbing = false;
    _editor.daw._drive('seek', seconds: time.value); // the DAW's too, once let go
    _ranFrom(time.value);
    _playAnchor = _now;
    _timeAnchor = time.value;
    if (_playing && !_scrubbing) _audio.play(time.value);
  }

  /// Moves the playhead to [text]: a bar ("12", "12.2", as [BeatGrid.parse] reads it; where it
  /// first sounds) or a time ("1:10", "1:10.5", "1:02:03"). False when it is neither.
  bool goTo(String text) {
    final seconds = secondsOf(text);
    if (seconds == null) return false;
    seek(seconds);
    _editor.viewport.follow(time.value);
    return true;
  }

  /// Moves the playhead to where score quarter [quarter] first sounds (Find Phrase's matches).
  void goToQuarter(double quarter) {
    if (_editor.score == null) return;
    seek(_firstSounds(quarter));
    _editor.viewport.follow(time.value);
  }

  /// When [goTo]'s [text] sounds; null when it is no bar or time.
  double? secondsOf(String text) {
    if (_editor.score == null) return null;
    if (_clockOf(text) case final seconds?) return seconds;
    final quarter = _editor.beats.parse(text);
    if (quarter == null) return null;
    return _firstSounds(quarter);
  }

  double _firstSounds(double quarter) {
    final timeline = _editor.timeline;
    return timeline.timesOf(quarter).firstOrNull?.seconds ?? timeline.secondsAtQuarter(quarter);
  }

  /// "m:ss", "m:ss.f" or "h:mm:ss" in seconds.
  static double? _clockOf(String text) {
    final match = RegExp(r'^\s*(?:(\d+):)?(\d+):(\d+(?:\.\d*)?)\s*$').firstMatch(text);
    if (match == null) return null;
    // (Digits too many for an int are no time.)
    final hours = match[1] == null ? 0 : int.tryParse(match[1]!);
    final minutes = int.tryParse(match[2]!), seconds = double.parse(match[3]!);
    if (hours == null || minutes == null) return null;
    if (seconds >= 60 || (match[1] != null && minutes >= 60)) return null;
    return hours * 3600.0 + minutes * 60 + seconds;
  }

  // MARK: Frame loop

  bool _dirty = true;

  /// Something on screen changed: paint one more frame.
  void _markDirty() {
    _dirty = true;
    _wake();
  }

  /// The clock at [elapsed]: from where it was set going, at [speed].
  double _clockAt(Duration elapsed, [double speed = 1]) => _timeAnchor + (elapsed - _playAnchor).inMicroseconds / 1e6 * speed;

  /// The clock, at [clock] now, brought towards [heard] (the audio engine's or the DAW's): put
  /// there when more than [jump] seconds off (true), else moved [rate] of the way.
  bool _glide(double heard, double clock, Duration elapsed, {required double jump, required double rate}) {
    final error = heard - clock;
    if (error.abs() <= jump) {
      _timeAnchor += error * rate;
      return false;
    }
    _timeAnchor = heard;
    _playAnchor = elapsed;
    return true;
  }

  void _wake() {
    if (!_ticker.isActive) _ticker.start();
  }

  void _onTick(Duration _) {
    final elapsed = _now;
    if (_playing && !_scrubbing) {
      var t = _clockAt(elapsed, _audio.speed);
      // Follow the audio engine's clock.
      final heard = _audio.position;
      if (heard != null && _glide(heard, t, elapsed, jump: 0.06, rate: 0.05)) t = heard;
      if (t >= duration) {
        time.value = duration;
        pause();
      } else {
        time.value = t;
        _audio.follow(t);
      }
      _editor.viewport.follow(time.value);
      if (_metronome && _playing) _clickAt(time.value);
      _dirty = true;
    }
    if (_daw && !_scrubbing) {
      time.value = _clockAt(elapsed).clamp(0, math.max(0, duration));
      _editor.viewport.follow(time.value);
      _dirty = true;
    }
    if (_dirty) {
      _dirty = false;
      repaint.ping();
    }
    if (!_playing && !_daw) _ticker.stop();
  }

  void _dispose() {
    _scrubbing = false;
    _playing = false;
    _daw = false;
    _ticker.dispose();
    time.dispose();
    repaint.dispose();
  }
}

class RepaintSignal extends ChangeNotifier {
  void ping() => notifyListeners();
}
