import 'dart:io';

import 'package:noir/noir.dart';

/// Reports how it was started, then paints one line.
///
/// `dart run` writes its build step to stdout or stderr, depending on the SDK,
/// and does not end the line, so a build step comes before the first line this
/// app writes to that stream.
void main() {
  stderr.writeln('probe started');
  stdout.writeln('executable: ${Platform.resolvedExecutable}');
  runTuiApp(const Text('READY'));
}
