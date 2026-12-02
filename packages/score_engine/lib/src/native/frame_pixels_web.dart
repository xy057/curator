// frame_pixels.dart's place on the web, where there is no engine's library and no video is
// written: nothing here is called.
import 'dart:typed_data';

const canConvert = false;

void wideToRgba(Uint16List wide, Uint8List rgba, Uint8List tables, Int32List words) =>
    throw UnsupportedError('No frames are read on the web');
