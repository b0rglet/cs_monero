// Run with the native Dart SDK, without a Flutter app or a daemon.
import 'dart:ffi';
import 'dart:io';

import 'package:cs_monero/src/ffi_bindings/generated_bindings_monero.g.dart';
import 'package:ffi/ffi.dart';

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('Usage: dart tool/dnix_smoke.dart <library>');
    exitCode = 64;
    return;
  }
  final library = DynamicLibrary.open(File(args.single).absolute.path);
  // FFIgen looks symbols up lazily. Check the rest of the API as well as
  // the functions actually called below.
  final source = File.fromUri(
    Platform.script
        .resolve('../lib/src/ffi_bindings/generated_bindings_monero.g.dart'),
  ).readAsStringSync();
  final symbols = RegExp(r'''['"](MONERO_\w+)['"]''')
      .allMatches(source)
      .map((match) => match[1]!)
      .toSet();
  if (symbols.isEmpty) {
    throw StateError('No Monero symbols found in the generated bindings');
  }
  final missing = symbols.where((name) => !library.providesSymbol(name));
  if (missing.isNotEmpty) {
    throw StateError('Missing exports: ${missing.join(', ')}');
  }
  stdout.writeln(
    'Found all ${symbols.length} symbols used by the Dart bindings.',
  );

  final bindings = FfiMoneroC(library);
  const amount = 1250000000000;
  final text = bindings.MONERO_Wallet_displayAmount(amount);
  if (text == nullptr) {
    throw StateError('MONERO_Wallet_displayAmount returned null');
  }
  try {
    if (bindings.MONERO_Wallet_amountFromString(text) != amount ||
        bindings.MONERO_Wallet_amountFromDouble(1.25) != amount) {
      throw StateError('Unexpected result converting wallet amounts');
    }
  } finally {
    bindings.MONERO_free(text.cast());
  }
  final manager = bindings.MONERO_WalletManagerFactory_getWalletManager();
  if (manager == nullptr) {
    throw StateError('Could not load the wallet manager');
  }
  final directory = Directory.systemTemp.createTempSync('dnix-smoke-');
  try {
    using((arena) {
      final path = '${directory.path}/missing'.toNativeUtf8(allocator: arena);
      if (bindings.MONERO_WalletManager_walletExists(manager, path.cast())) {
        throw StateError('Wallet manager found a nonexistent wallet');
      }
    });
  } finally {
    directory.deleteSync();
  }
  stdout
      .writeln('Wallet amount and manager checks passed on ${Abi.current()}.');
}
