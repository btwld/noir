import 'dart:io';

import 'package:noir/noir.dart';

/// Reports what `InlineHost.canDrawOn` answers for a terminal stream.
///
/// The stream has the terminal capabilities of a fake, so the parent test
/// needs no PTY. The parent sets `TERM`, which the answer also depends on.
void main() {
  stdout.writeln('canDrawOn=${InlineHost.canDrawOn(_TerminalStdout())}');
}

class _TerminalStdout implements Stdout {
  @override
  bool get hasTerminal => true;
  @override
  bool get supportsAnsiEscapes => true;
  @override
  int get terminalColumns => 80;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
