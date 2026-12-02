import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:noir/src/ffi/library.dart';
import 'package:test/test.dart';

void main() {
  group('openTuiLibraryIsAvailable', () {
    test('is true on every platform Noir bundles a library for', () {
      for (final abi in bundledOpenTuiAbis) {
        expect(
          openTuiLibraryIsAvailable(abi: abi, overridePath: null),
          isTrue,
          reason: '$abi',
        );
      }
    });

    test('is false on a platform with no bundled library', () {
      for (final abi in <Abi>[
        Abi.linuxArm,
        Abi.linuxIA32,
        Abi.linuxRiscv32,
        Abi.linuxRiscv64,
        Abi.windowsIA32,
        Abi.androidArm64,
        Abi.iosArm64,
      ]) {
        expect(
          openTuiLibraryIsAvailable(abi: abi, overridePath: null),
          isFalse,
          reason: '$abi',
        );
        expect(
          openTuiLibraryIsAvailable(abi: abi, overridePath: ''),
          isFalse,
          reason: '$abi with an empty override',
        );
      }
    });

    test('is true wherever the development override names a library', () {
      expect(
        openTuiLibraryIsAvailable(
          abi: Abi.linuxArm,
          overridePath: '/opt/opentui/libopentui.so',
        ),
        isTrue,
      );
    });

    test('names the platforms of the native manifest, and no others', () {
      final manifest =
          jsonDecode(File('native_manifest.json').readAsStringSync())
              as Map<String, Object?>;
      final assets = manifest['assets']! as Map<String, Object?>;

      expect({
        for (final abi in bundledOpenTuiAbis) '$abi'.replaceAll('_', '-'),
      }, assets.keys.toSet());
    });
  });

  test('this process has a library to open', () {
    expect(OpenTuiNativeLibrary.isAvailable, isTrue);
  });
}
