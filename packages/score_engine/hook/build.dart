// Builds the native engine (Verovio + recording bridge) with CMake and bundles it
// with the app, beside PDFium (fetched once, a release of bblanchon/pdfium-binaries, checked
// by its SHA-256), which opens PDF scores. Runs automatically during `flutter run`, `flutter build` and `flutter test`.
// CMake builds in parallel and incrementally: the first build takes a few minutes,
// later ones only recompile what changed.

import 'dart:io';

import 'package:archive/archive.dart';
import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    final code = input.config.code;
    final os = code.targetOS;
    final arch = code.targetArchitecture;

    final source = input.packageRoot.resolve('src/');
    _checkPatched(input.packageRoot);
    // Shared across hook runs so incremental builds survive `flutter clean` of the app.
    final buildDir = input.outputDirectoryShared.resolve('cmake-${os.name}-${arch.name}/');
    final cmake = _findCMake();

    await _run(cmake, [
      '-S', source.toFilePath(),
      '-B', buildDir.toFilePath(),
      '-DCMAKE_BUILD_TYPE=Release',
      if (os == OS.macOS) ...[
        '-DCMAKE_OSX_ARCHITECTURES=${arch == Architecture.arm64 ? 'arm64' : 'x86_64'}',
        // The whole version (12.0, not 12); AppleVersion's toString isn't one.
        '-DCMAKE_OSX_DEPLOYMENT_TARGET=${code.macOS.deploymentVersion.major}.${code.macOS.deploymentVersion.minor}',
      ],
      if (os == OS.windows) ...['-A', arch == Architecture.arm64 ? 'ARM64' : 'x64'],
    ]);
    await _run(cmake, [
      '--build', buildDir.toFilePath(),
      '--config', 'Release',
      '--parallel', '${Platform.numberOfProcessors}',
    ]);

    final library = switch (os) {
      OS.windows => buildDir.resolve('Release/score_engine.dll'),
      _ => buildDir.resolve(os.dylibFileName('score_engine')),
    };
    output.assets.code.add(CodeAsset(
      package: input.packageName,
      name: 'src/native/bindings.dart',
      linkMode: DynamicLoadingBundled(),
      file: library,
    ));

    output.assets.code.add(CodeAsset(
      package: input.packageName,
      name: 'src/native/pdfium.dart',
      linkMode: DynamicLoadingBundled(),
      file: await _pdfium(input.outputDirectoryShared, os, arch),
    ));

    // Re-run the hook when the bridge, the font measuring, the frames' pixels, the build script or our Verovio
    // patches change.
    // Verovio itself is pinned.
    for (final file in ['CMakeLists.txt', 'verovio_bridge.cpp', 'verovio_bridge.h', 'font_metrics.cpp', 'frame_pixels.cpp', 'stb_truetype.h']) {
      output.dependencies.add(source.resolve(file));
    }
    for (final patch in _patches(input.packageRoot)) {
      output.dependencies.add(patch.uri);
    }
  });
}

/// PDFium's release, and each build's SHA-256 (its .tgz as published).
const _pdfiumRelease = 'chromium/8193';
const _pdfiumBuilds = {
  'mac-arm64': 'c300f2e27aa33b08d68ca0170491a0d99197eea932f63b817d57745d0ab22ca0',
  'mac-x64': '01d8ffa1fb48a26ce0a397a10f2e2190be2dafeac66342521e57c9752a4e7cf0',
  'win-x64': '7af887b8d1644395b5b2f536c67e58c8901e6cd5d3ae78b6d1aa94e6cb92017f',
  'win-arm64': 'dc7a249524db527c22bf31158e9ff02374396ed2da6783d85dae7073e92d198e',
  'linux-x64': '36c4e0662cd8189e43a67632dc39ed895ff80d68d51213058f17cc2d186845d3',
  'linux-arm64': 'b1277515589da87eff56325f56cbd2cf1c7e5a0cf9ab5ef82af46f3690d36792',
};

/// PDFium's library for [os] on [arch], fetched into [shared] the first time (and kept there,
/// as the CMake build is), refused unless its archive is the one published.
Future<Uri> _pdfium(Uri shared, OS os, Architecture arch) async {
  final platform = switch (os) {
    OS.macOS => 'mac',
    OS.windows => 'win',
    OS.linux => 'linux',
    _ => throw UnsupportedError('No PDFium for $os'),
  };
  final build = '$platform-${arch == Architecture.arm64 ? 'arm64' : 'x64'}';
  final hash = _pdfiumBuilds[build] ?? (throw UnsupportedError('No PDFium for $build'));
  final (member, name) = switch (os) {
    OS.windows => ('bin/pdfium.dll', 'pdfium.dll'),
    OS.macOS => ('lib/libpdfium.dylib', 'libpdfium.dylib'),
    _ => ('lib/libpdfium.so', 'libpdfium.so'),
  };
  final library = shared.resolve('pdfium-${_pdfiumRelease.replaceAll('/', '-')}/$build/$name');
  final file = File.fromUri(library);
  if (file.existsSync()) return library;
  final url = Uri.parse('https://github.com/bblanchon/pdfium-binaries/releases/download/'
      '${Uri.encodeComponent(_pdfiumRelease)}/pdfium-$build.tgz');
  final client = HttpClient();
  final List<int> bytes;
  try {
    final response = await (await client.getUrl(url)).close();
    if (response.statusCode != 200) throw Exception('Couldn’t fetch PDFium ($url): HTTP ${response.statusCode}');
    bytes = [for (final chunk in await response.toList()) ...chunk];
  } finally {
    client.close();
  }
  if (sha256.convert(bytes).toString() != hash) throw Exception('PDFium from $url isn’t the build expected (SHA-256)');
  final entry = TarDecoder().decodeBytes(GZipDecoder().decodeBytes(bytes)).findFile(member) ??
      (throw Exception('$url has no $member'));
  file.parent.createSync(recursive: true);
  final part = File('${file.path}.part')..writeAsBytesSync(entry.content);
  part.renameSync(file.path);
  return library;
}

List<File> _patches(Uri packageRoot) {
  final dir = Directory.fromUri(packageRoot.resolve('../../patches/'));
  if (!dir.existsSync()) return const [];
  return dir.listSync().whereType<File>().where((f) => f.path.endsWith('.patch')).toList();
}

/// Verovio has to be patched with every patch as it is now (`make setup` does it and leaves a
/// stamp); building unpatched sources would quietly lose what the patches fix.
void _checkPatched(Uri packageRoot) {
  final stamp = File.fromUri(packageRoot.resolve('third_party/verovio/.curated-score-patched'));
  final stale = !stamp.existsSync() ||
      _patches(packageRoot).any((p) => p.lastModifiedSync().isAfter(stamp.lastModifiedSync()));
  if (stale) {
    throw Exception('Verovio is missing our patches (or they changed since). Run `make setup` at the repository root.');
  }
}

String _findCMake() {
  final candidates = [
    '/opt/homebrew/bin/cmake',
    '/usr/local/bin/cmake',
    '/Applications/CMake.app/Contents/bin/cmake',
    '/usr/bin/cmake',
  ];
  for (final path in candidates) {
    if (File(path).existsSync()) return path;
  }
  return 'cmake'; // rely on PATH (Windows: Visual Studio ships one)
}

Future<void> _run(String executable, List<String> arguments) async {
  final result = await Process.run(executable, arguments, runInShell: Platform.isWindows);
  if (result.exitCode != 0) {
    throw Exception('$executable ${arguments.join(' ')} failed (${result.exitCode}):\n'
        '${result.stdout}\n${result.stderr}');
  }
}
