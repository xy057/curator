import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';

/// Where a channel is heard: on the left, on the right, or between (a centre, an LFE).
enum Side { left, right, middle }

/// A recording's channels by CoreAudio's labels, and whether they were given as a bitmap.
typedef CoreAudioLayout = ({List<int> labels, bool bitmap});

/// The order a recording converted to FLAC (`MediaConverter`) gives its channels in.
///
/// FLAC's order for their count (mono; L R; L R C; L R and the back pair; L R C and the surround
/// pair; 5.1; L R C LFE Cs Ls Rs; 7.1, its back pair before its side pair), which SoLoud places
/// them by where a file names no mask: the converter writes them in it, every one, so each is
/// heard where it belongs with or without one.
abstract final class ChannelOrder {
  /// For each of [slots] (FLAC's channels for their count, named as [labels] name the
  /// recording's), the recording's channel that goes there: the one of the slot's own name; one
  /// with no slot of its own takes an empty one of a surround pair where it is of one on that
  /// side ([surround]: a side pair's for a back pair's), then one on its [side] (null for a name
  /// that says no place, a discrete channel's, which keeps its order), then any left empty, in
  /// order. Every channel goes somewhere; the first of two of one name to that name's slot.
  static List<int> map<T>(List<T> labels, List<T> slots, Side? Function(T label) side, Side? Function(T label) surround) {
    final into = List<int?>.filled(slots.length, null);
    final placed = List<bool>.filled(labels.length, false);
    void place(int slot, int channel) {
      into[slot] = channel;
      placed[channel] = true;
    }

    for (var s = 0; s < slots.length; s++) {
      final c = [for (var c = 0; c < labels.length; c++) if (!placed[c] && labels[c] == slots[s]) c].firstOrNull;
      if (c != null) place(s, c);
    }
    for (final near in [surround, side]) {
      for (var c = 0; c < labels.length; c++) {
        final at = near(labels[c]);
        if (placed[c] || at == null) continue;
        final s = [for (var s = 0; s < slots.length; s++) if (into[s] == null && near(slots[s]) == at) s].firstOrNull;
        if (s != null) place(s, c);
      }
    }
    final rest = [for (var c = 0; c < labels.length; c++) if (!placed[c]) c].iterator;
    return [for (final c in into) c ?? (rest..moveNext()).current];
  }

  /// FLAC's channels for each count as afconvert labels them, by CoreAudio's labels (L R C LFE
  /// Ls Rs = 1–6, Cs 9, Rls Rrs 33 34, Mono 42): Apple's WAVE layouts, a 7.1's back pair Rls Rrs
  /// and its side pair Ls Rs.
  static const afconvertSlots = {
    1: [42],
    2: [1, 2],
    3: [1, 2, 3],
    4: [1, 2, 33, 34],
    5: [1, 2, 3, 5, 6],
    6: [1, 2, 3, 4, 5, 6],
    7: [1, 2, 3, 4, 9, 5, 6],
    8: [1, 2, 3, 4, 33, 34, 5, 6],
  };

  /// afconvert's `-m` for a recording whose channels CoreAudio labels so ([coreAudioLayout]), or
  /// null where it needs none. afconvert puts each channel in the FLAC slot of its label, and
  /// leaves out one whose label has none there, silently, exiting 0 (a 7.0's back pair, a 2.1's
  /// LFE, an AudioUnit 7.0 Front's Lc and Rc; an Ambisonic or discrete recording's every
  /// channel); and it reads a bitmap's back pair as Ls Rs and its side pair as Lsd Rsd, where its
  /// FLAC 7.1 has Ls Rs at the sides (a 7.1 MOV's sides left out). Given a map, it takes the
  /// channels as mapped ([map]), each kept.
  static List<int>? afconvertMap(CoreAudioLayout? layout) {
    final slots = afconvertSlots[layout?.labels.length];
    if (layout == null || slots == null) return null;
    final labels = layout.labels;
    if (!layout.bitmap && labels.every(slots.contains) && labels.toSet().length == labels.length) return null;
    return map(labels, slots, coreAudioSide, coreAudioSurround);
  }

  /// Where CoreAudio's channel label [label] is heard; null for one of no place (unused,
  /// unknown, discrete, Ambisonic, mid-side…).
  static Side? coreAudioSide(int label) => switch (label) {
        1 || 5 || 7 || 10 || 13 || 16 || 33 || 35 || 38 || 49 || 52 || 55 || 57 || 60 || 63 || 65 || 208 || 301 => Side.left,
        2 || 6 || 8 || 11 || 15 || 18 || 34 || 36 || 39 || 51 || 54 || 56 || 58 || 61 || 64 || 66 || 209 || 302 => Side.right,
        3 || 4 || 9 || 12 || 14 || 17 || 37 || 42 || 44 || 53 || 59 || 62 => Side.middle,
        _ => null,
      };

  /// The side of CoreAudio's surround label [label] (Ls, Lsd, Rls and theirs on the right).
  static Side? coreAudioSurround(int label) => switch (label) { 5 || 10 || 33 => Side.left, 6 || 11 || 34 => Side.right, _ => null };

  /// FLAC's channels for each count by FFmpeg's names, and FFmpeg's name for them together.
  static const ffmpegSlots = {
    1: ('mono', ['FC']),
    2: ('stereo', ['FL', 'FR']),
    3: ('3.0', ['FL', 'FR', 'FC']),
    4: ('quad', ['FL', 'FR', 'BL', 'BR']),
    5: ('5.0', ['FL', 'FR', 'FC', 'BL', 'BR']),
    6: ('5.1', ['FL', 'FR', 'FC', 'LFE', 'BL', 'BR']),
    7: ('6.1', ['FL', 'FR', 'FC', 'LFE', 'BC', 'SL', 'SR']),
    8: ('7.1', ['FL', 'FR', 'FC', 'LFE', 'BL', 'BR', 'SL', 'SR']),
  };

  /// FFmpeg's channel layouts of up to 8 channels by name (`ffmpeg -layouts`), each its channels.
  static const _ffmpegLayouts = {
    'mono': 'FC', 'stereo': 'FL+FR', '2.1': 'FL+FR+LFE', '3.0': 'FL+FR+FC', '3.0(back)': 'FL+FR+BC', '4.0': 'FL+FR+FC+BC',
    'quad': 'FL+FR+BL+BR', 'quad(side)': 'FL+FR+SL+SR', '3.1': 'FL+FR+FC+LFE', '5.0': 'FL+FR+FC+BL+BR', '5.0(side)': 'FL+FR+FC+SL+SR',
    '4.1': 'FL+FR+FC+LFE+BC', '5.1': 'FL+FR+FC+LFE+BL+BR', '5.1(side)': 'FL+FR+FC+LFE+SL+SR', '6.0': 'FL+FR+FC+BC+SL+SR',
    '6.0(front)': 'FL+FR+FLC+FRC+SL+SR', '3.1.2': 'FL+FR+FC+LFE+TFL+TFR', 'hexagonal': 'FL+FR+FC+BL+BR+BC',
    '6.1': 'FL+FR+FC+LFE+BC+SL+SR', '6.1(back)': 'FL+FR+FC+LFE+BL+BR+BC', '6.1(front)': 'FL+FR+LFE+FLC+FRC+SL+SR',
    '7.0': 'FL+FR+FC+BL+BR+SL+SR', '7.0(front)': 'FL+FR+FC+FLC+FRC+SL+SR', '7.1': 'FL+FR+FC+LFE+BL+BR+SL+SR',
    '7.1(wide)': 'FL+FR+FC+LFE+BL+BR+FLC+FRC', '7.1(wide-side)': 'FL+FR+FC+LFE+FLC+FRC+SL+SR', '5.1.2': 'FL+FR+FC+LFE+SL+SR+TFL+TFR',
    '5.1.2(back)': 'FL+FR+FC+LFE+BL+BR+TFL+TFR', 'octagonal': 'FL+FR+FC+BL+BR+BC+SL+SR', 'cube': 'FL+FR+BL+BR+TFL+TFR+TBL+TBR',
    'binaural': 'BIL+BIR', 'downmix': 'DL+DR',
  };

  /// The channels of a recording's first sound track by FFmpeg's names, from what `ffmpeg -i`
  /// says of it ([report]): its layout's name (`6.1(back)`), or its channels (`3 channels
  /// (FL+FC+LFE)`); null where it names none (`6 channels`, `ambisonic 1`).
  static List<String>? ffmpegChannels(String report) {
    final layout = RegExp(r'Stream #.*: Audio: .*?, \d+ Hz, ([^,]+)').firstMatch(report)?.group(1)?.trim();
    if (layout == null) return null;
    final listed = RegExp(r'^(\d+) channels \((.+)\)$').firstMatch(layout);
    final names = (_ffmpegLayouts[layout] ?? listed?.group(2))?.split('+');
    // More than FLAC's 8, of a layout not named here or named none: only how many matters
    // ([ffmpegFilter] keeps the first 8).
    final wide = _ffmpegWide[layout] ?? int.tryParse(RegExp(r'^(\d+) channels$').firstMatch(layout)?.group(1) ?? '');
    if (names == null && wide != null && wide > 8) return List.filled(wide, '');
    return names == null || (listed != null && names.length != int.parse(listed.group(1)!)) ? null : names;
  }

  /// FFmpeg's layouts of more than 8 channels by name, each its count.
  static const _ffmpegWide = {'5.1.4': 10, '7.1.2': 10, '7.1.4': 12, '7.2.3': 12, '9.1.4': 14, '9.1.6': 16, 'hexadecagonal': 16, '22.2': 24};

  /// FFmpeg's filter putting a recording's channels, named so ([ffmpegChannels]), in FLAC's
  /// order for their count ([map]), or null where they are in it. FFmpeg's FLAC writes them in
  /// the order they come, with a channel mask saying where each goes; written in FLAC's own
  /// order, they are heard in place whatever reads them (a 6.1(back)'s BR not on the left nor its
  /// BC on the right, as with a reader that takes no mask); `channelmap` moves each,
  /// whole, so none is mixed into another or made quieter, as `aformat` would (a 6.1(back) to a
  /// 7.1 of 8 channels 4.6 dB down, its BC in both backs).
  ///
  /// More than FLAC's 8: the first 8, as 7.1 (as SoLoud hears a WAV of more: its first 8), where
  /// FFmpeg would refuse to write them all.
  static String? ffmpegFilter(List<String>? names) {
    if (names != null && names.length > 8) return 'channelmap=map=${[for (var c = 0; c < 8; c++) c].join('|')}:channel_layout=7.1';
    final (layout, slots) = ffmpegSlots[names?.length] ?? (null, null);
    if (names == null || layout == null || slots == null) return null;
    final order = map(names, slots, ffmpegSide, ffmpegSurround);
    return order.indexed.every((c) => c.$1 == c.$2) ? null : 'channelmap=map=${order.join('|')}:channel_layout=$layout';
  }

  /// Where FFmpeg's channel [name] is heard; null for one of no place.
  static Side? ffmpegSide(String name) => switch (name) {
        'FL' || 'BL' || 'FLC' || 'SL' || 'TFL' || 'TBL' || 'DL' || 'WL' || 'SDL' || 'TSL' || 'BFL' || 'BIL' => Side.left,
        'FR' || 'BR' || 'FRC' || 'SR' || 'TFR' || 'TBR' || 'DR' || 'WR' || 'SDR' || 'TSR' || 'BFR' || 'BIR' => Side.right,
        'FC' || 'LFE' || 'BC' || 'TC' || 'TFC' || 'TBC' || 'LFE2' || 'BFC' => Side.middle,
        _ => null,
      };

  /// The side of FFmpeg's surround channel [name] (a back or side one).
  static Side? ffmpegSurround(String name) => switch (name) { 'BL' || 'SL' => Side.left, 'BR' || 'SR' => Side.right, _ => null };

  /// The CoreAudio labels of the channels of the recording at [path] (its first sound track) as
  /// afconvert reads them, or null where it gives no layout, or none for its every channel. A
  /// layout's tag or bitmap is spelled out into its labels; a bitmap's (a WAV mask's) back pair
  /// read as Rls Rrs and side pair as Ls Rs, as Apple's WAVE layouts have them, not as its bitmap
  /// spells them out (Ls Rs, Lsd Rsd), so that a 7.1's back and sides keep their places. One of
  /// a tag CoreAudio can't spell out is of channels of no place. macOS only.
  static CoreAudioLayout? coreAudioLayout(String path) {
    if (!Platform.isMacOS) return null;
    try {
      return using((arena) => _layout(arena, path));
    } catch (_) {
      return null; // AudioToolbox not as expected: afconvert maps the channels itself, as it did
    }
  }

  static CoreAudioLayout? _layout(Arena arena, String path) {
    final name = path.toNativeUtf8(allocator: arena);
    final url = _at.urlFromPath(nullptr, name.cast(), name.length, 0);
    if (url == nullptr) return null;
    final file = arena<Pointer<Void>>();
    final opened = _at.openUrl(url, 1, 0, file); // kAudioFileReadPermission
    _at.release(url);
    if (opened != 0) return null;
    try {
      final size = arena<Uint32>()..value = 40;
      final format = arena<Uint8>(40); // AudioStreamBasicDescription
      if (_at.fileProperty(file.value, _dataFormat, size, format.cast()) != 0) return null;
      final channels = format.cast<Uint32>()[7]; // mChannelsPerFrame
      if (_at.filePropertyInfo(file.value, _channelLayout, size, nullptr) != 0 || size.value < 12) return null;
      final layout = arena<Uint8>(size.value);
      if (_at.fileProperty(file.value, _channelLayout, size, layout.cast()) != 0) return null;
      final tag = layout.cast<Uint32>()[0], bitmap = layout.cast<Uint32>()[1];
      final bits = tag == 1 << 16; // kAudioChannelLayoutTag_UseChannelBitmap
      var labels = _descriptions(layout, size.value);
      if (tag != 0) {
        final spec = arena<Uint32>()..value = bits ? bitmap : tag;
        final property = bits ? _layoutForBitmap : _layoutForTag;
        final full = arena<Uint32>();
        Pointer<Uint8>? spelled;
        if (_at.formatPropertyInfo(property, 4, spec.cast(), full) == 0 && full.value >= 12) {
          spelled = arena<Uint8>(full.value);
          if (_at.formatProperty(property, 4, spec.cast(), full, spelled.cast()) != 0) spelled = null;
        }
        labels = spelled == null ? List.filled(channels, 0xFFFFFFFF) : _descriptions(spelled, full.value);
        if (bits) labels = [for (final l in labels) const {5: 33, 6: 34, 10: 5, 11: 6}[l] ?? l];
      }
      return labels.length == channels ? (labels: labels, bitmap: bits) : null;
    } finally {
      _at.close(file.value);
    }
  }

  /// An AudioChannelLayout's descriptions' labels.
  static List<int> _descriptions(Pointer<Uint8> layout, int size) {
    final count = layout.cast<Uint32>()[2];
    if (12 + count * 20 > size) return const [];
    final words = layout.cast<Uint32>();
    return [for (var i = 0; i < count; i++) words[3 + i * 5]];
  }

  static const _dataFormat = 0x64666d74, _channelLayout = 0x636d6170; // 'dfmt', 'cmap'
  static const _layoutForTag = 0x636d706c, _layoutForBitmap = 0x636d7062; // 'cmpl', 'cmpb'
  static final _at = _AudioToolbox();
}

/// The few calls of AudioToolbox and CoreFoundation [ChannelOrder.coreAudioLabels] makes.
final class _AudioToolbox {
  _AudioToolbox() {
    final at = DynamicLibrary.open('/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox');
    final cf = DynamicLibrary.open('/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation');
    urlFromPath = cf.lookupFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, Long, Uint8),
        Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, int, int)>('CFURLCreateFromFileSystemRepresentation');
    release = cf.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('CFRelease');
    openUrl = at.lookupFunction<Int32 Function(Pointer<Void>, Int8, Uint32, Pointer<Pointer<Void>>),
        int Function(Pointer<Void>, int, int, Pointer<Pointer<Void>>)>('AudioFileOpenURL');
    close = at.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('AudioFileClose');
    filePropertyInfo = at.lookupFunction<Int32 Function(Pointer<Void>, Uint32, Pointer<Uint32>, Pointer<Uint32>),
        int Function(Pointer<Void>, int, Pointer<Uint32>, Pointer<Uint32>)>('AudioFileGetPropertyInfo');
    fileProperty = at.lookupFunction<Int32 Function(Pointer<Void>, Uint32, Pointer<Uint32>, Pointer<Void>),
        int Function(Pointer<Void>, int, Pointer<Uint32>, Pointer<Void>)>('AudioFileGetProperty');
    formatPropertyInfo = at.lookupFunction<Int32 Function(Uint32, Uint32, Pointer<Void>, Pointer<Uint32>),
        int Function(int, int, Pointer<Void>, Pointer<Uint32>)>('AudioFormatGetPropertyInfo');
    formatProperty = at.lookupFunction<Int32 Function(Uint32, Uint32, Pointer<Void>, Pointer<Uint32>, Pointer<Void>),
        int Function(int, int, Pointer<Void>, Pointer<Uint32>, Pointer<Void>)>('AudioFormatGetProperty');
  }

  late final Pointer<Void> Function(Pointer<Void>, Pointer<Uint8>, int, int) urlFromPath;
  late final void Function(Pointer<Void>) release;
  late final int Function(Pointer<Void>, int, int, Pointer<Pointer<Void>>) openUrl;
  late final int Function(Pointer<Void>) close;
  late final int Function(Pointer<Void>, int, Pointer<Uint32>, Pointer<Uint32>) filePropertyInfo;
  late final int Function(Pointer<Void>, int, Pointer<Uint32>, Pointer<Void>) fileProperty;
  late final int Function(int, int, Pointer<Void>, Pointer<Uint32>) formatPropertyInfo;
  late final int Function(int, int, Pointer<Void>, Pointer<Uint32>, Pointer<Void>) formatProperty;
}
