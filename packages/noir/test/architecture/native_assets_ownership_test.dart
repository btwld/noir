import 'dart:io';

import 'package:test/test.dart';

import '../helpers/opentui_v051_contract.dart';

void main() {
  final packageVersion = _packageVersion(_read('pubspec.yaml'));

  test('native assets own bundled runtime loading', () {
    expect(File('hook/build.dart').existsSync(), isTrue);
    expect(File('native_manifest.json').existsSync(), isTrue);
    expect(
      File('lib/src/ffi/native_library_locator.dart').existsSync(),
      isFalse,
    );

    final library = _read('lib/src/ffi/library.dart');
    expect(library, contains('OPENTUI_LIBRARY_PATH'));
    expect(library, contains('BundledOpenTuiNativeSymbols'));
    expect(library, isNot(contains('NativeLibraryLocator')));
    expect(library, isNot(contains('resolvePackageUriSync')));
    expect(library, isNot(contains('node_modules')));
    expect(library, isNot(contains('.dart_tool')));
    expect(library, isNot(contains('DynamicLibrary.open(libName)')));
  });

  test('runtime bindings use Dart native assets', () {
    final source = _read('lib/src/ffi/native_asset_bindings.dart');

    expect(source, contains('@ffi.DefaultAsset'));
    expect(source, contains('package:noir/src/ffi/native_asset_bindings.dart'));
    expect(source, contains('@ffi.Native'));
    expect(source, isNot(contains('DynamicLibrary')));
    expect(
      source,
      isNot(matches(RegExp('lookup', caseSensitive: false))),
      reason: 'native-asset bindings resolve no symbol at runtime',
    );
  });

  test('obsolete locator types stay out of supported surfaces', () {
    final ffiBarrel = _read('lib/noir_ffi.dart');
    final internals = _read(
      'test/architecture/internals_barrel_split_test.dart',
    );

    for (final token in <String>[
      'NativeLibraryLocator',
      'OpenTuiLibraryLoader',
    ]) {
      expect(ffiBarrel, isNot(contains(token)), reason: token);
      expect(internals, isNot(contains(token)), reason: token);
    }
    expect(internals, isNot(contains('native_library_locator.dart')));
  });

  test(
    'canonical native symbols are initialized once before renderer creation',
    () {
      final library = _read('lib/src/ffi/library.dart');
      final bindings = _read('lib/src/ffi/bindings.dart');
      final renderer = _read('lib/src/core/renderer.dart');

      final processSymbols = RegExp(
        r'static final OpenTuiNativeSymbols (\w+) =\s*(\w+)\(\);',
      ).allMatches(library).toList();
      expect(
        processSymbols,
        hasLength(1),
        reason: 'the native symbols are opened once per process',
      );
      final symbols = processSymbols.single.group(1)!;
      final opener = processSymbols.single.group(2)!;
      expect(
        library,
        contains('static OpenTuiNativeSymbols open() => $symbols;'),
      );
      expect(
        _declarationBody(library, 'static OpenTuiNativeSymbols $opener('),
        contains('return BundledOpenTuiNativeSymbols();'),
      );
      expect(
        bindings,
        matches(
          RegExp(
            r'OpenTuiBindings\(\) : \w+ = OpenTuiNativeLibrary\.open\(\);',
          ),
        ),
      );
      _expectTokensInOrder(
        _declarationBody(renderer, 'factory Renderer.create('),
        <String>[
          'final bindings = OpenTuiBindings();',
          'bindings.createRenderer(',
        ],
      );
    },
  );

  test('canDrawOn asks the native layer whether a library exists', () {
    final library = _read('lib/src/ffi/library.dart');
    final renderer = _read('lib/src/core/renderer.dart');
    final inlineHost = _read('lib/src/app/inline_host.dart');

    // The native layer owns the answer and takes it from the running
    // platform and the development override.
    final overrideVariable = RegExp(
      r"const (\w+) = 'OPENTUI_LIBRARY_PATH';",
    ).firstMatch(library)?.group(1);
    expect(overrideVariable, isNotNull);
    _expectTokensInOrder(library, <String>[
      "const $overrideVariable = 'OPENTUI_LIBRARY_PATH';",
      'static bool get isAvailable => openTuiLibraryIsAvailable(',
      'abi: Abi.current(),',
      'overridePath: Platform.environment[$overrideVariable],',
    ]);
    expect(
      library,
      contains(
        '(overridePath != null && overridePath.isNotEmpty) ||\n'
        '    bundledOpenTuiAbis.contains(abi);',
      ),
    );

    // It reaches the app layer through core, never by an FFI import.
    expect(
      renderer,
      contains(
        'bool get rendererLibraryIsAvailable => '
        'OpenTuiNativeLibrary.isAvailable;',
      ),
    );
    expect(inlineHost, isNot(contains('/ffi/')));
    expect(inlineHost, isNot(contains('dart:ffi')));
    _expectTokensInOrder(inlineHost, <String>[
      'static bool canDrawOn(StringSink sink) =>',
      'hasNativeLibrary: rendererLibraryIsAvailable,',
      'bool inlineHostSupportsTerminal({',
      'if (!hasNativeLibrary) {\n    return false;\n  }',
    ]);
  });

  test('renderer dimensions are guarded at every Dart boundary', () {
    final renderer = _read('lib/src/core/renderer.dart');
    final bindings = _read('lib/src/ffi/bindings.dart');
    final validator = _declarationBody(
      bindings,
      'void validateRendererDimensions(int width, int height)',
    );

    expect(validator, contains('if (width <= 0)'));
    expect(validator, contains("ArgumentError.value(width, 'width'"));
    expect(validator, contains('if (height <= 0)'));
    expect(validator, contains("ArgumentError.value(height, 'height'"));
    expect(validator, isNot(contains('FFIException')));

    _expectTokensInOrder(
      _declarationBody(renderer, 'factory Renderer.create('),
      <String>[
        'validateRendererDimensions(width, height);',
        'final bindings = OpenTuiBindings();',
        'bindings.createRenderer(',
      ],
    );
    _expectTokensInOrder(
      _declarationBody(renderer, 'void resize(int width, int height)'),
      <String>[
        'validateRendererDimensions(width, height);',
        '.resizeRenderer(',
      ],
    );
    _expectTokensInOrder(
      _declarationBody(bindings, 'RendererHandle createRenderer('),
      <String>[
        'validateRendererDimensions(width, height);',
        '.createRenderer(',
      ],
    );
    _expectTokensInOrder(
      _declarationBody(
        bindings,
        'void resizeRenderer(RendererHandle renderer, int width, int height)',
      ),
      <String>[
        'validateRendererDimensions(width, height);',
        '.resizeRenderer(',
      ],
    );
  });

  test('native symbol inventory is exact and guarded', () {
    final bindings = _read('lib/src/ffi/bindings.dart');
    final nativeSymbols = _read('lib/src/ffi/native_symbols.dart');
    expect(selectedOpenTuiV051Symbols, hasLength(51));
    expect(selectedOpenTuiV051Symbols.toSet(), hasLength(51));
    for (final symbol in selectedOpenTuiV051Symbols) {
      expect(nativeSymbols, contains('bundled.$symbol('), reason: symbol);
    }

    for (final symbol in <String>[
      'textBufferConcat',
      'textBufferResize',
      'textBufferGetCapacity',
    ]) {
      expect(selectedOpenTuiV051Symbols, isNot(contains(symbol)));
      expect(bindings, isNot(contains('$symbol(')));
      expect(nativeSymbols, isNot(contains('$symbol(')));
    }
  });

  test('fork ABI probes are absent from the runtime boundary', () {
    final runtime = [
      _read('lib/src/ffi/library.dart'),
      _read('lib/src/ffi/bindings.dart'),
      _read('lib/src/ffi/native_symbols.dart'),
    ].join('\n');

    expect(File('lib/src/ffi/abi.dart').existsSync(), isFalse);
    expect(runtime, isNot(contains('otui_dart_')));
    expect(runtime, isNot(contains('TextBuffer')));
  });

  test('package landing stays inside the publish boundary', () {
    final readme = _read('README.md');
    final pubignoreRules = _read('.pubignore')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty && !line.startsWith('#'))
        .toSet();

    for (final clause in <String>[
      'dart pub add noir',
      'package:noir/noir.dart',
      'runTuiApp',
      'ships bundled native libraries',
      'SHA-256 verifies the bundled target',
      'immutable provenance',
      'not an update instruction',
      'OPENTUI_LIBRARY_PATH',
      'exact development override',
      'macOS 13.0 or later',
    ]) {
      expect(readme, contains(clause), reason: clause);
    }
    expect(readme, isNot(contains(packageVersion)));
    for (final stale in <String>[
      'Phase 8',
      'Phase 9',
      'P9-',
      'PR #',
      'leoafarias/cli_ui',
      'source-build fallback',
    ]) {
      expect(readme, isNot(contains(stale)), reason: stale);
    }

    // Repository tooling, guides, and records sit beside the package
    // directory, so the archive cannot reach them.
    for (final outside in <String>[
      'skills',
      'website',
      'external',
      'scripts',
      'tools',
      'publication.json',
      'AGENTS.md',
      'CLAUDE.md',
    ]) {
      expect(
        FileSystemEntity.typeSync(outside),
        FileSystemEntityType.notFound,
        reason: outside,
      );
    }
    for (final rule in <String>[
      '/tool/',
      'test/',
      'FFIGEN.md',
      'ffigen_dynamic.yaml',
      'ffigen_native_assets.yaml',
    ]) {
      expect(pubignoreRules, contains(rule), reason: rule);
    }
    for (final shipped in <String>[
      'README.md',
      'CHANGELOG.md',
      'example/main.dart',
      'example/README.md',
    ]) {
      expect(pubignoreRules, isNot(contains(shipped)), reason: shipped);
    }
  });

  test('durable docs preserve the read-only native boundary', () {
    final docs = <String>[
      _read('../../AGENTS.md'),
      _read('../../GOALS.md'),
      _read('README.md'),
    ].join('\n');

    for (final clause in <String>[
      'read-only',
      'external/opentui',
      'native artifacts',
      'separate explicit dependency-strategy decision',
      'exact-cursor restoration',
      'absolute build/debug paths',
    ]) {
      expect(docs, contains(clause), reason: clause);
    }
    expect(docs, isNot(contains('tasks/phase-')));
    expect(docs, isNot(contains('pull request #12')));
  });

  test('binary recovery diagnostics restore matching tracked provenance', () {
    final testSource = _read('test/binary_integrity_test.dart');

    expect(
      testSource,
      contains(
        'Restore the exact tracked binaries and native_manifest.json from ',
      ),
    );
    expect(
      testSource,
      contains('Restore the exact binary and manifest pair. A native refresh '),
    );
    expect(
      testSource,
      contains('separately authorized dependency-strategy decision'),
    );
    expect(testSource, isNot(contains('Run the Phase 8 source build')));
    expect(
      testSource,
      isNot(
        contains('Update native_manifest.json after rebuilding native assets'),
      ),
    );
  });
}

String _read(String path) => File(path).readAsStringSync();

String _packageVersion(String pubspec) => RegExp(
  r'^version:\s*(\S+)\s*$',
  multiLine: true,
).firstMatch(pubspec)!.group(1)!;

String _declarationBody(String source, String signature) {
  final signatureStart = source.indexOf(signature);
  expect(
    signatureStart,
    isNonNegative,
    reason: 'missing signature: $signature',
  );

  final parametersStart = source.indexOf('(', signatureStart);
  var parameterDepth = 0;
  var parametersEnd = -1;
  for (var index = parametersStart; index < source.length; index += 1) {
    switch (source[index]) {
      case '(':
        parameterDepth += 1;
      case ')':
        parameterDepth -= 1;
        if (parameterDepth == 0) parametersEnd = index;
    }
    if (parametersEnd >= 0) break;
  }

  final bodyStart = source.indexOf('{', parametersEnd + 1);
  expect(bodyStart, isNonNegative, reason: 'missing body: $signature');
  var depth = 0;
  for (var index = bodyStart; index < source.length; index += 1) {
    switch (source[index]) {
      case '{':
        depth += 1;
      case '}':
        depth -= 1;
        if (depth == 0) return source.substring(bodyStart, index + 1);
    }
  }
  fail('unclosed body: $signature');
}

void _expectTokensInOrder(String source, List<String> tokens) {
  var previousIndex = -1;
  for (final token in tokens) {
    final index = source.indexOf(token);
    expect(index, isNonNegative, reason: 'missing token: $token');
    expect(
      index,
      greaterThan(previousIndex),
      reason: 'out-of-order token: $token',
    );
    previousIndex = index;
  }
}
