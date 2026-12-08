@TestOn('vm')
@Tags(['safe-process-spawning'])
library;

import 'dart:io';

import 'package:noir_driver/noir_driver.dart';
import 'package:test/test.dart';

/// What `dart run` writes when it runs the build step. It goes to stdout or
/// to stderr depending on the SDK, with no line break after it, so it starts
/// the first line of that stream.
const _buildStep = 'build hooks';

void main() {
  const probe = 'test/fixtures/driver_launch_probe.dart';

  // This test is also what shows that the next one can fail: it finds the
  // build step in the output of a launch that runs one.
  test('an app starts with dart run, which runs its build step', () async {
    final output = <String>[];
    final driver = await NoirDriver.launch(
      probe,
      width: 20,
      height: 3,
      onAppOutput: output.add,
    );
    addTearDown(driver.quit);
    await _waitForProbe(driver, output);

    expect(output, contains(contains(_buildStep)));
  });

  test('build: false starts the app with no build step', () async {
    final output = <String>[];
    final driver = await NoirDriver.launch(
      probe,
      width: 20,
      height: 3,
      build: false,
      onAppOutput: output.add,
    );
    addTearDown(driver.quit);
    await _waitForProbe(driver, output);

    expect(output, isNot(contains(contains(_buildStep))));
    // The app still sees the `dart` CLI as its executable, as under `dart run`.
    expect(output, contains('executable: ${Platform.resolvedExecutable}'));
  });
}

/// Waits until the probe has painted and both of its lines are in [output].
Future<void> _waitForProbe(NoirDriver driver, List<String> output) async {
  await driver.waitForText('READY');
  for (final ending in <String>['probe started', Platform.resolvedExecutable]) {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!output.any((line) => line.endsWith(ending))) {
      if (DateTime.now().isAfter(deadline)) {
        fail(
          'The app wrote no line ending with "$ending":\n${output.join('\n')}',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }
}
