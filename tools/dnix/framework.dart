// Package the two dnix outputs for a local macOS test. Leave the Flutter
// plugin's checked-in framework alone.
import 'dart:io';

import '../dart/create_framework.dart';
import '../dart/util.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('Usage: dart tools/dnix/framework.dart <dnix-output-dir>');
    exitCode = 64;
    return;
  }
  final output = Directory(args.single).absolute;
  final frameworks = '${output.path}/Frameworks';
  const name = 'MoneroWallet';
  final framework = '$frameworks/$name.framework';
  if (await Directory(framework).exists()) {
    throw StateError(
      '$framework already exists. Use a fresh output directory.',
    );
  }

  final scratch = await Directory.systemTemp.createTemp('dnix-macos-');
  final current = Directory.current;
  try {
    final universal = '${scratch.path}/$name.dylib';
    const library = 'libmonero_libwallet2_api_c.dylib';
    await runAsync('lipo', [
      '-create',
      '${output.path}/aarch64-apple-darwin/$library',
      '${output.path}/x86_64-apple-darwin/$library',
      '-output',
      universal,
    ]);
    await createFramework(
      frameworkName: name,
      pathToDylib: universal,
      targetDirFrameworks: frameworks,
    );
    // Updating the install name invalidates the linker's signature.
    await runAsync('codesign', [
      '--force',
      '--sign',
      '-',
      '--timestamp=none',
      framework,
    ]);
    await runAsync('codesign', ['--verify', '--strict', framework]);
  } finally {
    Directory.current = current;
    await scratch.delete(recursive: true);
  }
}
