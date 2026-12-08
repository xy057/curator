/// The open project's file watched for changes made elsewhere ([ProjectWatch]), and how a file
/// is told apart from another ([FileMark]): what a project reloads by ([ProjectDocument.reload]).
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// A file as Curator last read or wrote it: its size and when it was last written, and [print],
/// a digest of its zip's central directory (every entry's name, size and CRC), so that a file
/// written back the same (a sync folder's client touching it) is the same; null: not a zip.
typedef FileMark = ({int size, DateTime modified, String? print});

/// [path] as it is now ([print]: with its contents' digest); null: there is no such file.
Future<FileMark?> fileMarkOf(String path, {bool print = true}) async {
  final stat = await FileStat.stat(path);
  if (stat.type != FileSystemEntityType.file) return null;
  return (size: stat.size, modified: stat.modified, print: print ? await _digest(path) : null);
}

/// Whether [a] and [b] are a file's size and time the same.
bool sameStat(FileMark a, FileMark b) => a.size == b.size && a.modified == b.modified;

/// The central directory a project file's digest covers, at most.
const _mostDirectory = 64 << 20;

/// A digest of [path]'s zip central directory, found from the end of the file (ZIP64 too); null
/// where it isn't one (being written, or not a zip).
Future<String?> _digest(String path) async {
  RandomAccessFile? file;
  try {
    file = await File(path).open();
    final size = await file.length();
    // The end record: 22 bytes and a comment of 64 KiB at most, a ZIP64 locator before it.
    final tailSize = math.min(size, 22 + 0xFFFF + 20);
    await file.setPosition(size - tailSize);
    final tail = await file.read(tailSize);
    final bytes = ByteData.sublistView(tail);
    for (var i = tail.length - 22; i >= 0; i--) {
      if (bytes.getUint32(i, Endian.little) != 0x06054b50) continue;
      var length = bytes.getUint32(i + 12, Endian.little), offset = bytes.getUint32(i + 16, Endian.little);
      if ((length == 0xFFFFFFFF || offset == 0xFFFFFFFF) && i >= 20 && bytes.getUint32(i - 20, Endian.little) == 0x07064b50) {
        await file.setPosition(bytes.getUint64(i - 20 + 8, Endian.little));
        final record = await file.read(56);
        if (record.length < 56) return null;
        final r = ByteData.sublistView(record);
        if (r.getUint32(0, Endian.little) != 0x06064b50) return null;
        length = r.getUint64(40, Endian.little);
        offset = r.getUint64(48, Endian.little);
      }
      if (length > _mostDirectory || offset + length > size) return null;
      await file.setPosition(offset);
      final directory = await file.read(length);
      return directory.length == length ? sha256.convert(directory).toString() : null;
    }
    return null;
  } on FileSystemException {
    return null;
  } finally {
    await file?.close();
  }
}

/// A project's file watched for changes made to it: its folder, as a save (Curator's too)
/// writes a file beside it and renames it over the project, which a watch of the file itself
/// wouldn't outlive; and every few seconds, for a folder whose changes the system doesn't tell
/// (a network share's from another computer). Each change, or batch of them, said once they
/// settle ([onChange]); what changed is the document's to tell ([FileMark]): nothing is matched
/// here by name, a name being spelled in more than one way.
class ProjectWatch {
  ProjectWatch(this.onChange);

  /// Something in the watched file's folder changed (or it is time to look again).
  final void Function() onChange;

  /// How long changes settle before they are said.
  static const settle = Duration(milliseconds: 400);

  /// How often the file is looked at anyway (a test's watch alone: longer).
  @visibleForTesting
  static var every = const Duration(seconds: 5);

  String? _path;
  StreamSubscription<FileSystemEvent>? _events;
  Timer? _settling, _again, _poll;
  var _tries = 0;

  /// Watches [path] (null: nothing) in place of what was watched.
  void watch(String? path) {
    if (path == _path) return;
    _stop();
    _path = path;
    if (path == null) return;
    _listen();
    _poll = Timer.periodic(every, (_) => onChange());
  }

  void _listen() {
    final path = _path;
    if (path == null) return;
    try {
      _events = File(path).parent.watch().listen((_) {
        _tries = 0; // working (its failure may come after listen, not from it): one later is watched again soon
        soon();
      }, onError: (Object _) => _lost(), onDone: _lost, cancelOnError: true);
    } on Object {
      _lost();
    }
  }

  /// The folder's watch ended (the folder moved or went, a Windows watch overflowed): watched
  /// again a while later, 1 s doubling to 30 s while it fails with nothing heard, the file looked
  /// at meanwhile.
  void _lost() {
    unawaited(_events?.cancel());
    _events = null;
    _again?.cancel();
    _again = Timer(Duration(seconds: math.min(30, 1 << math.min(_tries++, 5))), _listen);
    soon();
  }

  /// Said once changes settle.
  void soon() {
    if (_path == null) return;
    _settling?.cancel();
    _settling = Timer(settle, onChange);
  }

  void _stop() {
    unawaited(_events?.cancel());
    _events = null;
    for (final t in [_settling, _again, _poll]) {
      t?.cancel();
    }
    _settling = _again = _poll = null;
    _path = null;
    _tries = 0;
  }

  void dispose() => _stop();
}
