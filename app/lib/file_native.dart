// What a save asks of the system beyond dart:io, where it has a way (macOS): the replaced file's
// own marks kept on the new one. The web player has none of it (file_native_web.dart).

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

abstract final class FileNative {
  /// [from]'s extended attributes (Finder's tags, where it was downloaded from…), access list and
  /// permissions put on [to], which is to take its place (a save's file, moved in over it): what
  /// a file keeps, kept. Nothing where it can't be.
  static void keepMarks(String from, String to) {
    if (!Platform.isMacOS) return;
    try {
      final mode = FileStat.statSync(from).mode & 0x1FF;
      using((arena) {
        final source = from.toNativeUtf8(allocator: arena), target = to.toNativeUtf8(allocator: arena);
        _copyfile(source, target, nullptr, _copyAcl | _copyXattr);
        _chmod(target, mode);
      });
    } on Object {
      // (Kept as far as it could be.)
    }
  }

  static const _copyAcl = 1 << 0, _copyXattr = 1 << 2;

  static final _libc = DynamicLibrary.process();
  static final _copyfile = _libc.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Void>, Uint32),
      int Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Void>, int)>('copyfile');
  static final _chmod = _libc.lookupFunction<Int32 Function(Pointer<Utf8>, Uint16), int Function(Pointer<Utf8>, int)>('chmod');
}
