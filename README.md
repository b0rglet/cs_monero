# `cs_monero`
[![melos](https://img.shields.io/badge/maintained%20with-melos-f700ff.svg?style=flat-square)](https://github.com/invertase/melos)

A [Melos](https://github.com/invertase/melos) monorepo for the
[`cs_monero` package](https://pub.dev/packages/cs_monero), 
the [`cs_monero_flutter_libs` package](https://pub.dev/packages/cs_monero), and their dependencies.

# About
- A simplified Flutter/Dart Monero wallet library.
- Depends on https://github.com/MrCyjaneK/monero_c/
- Abstracts the wallet2 spaghetti.
- Refactored and organized version of flutter_libmonero based on
  https://github.com/cypherstack/flutter_libmonero/tree/heavy-refactor.

## Getting started
[Install Melos](https://melos.invertase.dev/~melos-latest/getting-started) (`dart pub global activate melos`) and 
run `melos bootstrap` (or `melos bs`) in this root directory to get started.

## Build libraries from source (optional but recommended)
By default, `cs_monero_flutter_libs` will automatically include and download the
appropriate platform-specific binaries when you run `flutter pub get`.  Use
these at your own risk.  For windows building see building notes before 
proceeding.  To build the libraries yourself:

1. Add this repo as a git submodule to your project and add `cs_monero`and 
   `cs_monero_flutter_libs` to your pubspec.yaml as relative/path dependencies. 
   If you're migrating from `flutter_libmonero` to `cs_monero`, also add `compat`.
2. Install [Melos](https://pub.dev/packages/melos)
   (`dart pub global activate melos`) and run `melos bootstrap` (or `melos bs`).
3. Build the platform you want using one of the following commands:
   - `melos build:android`
   - `melos build:ios`
   - `melos build:linux`
   - `melos build:macos`
   - `melos build:windows`
4. Run `melos copyLibs` to copy the binaries to where Flutter can find them.

### Build and test the Monero library with dnix

The [dnix recipe](cs_monero/dnix.json) pins the native sources and builds
dependencies with `monero_c/contrib/depends`. It leaves the shipped Flutter
packages alone. The macOS builds target macOS 12 or later.

Start at the repository root with Nix flakes, Xcode 27.0 (27A266a) and
Dart installed. Build Apple Silicon first, then add Intel to the same
output directory.

```sh
cd cs_monero
dart pub get
out=../built_outputs/dnix-cxx
lib=libmonero_libwallet2_api_c.dylib
nix develop .#apple --command dnix-apple-build "$out" aarch64-apple-darwin
dart tool/dnix_smoke.dart "$out/aarch64-apple-darwin/$lib"
nix develop .#apple --command dnix-apple-build "$out" x86_64-apple-darwin
```

The offline smoke test checks every symbol used by the Dart bindings,
round-trips a wallet amount and asks the wallet manager about a missing
wallet in an empty directory. Run it with the Intel dylib and an x86_64
Dart SDK to test Intel. To check reproducibility, build the same targets in
another fresh directory and compare the two `SHA256SUMS.apple` files.

To test a sibling dnix checkout, add
`--override-input dnix "git+file://$(cd ../../dnix && pwd)"` before
`--command`. This leaves [flake.lock](cs_monero/flake.lock) intact.

To package both architectures for local testing, continue in `cs_monero/`.

```sh
dart ../tools/dnix/framework.dart "$out"
dart tool/dnix_smoke.dart "$out/Frameworks/MoneroWallet.framework/MoneroWallet"
```

The packaging tool signs the framework ad hoc and leaves the two original
dylibs intact. It expects a fresh framework destination.

#### Check all eight targets

From `cs_monero/` on a Mac, run these commands with Nix flakes, the Xcode
version above and `jq`. The Apple command builds both macOS architectures
and the arm64 iOS device library. The Nix build covers Linux x86_64,
Windows x86_64 and Android arm64, armv7 and x86_64.

```sh
out=../built_outputs/dnix-all
nix develop .#apple --command dnix-apple-build "$out"
pure=$(nix build --no-link --print-out-paths .#all)
jq -r '.files | to_entries[] | "\(.value)  ./\(.key)"' dnix.lock | LC_ALL=C sort > "$out/expected"
cat "$pure/SHA256SUMS" "$out/SHA256SUMS.apple" | LC_ALL=C sort | diff -u "$out/expected" -
```

An empty diff means the libraries match [dnix.lock](cs_monero/dnix.lock).
To repeat a sandboxed build from source, use `nix build --no-link --rebuild`
with the individual target, for example `.#aarch64-linux-android`. For Apple
targets, repeat the Apple command with a fresh output directory.

The iOS deployment target is 13.0. Xcode 27 warns that its libc++ no longer
supports versions before iOS 15. Check compatibility on the intended devices
before shipping.

### Building notes
- This repo's build scripts are just wrappers around `monero_c`'s build scripts.
  For details and requirements see https://github.com/MrCyjaneK/monero_c/
- To do a clean/fresh build, just the delete the top level `build` dir.
- Windows: Builds have been tested on Windows 11 with Ubuntu 24.04 in WSL2.  Do 
  not install Flutter via Snap, follow one of these guides instead:
  https://docs.flutter.dev/get-started/install/linux/desktop
- Windows: Due to path handling in a makefile in monero_c, the WSL `PATH` cannot contain spaces or brackets.  To work around this, run `melos prepareMoneroC` and then `export PATH=$(echo "$PATH" | tr ':' '\n' | grep -v '[ ()]' | paste -sd:)` before running `melos build:windows`.

## TODO
- Tests? (at least what is possible)
- Accounts API?
- Use FFI project skeleton for libs vs Platform Plugin?
- Cleaner/more user friendly API