import 'dart:io';

import 'package:hooks/hooks.dart';

/// Adds a line to `invocations.txt` each time it runs. It declares
/// `launch.txt` as its input, so the next build after a change to that file
/// runs it again.
Future<void> main(List<String> arguments) => build(arguments, (
  input,
  output,
) async {
  final launch = input.packageRoot.resolve('launch.txt');
  output.dependencies.add(launch);
  File.fromUri(input.packageRoot.resolve('invocations.txt')).writeAsStringSync(
    '${File.fromUri(launch).readAsStringSync()}\n',
    mode: FileMode.append,
    flush: true,
  );
});
