import 'dart:convert';
import 'dart:io';
import 'dart:math' as math show max;
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:score_engine/score_engine.dart' show CuraData, CuraDocument, CuraModule, Words, WordsFormatException, ZipEntries;

import 'file_native.dart' if (dart.library.js_interop) 'file_native_web.dart';
import 'legacy_project.dart';
import 'project_modules.dart';
import 'project_state.dart';
import 'updater.dart' show appReleaseBuild;

/// A file found changed on disk as a project was about to be moved in over it
/// ([ProjectArchive.writeFile]'s over): left as it is, the project not written.
class ChangedOnDisk implements Exception {
  const ChangedOnDisk();

  @override
  String toString() => 'It changed on disk meanwhile.';
}

/// The layout projects (.ccs, [ProjectFile]) and settings files (.ccf, [SettingsFile]) share: a
/// zip archive holding
///
///     mimetype           the kind of file (stored first, uncompressed)
///     project.json       (settings.json for settings) only for Curator 0.6.1 and before, which
///                        read nothing else: format 27, past theirs, so they ask for an update
///     manifest.json      only for Curator 0.7 to 0.11.0-beta1, which read their modules from it: the
///                        kind of file and the layout, past theirs, so they ask for an update
///     project.cura       (settings.cura) the file in CuraScript ([CuraData]): the kind of file,
///                        the layout's version, what wrote it, the kind of file's own fields (a
///                        project's score and recordings), then each module ([ProjectModules]),
///                        its version, whether it may go unread, and its data
///     <id>/…             a module's own files (images/<id>, fonts/<name>.font)
///     …                  the kind of file's own (a project's score/ and media/)
///
/// [load] reads every layout a Curator has written, and [write] writes only the newest
/// (docs/project-format.md has them all, and the rules that keep them readable).
abstract final class ProjectArchive {
  /// The layout's version: changed only when the archive's own shape does (or CuraScript's
  /// notation, which an older build would read as damage), never for a module's
  /// ([ProjectModule.version]). 1: before modules, the stub all there was ([LegacyProject]);
  /// 2: Curator 0.7 to 0.11.0-beta1's, its manifest in manifest.json, each module in JSON,
  /// `modules/<id>.json`; 3: the file in CuraScript.
  static const layout = 3;

  /// What the stub says its format is: one past the last a file of layout 1 has.
  static const stubVersion = LegacyProject.lastVersion + 1;
  static const _manifest = 'manifest.json';

  /// The most a stub, a layout 2 manifest or module's JSON may unpack to; the most a file in
  /// CuraScript may; and modules this build can't read, with their files, together. What a
  /// project unpacks is counted as it comes ([ZipEntries]): a damaged or hostile file can't
  /// fill the memory or the disk.
  static const _maxJsonBytes = 64 << 20, _maxDocumentBytes = 128 << 20, _maxForeignBytes = 256 << 20;

  /// Which Curator wrote a file: for a later one to tell, should a build ever save something wrong.
  static const writer = 'Curator $appReleaseBuild';

  /// The entry a file whose stub is [stub] (`project.json`) is kept in, in CuraScript
  /// (`project.cura`).
  static String documentOf(String stub) => '${_nameOf(stub)}.cura';

  static String _nameOf(String stub) => stub.substring(0, stub.lastIndexOf('.'));

  /// Ids a module may have: not a folder the archive keeps for itself.
  static bool _isModuleId(String id) =>
      RegExp(r'^[a-z][a-z0-9-]{0,63}$').hasMatch(id) && !const {'score', 'media', 'modules'}.contains(id);

  /// [entry], one of module [id]'s files: under `<id>/`, where a Curator that keeps the module
  /// unread keeps them with it ([ForeignModule]); anywhere else one would be lost there, or be
  /// taken for another's.
  static String _own(String id, String entry) =>
      entry.length > id.length + 1 && entry.startsWith('$id/') ? entry : throw StateError('The $id module’s file $entry is not under $id/.');

  /// Writes a zip at [path] by [body], without ever leaving half a file there: into a file of
  /// the save's own beside it (`<path>.<pid>-<random>.saving`, made for it alone, the name cut
  /// short where the whole would be longer than a name may be: [_savingStem]; those that saves
  /// cut off left there a day ago removed first: [_sweep]), put on the
  /// disk through the handle that wrote it, then moved in only as it was written. Two saves of
  /// one file at once (two Curators on it, two computers on a shared folder) each write their
  /// own: neither writes into the other's, nor removes it as it fails. [body] adds the entries,
  /// and the files it opens to read go in the list it is given, to be closed once the zip is
  /// written. When anything fails, each of those is let go on its own and the half-written file
  /// removed, and the failure thrown on. [over]: the file it replaces, as last read or written
  /// there; another found in its place as it is moved in (put there meanwhile, by another
  /// Curator or a sync folder) is left, and [ChangedOnDisk] thrown. What the file it replaces
  /// keeps of its own is kept ([FileNative.keepMarks]), and a link to it stays one: the file it
  /// leads to is written. Returns the file written's size and time, as it was moved in.
  static ({int size, DateTime modified}) writeFile(String path, void Function(ZipEncoder zip, List<InputFileStream> opened) body,
      {({int size, DateTime modified})? over}) {
    final to = _through(path);
    _sweep(to);
    final temp = File('${_savingStem(to)}.$pid-${Random.secure().nextInt(1 << 32).toRadixString(16)}.saving')..createSync(recursive: true, exclusive: true);
    final _Saving file;
    try {
      file = _Saving(temp.openSync(mode: FileMode.writeOnly));
    } catch (_) {
      _letGo(temp.deleteSync);
      rethrow;
    }
    final out = OutputFileStream.withFileHandle(file);
    // zlib's default level: ZipEncoder's own (1) is no faster here and makes a score 60 % bigger;
    // the best (9) takes twice as long for a few percent.
    final zip = ZipEncoder()..startEncode(out, level: DeflateLevel.defaultCompression);
    final opened = <InputFileStream>[];
    try {
      body(zip, opened);
      zip.endEncode();
      // On the disk before it takes the project's place: a power cut or a crash after the rename
      // could otherwise leave the name on an empty or partly written file, the old one gone.
      file.flush();
      out.closeSync();
      for (final s in opened) {
        s.closeSync();
      }
      if (over != null) {
        final there = FileStat.statSync(to);
        if (there.type == FileSystemEntityType.file && (there.size != over.size || there.modified != over.modified)) throw const ChangedOnDisk();
      }
      if (FileStat.statSync(to).type == FileSystemEntityType.file) FileNative.keepMarks(to, temp.path);
      FileNative.putOnDisk(temp.path); // past the drive's cache too, where macOS's fsync leaves it
      // Not one gone meanwhile, nor another in its place.
      final wrote = FileStat.statSync(temp.path);
      if (wrote.type != FileSystemEntityType.file || wrote.size != out.length) throw FileSystemException('It changed as it was saved', to);
      temp.renameSync(to);
      return (size: wrote.size, modified: wrote.modified);
    } catch (_) {
      // Each let go on its own: closing a file that couldn't be written fails again (the bytes it
      // couldn't write are still waiting), and the rest must go all the same.
      _letGo(out.closeSync);
      for (final s in opened) {
        _letGo(s.closeSync);
      }
      _letGo(() {
        if (temp.existsSync()) temp.deleteSync();
      });
      rethrow;
    }
  }

  /// [path] as the name of a save's own file beside it begins ([writeFile]): its name cut, where
  /// it must be, to leave room for what follows (`.<pid>-<random>.saving`, 27 characters at most)
  /// in 255 bytes of UTF-8, as long as a name may be on Linux (on macOS and Windows 255 characters,
  /// never more than its bytes).
  static String _savingStem(String path) {
    final (folder, name) = _split(path);
    final runes = name.runes.toList();
    var kept = runes.length;
    while (kept > 0 && utf8.encode(String.fromCharCodes(runes.take(kept))).length > 255 - 27) {
      kept--;
    }
    return folder + String.fromCharCodes(runes.take(kept));
  }

  /// The file [path] leads to where it is a link (one that leads nowhere: itself, made a file).
  static String _through(String path) {
    try {
      return FileSystemEntity.isLinkSync(path) ? File(path).resolveSymbolicLinksSync() : path;
    } on FileSystemException {
      return path;
    }
  }

  /// [path]'s folder as it is written there, with its separator ('' for none), and its name.
  static (String, String) _split(String path) {
    final cut = math.max(path.lastIndexOf('/'), Platform.isWindows ? path.lastIndexOf(r'\') : -1) + 1;
    return (path.substring(0, cut), path.substring(cut));
  }

  /// Removes what saves of [path] cut off (a crash, the app quit by force, the power gone) left
  /// beside it: their own files ([writeFile]; `<path>.saving` before 0.11) untouched for a day. One
  /// a save is writing is written to all along; a file of any other name is left.
  static void _sweep(String path) => _letGo(() {
        final (folder, name) = _split(path);
        final ours = RegExp('^${RegExp.escape(_split(_savingStem(path)).$2)}\\.\\d+-[0-9a-f]+\\.saving\$'), dayAgo = DateTime.now().subtract(const Duration(days: 1));
        for (final file in Directory(folder.isEmpty ? '.' : folder).listSync(followLinks: false).whereType<File>()) {
          final (_, left) = _split(file.path);
          if ((ours.hasMatch(left) || left == '$name.saving') && file.statSync().modified.isBefore(dayAgo)) _letGo(file.deleteSync);
        }
      });

  /// Does [step] of a clean-up after a failure, which may fail too: the failure first met is the
  /// one to tell.
  static void _letGo(void Function() step) {
    try {
      step();
    } catch (_) {
      // (Gone as far as it could.)
    }
  }

  /// What a file in CuraScript says first, written anew.
  static const _heading = ['Written by Curator, in CuraScript: what the file is, then each of its modules.'];

  /// The file in CuraScript: what it is, [fields] (a project's score and media), and [state] as
  /// [modules] write it, their files to [files] (none: left out), its foreign modules as they came;
  /// written over its text as the user last had it ([ProjectState.text]), kept wherever it still
  /// says the same ([CuraData.merge]).
  static String text(ProjectState state,
      {required String mimeType, required List<ProjectModule> modules, Map<String, Object?> fields = const {}, ModuleFileWriter? files}) {
    final written = <CuraModule>[];
    for (final m in modules) {
      if (!_isModuleId(m.id)) throw StateError('${m.id} is not a module’s id.');
      if (state.foreign.containsKey(m.id)) continue; // a newer version's, kept (below)
      final data = m.write(state, (entry, bytes, {compress = true}) => files?.call(_own(m.id, entry), bytes, compress: compress));
      written.add((id: m.id, version: m.versionOf(state), optional: m.optional, data: data));
    }
    for (final MapEntry(key: id, value: f) in state.foreign.entries) {
      written.add((id: id, version: f.version, optional: true, data: f.json));
    }
    return CuraData.merge(state.text, {'format': mimeType, 'layout': layout, 'writer': writer, ...fields}, modules: written, heading: _heading);
  }

  /// Adds the mimetype, the stubs (`project.json`, `manifest.json`) older Curators read, and the
  /// file in CuraScript ([text]), with the modules' files and the foreign modules' as they came.
  static void write(ZipEncoder zip, ProjectState state,
      {required String mimeType, required String stub, required List<ProjectModule> modules, Map<String, Object?> fields = const {}}) {
    final files = <ArchiveFile>[];
    void addFile(String entry, Uint8List bytes, {bool compress = true}) =>
        files.add(ArchiveFile.bytes(entry, bytes)..compression = compress ? CompressionType.deflate : CompressionType.none);
    final document = text(state, mimeType: mimeType, modules: modules, fields: fields, files: addFile);
    for (final f in state.foreign.values) {
      for (final MapEntry(key: entry, value: bytes) in f.files.entries) {
        addFile(entry, bytes);
      }
    }
    zip.add(ArchiveFile.noCompress('mimetype', mimeType.length, ascii.encode(mimeType)));
    zip.add(ArchiveFile.string(stub, jsonEncode({'format': mimeType, 'version': stubVersion})));
    zip.add(ArchiveFile.string(_manifest, jsonEncode({'format': mimeType, 'layout': layout})));
    // No more than a project may unpack to as it opens: one written bigger couldn't be opened again.
    final documentBytes = utf8.encode(document);
    if (documentBytes.length > _maxDocumentBytes) {
      throw WordsFormatException(Words('The project is too big to save: {size} MB of score and edits, at most {most} MB.',
          {'size': '${(documentBytes.length / (1 << 20)).ceil()}', 'most': '${_maxDocumentBytes >> 20}'}));
    }
    zip.add(ArchiveFile.bytes(documentOf(stub), documentBytes));
    files.forEach(zip.add);
  }

  /// [archive] read, in whichever layout a Curator wrote it: of [mimeType]'s kind (else
  /// [notOurs]) and a layout this build reads (else [newer]). Its [fields] besides its modules
  /// (a project's kind, score and recordings), its [state] as [modules] read it, and its
  /// [layout] (one before this build's: a save writes it anew, which the build that wrote it
  /// can't read).
  ///
  /// Each module's data is brought from the version it was written in to the one here
  /// ([ProjectModule.upgrade]). A module this build can't read (unknown, or a newer version of
  /// one) stops it ([newer]), unless the file says it may go unread: then it is kept as it came
  /// ([ProjectState.foreign]) when [keepForeign]. Throws a [FormatException] saying what is wrong.
  static ({JsonReader fields, ProjectState state, int layout}) load(Archive archive,
      {required String mimeType,
      required String stub,
      required List<ProjectModule> modules,
      required String notOurs,
      required String newer,
      bool keepForeign = true}) {
    final known = {for (final m in modules) m.id: m};
    final _Listing listing;
    if (archive.findFile(_manifest) case final manifest?) {
      final stubbed = _json(manifest, 'manifest', notOurs: notOurs);
      if (stubbed.string('format') != mimeType) throw FormatException(notOurs);
      final layout = stubbed.number('layout')?.toInt() ?? 0;
      if (layout > ProjectArchive.layout) throw FormatException(newer);
      listing = layout < 3 ? _layout2(archive, stubbed) : _layout3(archive, stub, mimeType: mimeType, notOurs: notOurs, newer: newer);
    } else {
      listing = _layout1(archive, stub, known, mimeType: mimeType, notOurs: notOurs, newer: newer);
    }

    final jsons = <String, Object?>{};
    final foreign = <String, ForeignModule>{};
    var foreignBytes = 0;
    Uint8List take(ArchiveFile file) {
      final bytes = ZipEntries.read(file, limit: _maxForeignBytes - foreignBytes);
      foreignBytes += bytes.length;
      return bytes;
    }

    // A layout 2 module's JSON (too big said as such, not as JSON that isn't).
    Object? decoded(String id, ArchiveFile? file) {
      if (file == null) throw FormatException('The project is damaged: modules/$id.json is missing.');
      final bytes = ZipEntries.read(file, limit: _maxJsonBytes);
      try {
        return jsonDecode(utf8.decode(bytes));
      } on FormatException {
        throw FormatException('The project is damaged: modules/$id.json is not JSON.');
      }
    }

    // A layout 2 module of a newer build's, as it came; null where it isn't what CuraScript
    // can write again as a module's (fields, of JSON's values no deeper than it reads), which
    // nothing here needs: kept, it would be a project saved that can't be opened again.
    Object? kept(ArchiveFile file) {
      final bytes = take(file);
      try {
        return switch (jsonDecode(utf8.decode(bytes))) {
          final Map<String, Object?> data when CuraData.holds(data) => data,
          _ => null,
        };
      } on FormatException {
        return null;
      }
    }

    // Each module's own files, by its id: their folder (`images/…`), found in one pass.
    Map<String, List<ArchiveFile>>? filesOf;
    for (final MapEntry(key: id, value: listed) in listing.modules.entries) {
      // (Never a newer Curator's: every Curator names its modules so.)
      if (!_isModuleId(id)) throw FormatException('The project is damaged: “$id” isn’t a module’s name.');
      final module = known[id];
      if (module == null || listed.version > module.version) {
        if (!listed.optional) throw FormatException(newer);
        if (keepForeign && CuraData.isVersion(listed.version) && (listed.data != null || listed.file != null)) {
          if (listed.data ?? kept(listed.file!) case final Map<String, Object?> data) {
            filesOf ??= _byFolder(archive);
            foreign[id] = ForeignModule(version: listed.version, json: data, files: {
              for (final f in filesOf[id] ?? const <ArchiveFile>[]) f.name: take(f),
            });
          }
        }
        continue;
      }
      jsons[id] = module.upgrade(listed.data ?? decoded(id, listed.file), listed.version);
    }

    var state = const ProjectState();
    for (final m in modules) {
      state = m.read(JsonReader(jsons[m.id], m.id), state, (entry, {required limit}) => switch (archive.findFile(_own(m.id, entry))) {
            final f? when f.isFile => ZipEntries.read(f, limit: limit),
            _ => null,
          });
    }
    return (fields: listing.fields, state: state.copyWith(foreign: foreign, text: () => listing.text), layout: listing.layout);
  }

  /// Layout 1, before modules ([LegacyProject]: Curator 0.6.1 and before): the stub held all of
  /// it, its edits in one `state`, dealt out here to the modules that hold them now ([known]'s),
  /// each in its first version.
  static _Listing _layout1(Archive archive, String stub, Map<String, ProjectModule> known,
      {required String mimeType, required String notOurs, required String newer}) {
    final fields = _json(archive.findFile(stub) ?? (throw FormatException(notOurs)), _nameOf(stub), notOurs: notOurs);
    if (fields.string('format') != mimeType) throw FormatException(notOurs);
    // One past the last format with no manifest beside it is a later layout's, its manifest lost.
    final version = fields.number('version')?.toInt() ?? 0;
    if (version > LegacyProject.lastVersion) throw FormatException(newer);
    return (
      fields: fields,
      layout: 1,
      text: null,
      modules: {
        for (final MapEntry(key: id, value: data) in LegacyProject.modules(fields.map('state'), version).entries)
          if (known.containsKey(id)) id: (version: LegacyProject.moduleVersion, optional: false, data: data, file: null),
      },
    );
  }

  /// Layout 2 (Curator 0.7 to 0.11.0-beta1): [manifest] has the fields and lists the modules,
  /// each one's version and whether it may go unread; each one's data is `modules/<id>.json`,
  /// read when it is wanted.
  static _Listing _layout2(Archive archive, JsonReader manifest) {
    final listed = manifest.child('modules');
    return (
      fields: manifest,
      layout: 2,
      text: null,
      modules: {
        for (final id in manifest.map('modules').keys)
          id: (
            version: listed.child(id).number('version', required: true)!.toInt(),
            optional: listed.child(id).boolean('optional') == true,
            data: null,
            file: archive.findFile('modules/$id.json'),
          ),
      },
    );
  }

  /// Layout 3: the file in CuraScript ([documentOf] [stub]) has the fields, then the modules.
  static _Listing _layout3(Archive archive, String stub, {required String mimeType, required String notOurs, required String newer}) {
    final name = documentOf(stub);
    final file = archive.findFile(name) ?? (throw FormatException('The project is damaged: $name is missing.'));
    // (Too big is said as ZipEntries says it, in the interface's language; not as damage.)
    final bytes = ZipEntries.read(file, limit: _maxDocumentBytes);
    final String text;
    final CuraDocument document;
    try {
      document = CuraData.read(text = utf8.decode(bytes));
    } on FormatException catch (e) {
      throw FormatException('The project is damaged: $name, ${e.message}');
    }
    final fields = JsonReader(document.fields, _nameOf(stub));
    if (fields.string('format') != mimeType) throw FormatException(notOurs);
    if ((fields.number('layout') ?? 0) > layout) throw FormatException(newer);
    return (
      fields: fields,
      layout: 3,
      text: text,
      modules: {
        for (final m in document.modules) m.id: (version: m.version, optional: m.optional, data: m.data, file: null),
      },
    );
  }

  /// [file]'s JSON object, [where] its name in a message; [notOurs] for anything else.
  static JsonReader _json(ArchiveFile file, String where, {required String notOurs}) {
    final bytes = ZipEntries.read(file, limit: _maxJsonBytes);
    try {
      if (jsonDecode(utf8.decode(bytes)) case final Map<String, Object?> json) return JsonReader(json, where);
    } on FormatException {
      // (Below.)
    }
    throw FormatException(notOurs);
  }

  /// [archive]'s files by the folder they are in (`images/a.png` in `images`); none at the top.
  static Map<String, List<ArchiveFile>> _byFolder(Archive archive) {
    final out = <String, List<ArchiveFile>>{};
    for (final f in archive.files) {
      final slash = f.name.indexOf('/');
      if (f.isFile && slash > 0) (out[f.name.substring(0, slash)] ??= []).add(f);
    }
    return out;
  }
}

/// What a file says it is and holds besides its modules, the layout it is in, and its modules by
/// id in the file's order: each one's version, whether it may go unread, and its data (read
/// already) or, in layout 2, its JSON's entry (read when it is wanted).
typedef _Listing = ({
  JsonReader fields,
  int layout,

  /// The file in CuraScript as it was read (layout 3).
  String? text,
  Map<String, ({int version, bool optional, Map<String, Object?>? data, ArchiveFile? file})> modules,
});

/// The file a save writes ([ProjectArchive.writeFile]), as [OutputFileStream] writes it: open on
/// the handle the save made, which puts it on the disk ([flush]) before it is moved in. Another
/// opened by its name could be a new, empty one, should this one be gone meanwhile.
class _Saving extends AbstractFileHandle {
  _Saving(this._file);

  final RandomAccessFile _file;
  var _open = true;
  var _position = 0;

  /// Puts what is written on the disk.
  void flush() => _file.flushSync();

  @override
  int get position => _position;

  @override
  set position(int p) {
    _file.setPositionSync(p);
    _position = p;
  }

  @override
  int get length => _file.lengthSync();

  @override
  bool get isOpen => _open;

  @override
  Future<void> close() async => closeSync();

  @override
  void closeSync() {
    if (!_open) return;
    _open = false;
    _file.closeSync();
  }

  @override
  int readInto(Uint8List buffer, [int? length]) => throw UnsupportedError('A save only writes.');

  @override
  void writeFromSync(List<int> buffer, [int start = 0, int? end]) {
    _file.writeFromSync(buffer, start, end);
    _position += (end ?? buffer.length) - start;
  }
}
