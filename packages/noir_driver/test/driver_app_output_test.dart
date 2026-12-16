@TestOn('vm')
@Tags(['safe-process-spawning'])
library;

import 'dart:async';

import 'package:noir_driver/noir_driver.dart';
import 'package:test/test.dart';

const _probe = 'test/fixtures/driver_stalled_service_probe.dart';

/// The app's standard output and error reach `onAppOutput` line by line.
/// Neither malformed bytes nor a callback that throws stops the driver from
/// draining them, and a failing callback is reported once, to the zone that
/// launched the app.
void main() {
  test('malformed bytes arrive as replacement characters', () async {
    final lines = <String>[];
    final errors = <Object>[];
    final driver = await _launchGuarded(lines.add, errors);
    addTearDown(driver.kill);

    await _waitFor(() => lines.contains('output done'));
    expect(await driver.quit(), 0);
    expect(errors, isEmpty);
    expect(lines, containsAll(<String>['out�', 'err�']));
    expect(lines.where((line) => line == 'x' * 1023), hasLength(512));
  });

  test('a failing onAppOutput is reported once, and output keeps '
      'draining', () async {
    final failure = StateError('onAppOutput failed');
    var calls = 0;
    final errors = <Object>[];
    final driver = await _launchGuarded((line) {
      calls++;
      throw failure;
    }, errors);
    addTearDown(driver.kill);

    // The probe writes far more than a pipe holds on both streams before it
    // answers quit, so the quit completes only if both stay drained.
    expect(await driver.quit().timeout(const Duration(seconds: 20)), 0);
    expect(errors, <Object>[same(failure)]);
    expect(calls, 1, reason: 'the callback is not called again');
  });
}

/// Launches the probe's malformed-output mode in a guarded zone that records
/// its uncaught errors in [errors].
Future<NoirDriver> _launchGuarded(
  void Function(String line) onAppOutput,
  List<Object> errors,
) {
  final launched = Completer<NoirDriver>();
  runZonedGuarded(
    () => NoirDriver.launch(
      _probe,
      arguments: const ['--malformed-output'],
      onAppOutput: onAppOutput,
    ).then(launched.complete, onError: launched.completeError),
    (error, stackTrace) => errors.add(error),
  );
  return launched.future;
}

Future<void> _waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for the app output');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
