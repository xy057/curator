import 'dart:typed_data';
import 'dart:ui' as ui;

import 'native/frame_pixels.dart' if (dart.library.js_interop) 'native/frame_pixels_web.dart' as native;

/// A drawn frame's pixels as 8-bit RGBA, sooner than `toByteData(format: rawRgba)` gives them
/// where the GPU keeps a frame 16 bits a channel (macOS: 64 bits a pixel, 10 of each 16
/// used, colours beyond the screen's range too). Flutter makes such a frame 8-bit on one
/// thread, which was three quarters of a video export's time; here it is read back as it is
/// kept ([read]) and made 8-bit by the engine's library on several ([toRgba]).
///
/// How a kept value becomes a byte is not assumed: [wide] asks Flutter once, with a picture
/// of every value read both ways, and keeps the answer as a table for each of red, green and
/// blue. So the bytes are the ones `rawRgba` gives, whatever the engine's rounding; and where
/// frames aren't kept that way (other platforms, the tests' software renderer), or the
/// answer isn't a table (a channel depending on another), there is none and frames are read
/// as before. Only for opaque frames: alpha comes out 255, and nothing is unpremultiplied.
class FramePixels {
  FramePixels._(this._tables, this._words);

  /// 1024 bytes for each of red, green, blue: the byte a word's top 10 bits become.
  final Uint8List _tables;

  /// Which of a pixel's four words red, green and blue are read from.
  final Int32List _words;

  static Future<FramePixels?>? _found;

  /// How to read this machine's frames, found the first time it is asked; null where
  /// frames aren't kept 16 bits a channel, or can't be made 8-bit as Flutter makes them.
  static Future<FramePixels?> wide() => _found ??= _learn().catchError((Object _) => null);

  /// [image]'s pixels as the GPU keeps them, for [toRgba]; null if they aren't 8 bytes each
  /// after all (then read it with `toByteData`).
  Future<ByteData?> read(ui.Image image) async {
    final kept = await image.toByteData(format: ui.ImageByteFormat.rawUnmodified);
    return kept != null && kept.lengthInBytes == image.width * image.height * 8 ? kept : null;
  }

  /// What [read] gave, as 8-bit RGBA in [rgba] (4 bytes a pixel): the bytes `rawRgba` gives.
  void toRgba(ByteData kept, Uint8List rgba) {
    final wide = kept.buffer.asUint16List(kept.offsetInBytes, kept.lengthInBytes ~/ 2);
    if (rgba.length < wide.length) throw ArgumentError('rgba is ${rgba.length} bytes, the frame needs ${wide.length}');
    native.wideToRgba(wide, rgba, _tables, _words);
  }

  /// The values a byte comes from, at this many a row: every one from none to full shows.
  static const _steps = 2048;

  /// Draws every value of red, of green, of blue and of all three, a row each, reads the
  /// picture as kept and as `rawRgba`, and pairs them up.
  static Future<FramePixels?> _learn() async {
    if (!native.canConvert) return null;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    for (var row = 0; row < 4; row++) {
      for (var i = 0; i < _steps; i++) {
        final v = i / (_steps - 1);
        canvas.drawRect(
            ui.Rect.fromLTWH(i.toDouble(), row.toDouble(), 1, 1),
            ui.Paint()
              ..isAntiAlias = false
              ..color = ui.Color.from(alpha: 1, red: row == 0 || row == 3 ? v : 0, green: row == 1 || row == 3 ? v : 0, blue: row == 2 || row == 3 ? v : 0));
      }
    }
    final picture = recorder.endRecording();
    final image = picture.toImageSync(_steps, 4);
    picture.dispose();
    final ByteData? kept, bytes;
    try {
      kept = await image.toByteData(format: ui.ImageByteFormat.rawUnmodified);
      bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    } finally {
      image.dispose();
    }
    const pixels = _steps * 4;
    if (kept == null || bytes == null || kept.lengthInBytes != pixels * 8 || bytes.lengthInBytes != pixels * 4) return null;
    final wide = kept.buffer.asUint16List(kept.offsetInBytes, pixels * 4);
    final rgba = bytes.buffer.asUint8List(bytes.offsetInBytes, pixels * 4);
    // Only a word's top 10 bits may say anything, and every pixel is opaque.
    for (var i = 0; i < pixels * 4; i++) {
      if (wide[i] & 63 != 0) return null;
    }
    for (var p = 0; p < pixels; p++) {
      if (rgba[p * 4 + 3] != 255) return null;
    }

    // The word that changes along a colour's row is that colour's; the fourth (alpha) never does.
    final words = Int32List(3);
    for (var c = 0; c < 3; c++) {
      final changing = [
        for (var w = 0; w < 4; w++)
          if (wide[(c * _steps) * 4 + w] != wide[(c * _steps + _steps - 1) * 4 + w]) w,
      ];
      if (changing.length != 1) return null;
      words[c] = changing.single;
    }
    if (words.toSet().length != 3) return null;

    // Each colour's table from its own row; -1: a value not seen.
    final seen = [for (var c = 0; c < 3; c++) Int16List(1024)..fillRange(0, 1024, -1)];
    bool agrees(int p) {
      for (var c = 0; c < 3; c++) {
        final value = wide[p * 4 + words[c]] >> 6, byte = rgba[p * 4 + c];
        if (seen[c][value] == -1) {
          seen[c][value] = byte;
        } else if (seen[c][value] != byte) {
          return false; // one value, two bytes: not a table
        }
      }
      return true;
    }
    for (var p = 0; p < _steps * 3; p++) {
      if (!agrees(p)) return null;
    }
    final tables = Uint8List(3 * 1024);
    for (var c = 0; c < 3; c++) {
      // From none (byte 0) to full (255), every value seen and no byte less than the one before.
      final none = wide[(c * _steps) * 4 + words[c]] >> 6, full = wide[(c * _steps + _steps - 1) * 4 + words[c]] >> 6;
      if (none >= full || seen[c][none] != 0 || seen[c][full] != 255) return null;
      for (var value = none; value <= full; value++) {
        if (seen[c][value] == -1 || (value > none && seen[c][value] < seen[c][value - 1])) return null;
      }
      // A value outside the screen's range is the nearest byte in it, as 8 bits have no other.
      for (var value = 0; value < 1024; value++) {
        tables[c * 1024 + value] = value < none ? 0 : value > full ? 255 : seen[c][value];
      }
    }
    // The row of all three at once: the tables say every pixel of it, so no colour depends on another.
    for (var p = _steps * 3; p < pixels; p++) {
      for (var c = 0; c < 3; c++) {
        if (tables[c * 1024 + (wide[p * 4 + words[c]] >> 6)] != rgba[p * 4 + c]) return null;
      }
    }
    return FramePixels._(tables, words);
  }
}
