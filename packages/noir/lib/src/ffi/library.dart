import 'dart:ffi';
import 'dart:io' show File, Platform;

import 'package:meta/meta.dart';

import 'native_symbols.dart';

const _overrideVariable = 'OPENTUI_LIBRARY_PATH';

/// The platforms Noir bundles an OpenTUI library for.
///
/// These are the targets of `native_manifest.json`. The build hook registers
/// no native asset for any other platform.
@internal
@visibleForTesting
const Set<Abi> bundledOpenTuiAbis = {
  Abi.macosArm64,
  Abi.macosX64,
  Abi.linuxArm64,
  Abi.linuxX64,
  Abi.windowsArm64,
  Abi.windowsX64,
};

/// Decides [OpenTuiNativeLibrary.isAvailable] from the facts of a process.
@internal
@visibleForTesting
bool openTuiLibraryIsAvailable({
  required Abi abi,
  required String? overridePath,
}) =>
    (overridePath != null && overridePath.isNotEmpty) ||
    bundledOpenTuiAbis.contains(abi);

/// Opens the OpenTUI native symbols.
final class OpenTuiNativeLibrary {
  OpenTuiNativeLibrary._();

  static final OpenTuiNativeSymbols _symbols = _openValidatedForProcess();

  /// Returns ABI-validated native symbols for the bundled asset or dev override.
  static OpenTuiNativeSymbols open() => _symbols;

  /// Whether this process has a native library for [open] to use.
  ///
  /// True on a platform Noir bundles a library for, and wherever the
  /// development override names one. On any other platform every native call
  /// can only fail. This loads nothing, so it does not show that a library
  /// which exists is compatible with the running system.
  static bool get isAvailable => openTuiLibraryIsAvailable(
    abi: Abi.current(),
    overridePath: Platform.environment[_overrideVariable],
  );

  static OpenTuiNativeSymbols _openValidatedForProcess() {
    final envPath = Platform.environment[_overrideVariable];
    if (envPath != null && envPath.isNotEmpty) {
      return _openOverride(envPath);
    }

    return BundledOpenTuiNativeSymbols();
  }

  static OpenTuiNativeSymbols _openOverride(String path) {
    if (!File(path).existsSync()) {
      throw OpenTuiLibraryLoadException(
        'OPENTUI_LIBRARY_PATH points to a file that does not exist: $path',
      );
    }

    try {
      return LookupOpenTuiNativeSymbols(DynamicLibrary.open(path));
    } catch (error) {
      throw OpenTuiLibraryLoadException(
        'Failed to load OPENTUI_LIBRARY_PATH=$path: $error',
      );
    }
  }
}

/// Thrown when the explicit development native-library override cannot load.
final class OpenTuiLibraryLoadException implements Exception {
  /// Creates a library load exception.
  const OpenTuiLibraryLoadException(this.message);

  /// Failure details.
  final String message;

  @override
  String toString() =>
      'Could not load OpenTUI native library.\n'
      '$message\n'
      'Run dart pub get so hook/build.dart can resolve the verified package '
      'asset, or set OPENTUI_LIBRARY_PATH to a matching development build.';
}
