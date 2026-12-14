import 'dart:io';

import 'package:noir_driver/noir_driver.dart';

/// Launches the app at `arguments.first`, then ends without quitting it.
///
/// This is a driver process going away for any reason other than its own
/// shutdown: the app it launched is left with no driver.
Future<void> main(List<String> arguments) async {
  await NoirDriver.launch(
    arguments.first,
    arguments: arguments.sublist(1),
    onAppOutput: (_) {},
  );
  stdout.writeln('launched');
  await stdout.flush();
  exit(0);
}
