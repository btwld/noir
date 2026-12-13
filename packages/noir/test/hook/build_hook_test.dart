import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';
import 'package:test/test.dart';

import '../../hook/build.dart' as hook;

void main() {
  test('macOS JIT loads the unchanged official library in place', () async {
    await testCodeBuildHook(
      linkingEnabled: false,
      targetOS: OS.macOS,
      mainMethod: hook.main,
      check: (input, output) {
        final assets = output.assets.code;
        expect(assets, hasLength(1));
        final asset = assets.single;
        expect(asset.id, 'package:noir/${hook.openTuiNativeAssetName}');
        final linkMode = asset.linkMode;
        expect(linkMode, isA<DynamicLoadingSystem>());
        expect(asset.file, isNull);
        expect(
          File.fromUri((linkMode as DynamicLoadingSystem).uri).existsSync(),
          isTrue,
        );
      },
    );
  });

  test('JIT hook declares manifest and selected binary dependencies', () async {
    await testCodeBuildHook(
      linkingEnabled: false,
      targetOS: OS.macOS,
      mainMethod: hook.main,
      check: (input, output) {
        final arch = Architecture.current == Architecture.arm64
            ? 'arm64'
            : 'x64';

        expect(output.dependencies, [
          input.packageRoot.resolve('native_manifest.json'),
          input.packageRoot.resolve('native/macos/$arch/libopentui.dylib'),
        ]);
      },
    );
  });

  test('Linux JIT loads the unchanged official library in place', () async {
    await testCodeBuildHook(
      linkingEnabled: false,
      targetOS: OS.linux,
      mainMethod: hook.main,
      check: (input, output) {
        final assets = output.assets.code;
        expect(assets, hasLength(1));
        final asset = assets.single;
        expect(asset.id, 'package:noir/${hook.openTuiNativeAssetName}');
        final linkMode = asset.linkMode;
        expect(linkMode, isA<DynamicLoadingSystem>());
        expect(asset.file, isNull);
        expect(
          File.fromUri((linkMode as DynamicLoadingSystem).uri).existsSync(),
          isTrue,
        );
      },
    );
  });

  test('Windows JIT loads the unchanged official library in place', () async {
    await testCodeBuildHook(
      linkingEnabled: false,
      targetOS: OS.windows,
      mainMethod: hook.main,
      check: (input, output) {
        final assets = output.assets.code;
        expect(assets, hasLength(1));
        final asset = assets.single;
        expect(asset.id, 'package:noir/${hook.openTuiNativeAssetName}');
        final linkMode = asset.linkMode;
        expect(linkMode, isA<DynamicLoadingSystem>());
        expect(asset.file, isNull);
        expect(
          File.fromUri((linkMode as DynamicLoadingSystem).uri).existsSync(),
          isTrue,
        );
      },
    );
  });

  group('a target Noir ships no library for', () {
    for (final (os, architecture) in const [
      (OS.linux, Architecture.arm),
      (OS.linux, Architecture.ia32),
      (OS.linux, Architecture.riscv64),
      (OS.android, Architecture.arm64),
      (OS.iOS, Architecture.arm64),
    ]) {
      for (final linkingEnabled in const [false, true]) {
        final mode = linkingEnabled ? 'linked' : 'JIT';
        test('${os.name} ${architecture.name} $mode build registers no code '
            'asset', () async {
          await testCodeBuildHook(
            linkingEnabled: linkingEnabled,
            targetOS: os,
            targetArchitecture: architecture,
            mainMethod: hook.main,
            check: (input, output) {
              expect(output.assets.code, isEmpty);
              // The hook still reads the manifest, so it stays a dependency.
              expect(output.dependencies, [
                input.packageRoot.resolve('native_manifest.json'),
              ]);
            },
          );
        });
      }
    }

    test('has no manifest entry', () {
      final manifest = hook.NativeManifest.fromFile(
        File('native_manifest.json'),
      );
      expect(manifest.entryFor(OS.linux, Architecture.arm), isNull);
      expect(manifest.entryFor(OS.linux, Architecture.riscv64), isNull);
      expect(manifest.entryFor(OS.android, Architecture.arm64), isNull);
    });

    Future<void> runHookIn(Directory packageRoot) => testCodeBuildHook(
      linkingEnabled: false,
      targetOS: OS.linux,
      targetArchitecture: Architecture.arm,
      mainMethod: (arguments) => build(
        arguments,
        (input, output) => hook.buildOpenTuiNativeAsset(
          BuildInput({
            ...input.json,
            // With the trailing separator, so that files resolve inside it.
            'package_root': packageRoot.uri.toFilePath(),
          }),
          output,
        ),
      ),
      check: (input, output) => fail('The hook must not complete.'),
    );

    test('still fails the build when the manifest is missing', () async {
      final packageRoot = await _createTempDir('opentui_no_manifest_test_');

      await expectLater(
        runHookIn(packageRoot),
        throwsA(
          isA<hook.NativeAssetBuildException>().having(
            (error) => error.message,
            'message',
            contains(
              'Missing native manifest: '
              '${packageRoot.uri.resolve('native_manifest.json').toFilePath()}',
            ),
          ),
        ),
      );
    });

    test('still fails the build when the manifest is unreadable', () async {
      final packageRoot = await _createTempDir('opentui_bad_manifest_test_');
      File('${packageRoot.path}/native_manifest.json').writeAsStringSync('{');

      await expectLater(runHookIn(packageRoot), throwsFormatException);
    });
  });

  test('every manifest entry is a target the hook selects', () {
    // The hook maps a target to a manifest key itself. An entry it cannot
    // reach would be skipped as a target with no library.
    final manifest = hook.NativeManifest.fromFile(File('native_manifest.json'));
    for (final MapEntry(:key, value: entry) in manifest.assets.entries) {
      expect(key, '${entry.os}-${entry.arch}');
      expect(
        manifest.entryFor(
          OS.fromString(entry.os),
          Architecture.fromString(entry.arch),
        ),
        same(entry),
        reason: key,
      );
    }
  });

  group('every supported target registers its verified library', () {
    for (final (os, osName) in const [
      (OS.macOS, 'macos'),
      (OS.linux, 'linux'),
      (OS.windows, 'windows'),
    ]) {
      for (final (architecture, archName) in const [
        (Architecture.arm64, 'arm64'),
        (Architecture.x64, 'x64'),
      ]) {
        final manifest = hook.NativeManifest.fromFile(
          File('native_manifest.json'),
        );
        final entry = manifest.entryFor(os, architecture)!;

        test('$osName-$archName JIT', () async {
          await testCodeBuildHook(
            linkingEnabled: false,
            targetOS: os,
            targetArchitecture: architecture,
            mainMethod: hook.main,
            check: (input, output) {
              final library = input.packageRoot.resolve(entry.path);
              final asset = output.assets.code.single;
              expect(asset.id, 'package:noir/${hook.openTuiNativeAssetName}');
              expect(
                asset.linkMode,
                isA<DynamicLoadingSystem>().having(
                  (mode) => mode.uri,
                  'uri',
                  library,
                ),
              );
              expect(asset.file, isNull);
              expect(output.dependencies, [
                input.packageRoot.resolve('native_manifest.json'),
                library,
              ]);
              expect(
                '${sha256.convert(File.fromUri(library).readAsBytesSync())}',
                entry.sha256,
              );
            },
          );
        });

        test('$osName-$archName linked', () async {
          await testCodeBuildHook(
            linkingEnabled: true,
            targetOS: os,
            targetArchitecture: architecture,
            mainMethod: hook.main,
            check: (input, output) {
              final library = input.packageRoot.resolve(entry.path);
              final asset = output.assets.code.single;
              expect(asset.id, 'package:noir/${hook.openTuiNativeAssetName}');
              expect(asset.linkMode, isA<DynamicLoadingBundled>());
              if (os == OS.macOS) {
                final segments = asset.file!.pathSegments;
                expect(segments.sublist(segments.length - 2), [
                  'macos-$archName',
                  'libnoir.dylib',
                ]);
              } else {
                expect(asset.file, library);
              }
              expect(output.dependencies, [
                input.packageRoot.resolve('native_manifest.json'),
                library,
              ]);
            },
          );
        });
      }
    }
  });

  group('a real failure on a supported target still fails the build', () {
    Future<void> runHook(hook.NativeAssetBuildEnvironment environment) =>
        testCodeBuildHook(
          linkingEnabled: false,
          targetOS: OS.linux,
          targetArchitecture: Architecture.x64,
          mainMethod: (arguments) => build(
            arguments,
            (input, output) => hook.buildOpenTuiNativeAsset(
              input,
              output,
              environment: environment,
            ),
          ),
          check: (input, output) => fail('The hook must not complete.'),
        );

    test('a hash mismatch', () async {
      await expectLater(
        runHook(const _WrongHashEnvironment()),
        throwsA(
          isA<hook.NativeAssetIntegrityException>().having(
            (error) => error.message,
            'message',
            contains('SHA-256 mismatch'),
          ),
        ),
      );
    });

    test('a missing library', () async {
      await expectLater(
        runHook(const _MissingLibraryEnvironment()),
        throwsA(
          isA<hook.NativeAssetBuildException>().having(
            (error) => error.message,
            'message',
            contains('No bundled OpenTUI binary for linux-x64'),
          ),
        ),
      );
    });

    test('a manifest that lost the entry of a supported target', () {
      final manifest = hook.NativeManifest.fromJson({
        'schemaVersion': 1,
        'repository': 'https://github.com/anomalyco/opentui',
        'tag': 'v0.5.1',
        'commit': 'ad9a818d7a9d73f3386e92a445d0feb4b395c69e',
        'assets': <String, Object?>{},
      });
      expect(
        () => manifest.entryFor(OS.linux, Architecture.x64),
        throwsA(
          isA<hook.NativeAssetBuildException>().having(
            (error) => error.message,
            'message',
            contains('manifest entry for linux-x64'),
          ),
        ),
      );
    });
  });

  test('linked macOS apps derive only a bundle output copy', () async {
    final official = File(
      'native/macos/${Architecture.current == Architecture.arm64 ? 'arm64' : 'x64'}/libopentui.dylib',
    );
    final manifest = hook.NativeManifest.fromFile(File('native_manifest.json'));
    final manifestEntry = manifest.entryFor(OS.macOS, Architecture.current)!;
    final officialHashBefore = sha256.convert(official.readAsBytesSync());
    expect(officialHashBefore.toString(), manifestEntry.sha256);

    await testCodeBuildHook(
      linkingEnabled: true,
      targetOS: OS.macOS,
      mainMethod: hook.main,
      check: (input, output) {
        final code = output.assets.code.single;
        expect(code.linkMode, isA<DynamicLoadingBundled>());
        expect(code.file, isNotNull);
        final bundled = File.fromUri(code.file!);
        expect(bundled.existsSync(), isTrue);
        final segments = code.file!.pathSegments;
        expect(segments.sublist(segments.length - 2), [
          'macos-${manifestEntry.arch}',
          'libnoir.dylib',
        ]);
        expect(
          sha256.convert(bundled.readAsBytesSync()),
          isNot(officialHashBefore),
        );
      },
    );
    expect(sha256.convert(official.readAsBytesSync()), officialHashBefore);
  });

  for (final (arch, minimumSpareBytes) in const [('x64', 8), ('arm64', 24)]) {
    for (final (tool, installName) in const [
      ('dart build', '@rpath/lib/libnoir.dylib'),
      ('Flutter', '@rpath/noir.framework/noir'),
    ]) {
      test('macOS $arch bundle copy fits the $tool install name with at '
          'least $minimumSpareBytes spare bytes', () {
        final bytes = File(
          'native/macos/$arch/libopentui.dylib',
        ).readAsBytesSync();
        hook.stripOptionalMacOSLoadCommands(bytes);

        final headroom = hook.MacOSInstallNameHeadroom.of(
          bytes,
          installName: installName,
        );
        expect(headroom.margin, greaterThanOrEqualTo(minimumSpareBytes));
      });
    }
  }

  group('function-starts stripping', () {
    test('an empty LC_FUNCTION_STARTS is removed', () {
      final bytes = _machO(firstSectionOffset: 320, functionStartsDataSize: 0);
      hook.stripOptionalMacOSLoadCommands(bytes);

      expect(_findCommand(bytes, _lcFunctionStarts), isNull);
    });

    test('an LC_FUNCTION_STARTS with data survives with its bytes', () {
      final bytes = _machO(firstSectionOffset: 320, functionStartsDataSize: 8);
      final data = ByteData.sublistView(bytes);
      final before = _findCommand(bytes, _lcFunctionStarts)!;
      final dataOffset = data.getUint32(before + 8, Endian.little);
      final dataSize = data.getUint32(before + 12, Endian.little);
      final tableBefore = bytes.sublist(dataOffset, dataOffset + dataSize);

      hook.stripOptionalMacOSLoadCommands(bytes);

      final after = _findCommand(bytes, _lcFunctionStarts);
      expect(after, isNotNull);
      expect(data.getUint32(after! + 4, Endian.little), 16);
      expect(data.getUint32(after + 8, Endian.little), dataOffset);
      expect(data.getUint32(after + 12, Endian.little), dataSize);
      expect(bytes.sublist(dataOffset, dataOffset + dataSize), tableBefore);
      expect(tableBefore, isNot(everyElement(0)));
    });
  });

  group('install-name headroom mirrors install_name_tool', () {
    test('an exact fit is allowed and reserves room for a signature', () {
      final bytes = _machO(firstSectionOffset: 256);
      hook.stripOptionalMacOSLoadCommands(bytes);

      final headroom = hook.MacOSInstallNameHeadroom.of(
        bytes,
        installName: '@rpath/lib/libnoir.dylib',
      );
      expect(headroom.reservesCodeSignature, isTrue);
      expect(headroom.requiredBytes, 256);
      expect(headroom.availableBytes, 256);
      expect(headroom.margin, 0);
    });

    test('a signed library gets no signature reserve', () {
      final bytes = _machO(firstSectionOffset: 256, signed: true);
      hook.stripOptionalMacOSLoadCommands(bytes);

      final headroom = hook.MacOSInstallNameHeadroom.of(
        bytes,
        installName: '@rpath/lib/libnoir.dylib',
      );
      expect(headroom.reservesCodeSignature, isFalse);
      expect(headroom.margin, 0);
    });

    test('a library without room fails clearly and writes nothing', () async {
      final temp = await _createTempDir('opentui_headroom_test_');
      final source = File('${temp.path}/source.dylib')
        ..writeAsBytesSync(_machO(firstSectionOffset: 256));
      final destination = temp.uri.resolve(
        'macos-x64/macos-x64-libopentui.dylib',
      );

      await expectLater(
        hook.prepareMacOSBundleLibrary(source.uri, destination),
        throwsA(
          isA<hook.NativeAssetBuildException>().having(
            (error) => error.message,
            'message',
            allOf(
              contains('"@rpath/lib/macos-x64-libopentui.dylib"'),
              contains('needs 264 bytes'),
              contains('16 bytes install_name_tool reserves'),
              contains('only 256 are available'),
              contains('-headerpad_max_install_names'),
              contains('https://github.com/btwld/noir/issues/139'),
            ),
          ),
        ),
      );
      expect(File.fromUri(destination).existsSync(), isFalse);
    });
  });

  test('manifest records every supported binary', () {
    final manifest = hook.NativeManifest.fromFile(File('native_manifest.json'));
    expect(manifest.schemaVersion, 1);
    expect(manifest.repository, Uri.https('github.com', '/anomalyco/opentui'));
    expect(manifest.tag, 'v0.5.1');
    expect(manifest.commit, 'ad9a818d7a9d73f3386e92a445d0feb4b395c69e');

    for (final key in [
      'macos-arm64',
      'macos-x64',
      'linux-arm64',
      'linux-x64',
      'windows-arm64',
      'windows-x64',
    ]) {
      final entry = manifest.assets[key];
      expect(entry, isNotNull, reason: key);
      expect(entry!.sha256, matches(RegExp(r'^[a-f0-9]{64}$')));
      expect(entry.path, startsWith('native/'));
      expect(entry.archiveUrl.scheme, 'https');
      expect(entry.archiveSha256, matches(RegExp(r'^[a-f0-9]{64}$')));
      expect(entry.archiveMember, isNotEmpty);
    }
  });

  test('SHA tamper fails loudly', () async {
    final temp = await _createTempDir('opentui_sha_test_');

    final file = File('${temp.path}/libopentui.dylib');
    await file.writeAsString('tampered');
    final expected = sha256.convert('expected'.codeUnits).toString();

    await expectLater(
      hook.NativeAssetBuildEnvironment().verifySha256(file.uri, expected),
      throwsA(
        isA<hook.NativeAssetBuildException>().having(
          (error) => error.message,
          'message',
          contains('SHA-256 mismatch'),
        ),
      ),
    );
  });

  test('manifest schema mismatch fails loudly', () {
    expect(
      () => hook.NativeManifest.fromJson({
        'schemaVersion': 2,
        'repository': 'https://github.com/anomalyco/opentui',
        'tag': 'v0.5.1',
        'commit': 'ad9a818d7a9d73f3386e92a445d0feb4b395c69e',
        'assets': <String, Object?>{},
      }),
      throwsA(
        isA<hook.NativeAssetBuildException>().having(
          (error) => error.message,
          'message',
          contains('schema version'),
        ),
      ),
    );
  });

  test('macOS manifest entries require the current deployment floor', () {
    expect(
      () => hook.NativeManifestEntry.fromJson(
        'macos-arm64',
        _entryJson(os: 'macos', arch: 'arm64'),
      ),
      throwsA(isA<hook.NativeAssetBuildException>()),
    );
  });

  test('manifest rejects invalid or misplaced deployment floors', () {
    for (final minimum in <Object?>[13, '13', '13.0.0', '12.0', '15.0']) {
      expect(
        () => hook.NativeManifestEntry.fromJson(
          'macos-x64',
          _entryJson(os: 'macos', arch: 'x64', minimumOsVersion: minimum),
        ),
        throwsA(isA<hook.NativeAssetBuildException>()),
        reason: 'minimumOsVersion=$minimum',
      );
    }
    expect(
      () => hook.NativeManifestEntry.fromJson(
        'linux-x64',
        _entryJson(
          os: 'linux',
          arch: 'x64',
          minimumOsVersion: '13.0',
          minimumGlibcVersion: '2.17',
        ),
      ),
      throwsA(isA<hook.NativeAssetBuildException>()),
    );
  });

  test('manifest accepts canonical platform floors', () {
    expect(
      () => hook.NativeManifestEntry.fromJson(
        'macos-arm64',
        _entryJson(os: 'macos', arch: 'arm64', minimumOsVersion: '13.0'),
      ),
      returnsNormally,
    );
    expect(
      () => hook.NativeManifestEntry.fromJson(
        'linux-x64',
        _entryJson(os: 'linux', arch: 'x64', minimumGlibcVersion: '2.17'),
      ),
      returnsNormally,
    );
  });

  test('missing bundled binary fails loudly', () async {
    final temp = await _createTempDir('opentui_missing_test_');

    await expectLater(
      hook.resolveNativeAsset(packageRoot: temp.uri, entry: _entry()),
      throwsA(
        isA<hook.NativeAssetBuildException>().having(
          (error) => error.message,
          'message',
          contains('No bundled OpenTUI binary'),
        ),
      ),
    );
  });
}

/// Reports a hash other than the one the manifest records.
final class _WrongHashEnvironment extends hook.NativeAssetBuildEnvironment {
  const _WrongHashEnvironment();

  @override
  Future<void> verifySha256(Uri uri, String expected) =>
      super.verifySha256(uri, '0' * 64);
}

/// Reports that no bundled library is on disk.
final class _MissingLibraryEnvironment
    extends hook.NativeAssetBuildEnvironment {
  const _MissingLibraryEnvironment();

  @override
  bool fileExists(Uri uri) => false;
}

const _lcFunctionStarts = 0x26;

/// File offset of the first load command of [type] in [bytes], if any.
int? _findCommand(Uint8List bytes, int type) {
  final data = ByteData.sublistView(bytes);
  var offset = 32;
  for (var index = 0; index < data.getUint32(16, Endian.little); index++) {
    if (data.getUint32(offset, Endian.little) == type) return offset;
    offset += data.getUint32(offset + 4, Endian.little);
  }
  return null;
}

/// A minimal thin x86_64 Mach-O dylib whose first section starts at
/// [firstSectionOffset]: `LC_ID_DYLIB` (48 bytes), one `LC_SEGMENT_64` with
/// one section (152 bytes), `LC_SOURCE_VERSION` (16 bytes), and optionally
/// `LC_FUNCTION_STARTS` (16 bytes, pointing at [functionStartsDataSize] bytes
/// of table data after the section) and `LC_CODE_SIGNATURE` (16 bytes).
Uint8List _machO({
  required int firstSectionOffset,
  bool signed = false,
  int? functionStartsDataSize,
}) {
  const installName = '@rpath/libx.dylib';
  final functionStartsOffset = firstSectionOffset + 16;
  final bytes = Uint8List(functionStartsOffset + (functionStartsDataSize ?? 0));
  final data = ByteData.sublistView(bytes);
  var offset = 32;
  var commandCount = 0;
  void command(int type, int size) {
    data
      ..setUint32(offset, type, Endian.little)
      ..setUint32(offset + 4, size, Endian.little);
    commandCount++;
  }

  command(0x0D, 48);
  data.setUint32(offset + 8, 24, Endian.little);
  bytes.setAll(offset + 24, installName.codeUnits);
  offset += 48;

  command(0x19, 152);
  data
    ..setUint64(offset + 48, bytes.length, Endian.little)
    ..setUint32(offset + 64, 1, Endian.little)
    ..setUint64(offset + 72 + 40, 16, Endian.little)
    ..setUint32(offset + 72 + 48, firstSectionOffset, Endian.little);
  offset += 152;

  command(0x2A, 16);
  offset += 16;

  if (functionStartsDataSize != null) {
    command(_lcFunctionStarts, 16);
    data
      ..setUint32(offset + 8, functionStartsOffset, Endian.little)
      ..setUint32(offset + 12, functionStartsDataSize, Endian.little);
    for (var index = 0; index < functionStartsDataSize; index++) {
      bytes[functionStartsOffset + index] = index + 1;
    }
    offset += 16;
  }

  if (signed) {
    command(0x1D, 16);
    offset += 16;
  }

  data
    ..setUint32(0, 0xFEEDFACF, Endian.little)
    ..setUint32(4, 0x01000007, Endian.little)
    ..setUint32(12, 6, Endian.little)
    ..setUint32(16, commandCount, Endian.little)
    ..setUint32(20, offset - 32, Endian.little);
  return bytes;
}

Future<Directory> _createTempDir(String prefix) async {
  final temp = await Directory.systemTemp.createTemp(prefix);
  addTearDown(() => temp.deleteSync(recursive: true));
  return temp;
}

hook.NativeManifestEntry _entry() => hook.NativeManifestEntry(
  key: 'macos-arm64',
  os: 'macos',
  arch: 'arm64',
  path: 'native/macos/arm64/libopentui.dylib',
  archiveUrl: Uri.parse('https://example.invalid/opentui.zip'),
  archiveSha256: '1' * 64,
  archiveMember: 'libopentui.dylib',
  minimumOsVersion: '13.0',
  minimumGlibcVersion: null,
  sha256: '0' * 64,
);

Map<String, Object?> _entryJson({
  required String os,
  required String arch,
  Object? minimumOsVersion,
  Object? minimumGlibcVersion,
}) => {
  'os': os,
  'arch': arch,
  'path': 'native/$os/$arch/libopentui',
  'archiveUrl': 'https://example.invalid/opentui.zip',
  'archiveSha256': '1' * 64,
  'archiveMember': os == 'windows' ? 'opentui.dll' : 'libopentui',
  'sha256': '0' * 64,
  'minimumOsVersion': ?minimumOsVersion,
  'minimumGlibcVersion': ?minimumGlibcVersion,
};
