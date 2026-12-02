// A frame's pixels made 8-bit by the engine's library (src/frame_pixels.cpp). The web has
// frame_pixels_web.dart in its place: no video is written there.
import 'dart:ffi';
import 'dart:typed_data';

import 'bindings.dart';

/// Whether [wideToRgba] can be called.
const canConvert = true;

/// [wide]'s pixels (four 16-bit words each) as 8-bit RGBA in [rgba], through [tables] (1024
/// bytes for red, green, blue in turn), each read from the word of a pixel [words] says.
void wideToRgba(Uint16List wide, Uint8List rgba, Uint8List tables, Int32List words) =>
    vb_wide_to_rgba8(wide.address, rgba.address, wide.length ~/ 4, tables.address, words.address);
