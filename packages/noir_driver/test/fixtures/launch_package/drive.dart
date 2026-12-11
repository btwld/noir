import 'dart:io';

import 'package:noir_driver/noir_driver.dart';

/// Drives `info` from this package's folder and prints the frame it paints:
/// with the build step for `build`, without it for `no-build`. With no
/// argument it starts nothing, so `dart run drive.dart` only builds the
/// package.
Future<void> main(List<String> arguments) async {
  if (arguments.isEmpty) return;
  final driver = await NoirDriver.launch(
    'info',
    width: 200,
    height: 3,
    build: arguments.single == 'build',
  );
  try {
    stdout.writeln((await driver.waitForText('READY')).lines.join('\n'));
  } finally {
    await driver.quit();
  }
}
