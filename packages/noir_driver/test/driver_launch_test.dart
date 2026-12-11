@TestOn('vm')
@Tags(['safe-process-spawning'])
// The first build of the package compiles two build hooks.
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// A copy of `test/fixtures/launch_package`, a package of its own. Its build
/// hook adds a line to `invocations.txt` each time it runs, and declares
/// `launch.txt` as its input, so the next build after a change to that file
/// runs the hook again. No other test builds this package.
late Directory _package;

void main() {
  setUpAll(() async {
    final fixture = Directory.current.absolute.uri.resolve(
      'test/fixtures/launch_package/',
    );
    _package = Directory.systemTemp.createTempSync('noir_driver_launch.');
    for (final name in <String>['info', 'drive.dart', 'hook/build.dart']) {
      final copy = File.fromUri(_package.uri.resolve(name));
      copy.parent.createSync(recursive: true);
      File.fromUri(fixture.resolve(name)).copySync(copy.path);
    }
    File.fromUri(_package.uri.resolve('pubspec.yaml')).writeAsStringSync(
      File.fromUri(
        fixture.resolve('pubspec.yaml'),
      ).readAsStringSync().replaceAllMapped(
        RegExp('path: (.+)'),
        (match) =>
            'path: '
            '${jsonEncode(Directory.fromUri(fixture.resolve('${match[1]}/')).path)}',
      ),
    );
    _writeLaunch('set up');

    await _dart(<String>['pub', 'get', '--offline']);
    // Builds the package once, so each test starts from a built package.
    await _dart(<String>['run', 'drive.dart']);
  });

  tearDownAll(() {
    if (_package.existsSync()) _package.deleteSync(recursive: true);
  });

  test('an app starts with dart run, which runs the build step', () async {
    expect(await _drive('build'), 1);
  });

  test('build: false starts the app by its file, with no build step', () async {
    expect(await _drive('no-build'), 0);
  });
}

/// Changes the hook's input, then drives `info` with the build step for
/// [mode] `build` and without it for `no-build`. Returns how many times the
/// hook ran.
///
/// `drive.dart` starts as `dart drive.dart`, which builds nothing, inside the
/// package: before Dart 3.13, `dart run <file>` builds the package of the
/// working directory, not the file's.
Future<int> _drive(String mode) async {
  _writeLaunch(mode);
  final before = _invocations();
  final frame = await _dart(<String>['drive.dart', mode]);
  // The app runs on the `dart` CLI, as under `dart run`.
  expect(frame, contains('READY ${Platform.resolvedExecutable}'));
  return _invocations() - before;
}

void _writeLaunch(String step) => File.fromUri(
  _package.uri.resolve('launch.txt'),
).writeAsStringSync('$step ${DateTime.now().microsecondsSinceEpoch}');

int _invocations() {
  final log = File.fromUri(_package.uri.resolve('invocations.txt'));
  return log.existsSync() ? log.readAsLinesSync().length : 0;
}

/// Runs `dart` with [arguments] in the package, expects it to succeed, and
/// returns what it printed.
Future<String> _dart(List<String> arguments) async {
  final result = await Process.run(
    Platform.resolvedExecutable,
    arguments,
    workingDirectory: _package.path,
  );
  expect(
    result.exitCode,
    0,
    reason:
        'dart ${arguments.join(' ')}\n'
        'stdout:\n${result.stdout}\nstderr:\n${result.stderr}',
  );
  return result.stdout as String;
}
