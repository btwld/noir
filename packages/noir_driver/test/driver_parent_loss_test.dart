@TestOn('vm')
@Tags(['safe-process-spawning'])
// The parent builds and launches a real driven app.
@Timeout(Duration(minutes: 2))
library;

import 'dart:io';
import 'dart:isolate';

import 'package:noir_driver/noir_driver.dart';
import 'package:test/test.dart';

void main() {
  test('a launched app shuts itself down once its driver is gone', () async {
    final scratch = Directory.systemTemp.createTempSync('noir_parent_loss_');
    addTearDown(() => scratch.deleteSync(recursive: true));
    final marker = File('${scratch.path}/disposed');

    // The parent exits normally right after launching, without quitting.
    final parent = await Process.run(Platform.resolvedExecutable, <String>[
      '--packages=${await Isolate.packageConfig}',
      'test/fixtures/driver_orphaning_parent.dart',
      'test/fixtures/driver_parent_loss_probe.dart',
      marker.path,
    ]);
    expect(parent.exitCode, 0, reason: '${parent.stderr}');
    expect(parent.stdout, contains('launched'));

    final waited = Stopwatch()..start();
    while (!marker.existsSync() && waited.elapsed < _orphanLimit) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(
      marker.existsSync(),
      isTrue,
      reason: 'the app must notice its driver is gone and dispose itself',
    );
    expect(marker.readAsStringSync(), 'disposed');
  });

  test('launch names the parent-loss channel it owns', () async {
    final output = <String>[];
    final driver = await NoirDriver.launch(
      'test/fixtures/driver_stalled_service_probe.dart',
      arguments: ['--print-parent'],
      onAppOutput: output.add,
    );
    expect(await driver.quit(), 0);
    expect(output, contains('parent: stdin'));
  });
}

/// Well inside the probe's own 30-second limit.
const Duration _orphanLimit = Duration(seconds: 15);
