import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:noir/src/app/prompt_session.dart'
    show createPromptSessionForTesting;
import 'package:noir/src/core/stdin_input_driver.dart' show StdinInputSource;
import 'package:test/test.dart';

import '../../example/new_project.dart';

void main() {
  test('package names are lowercase words joined by underscores', () {
    expect(validateName('my_app2'), isNull);
    expect(validateName(''), 'Enter a name.');
    expect(validateName('My App'), contains('lowercase'));
    expect(validateName('2fast'), contains('lowercase'));
  });

  test('without a terminal, every answer is its default', () async {
    final session = createPromptSessionForTesting(
      output: StringBuffer(),
      input: _LineInput(),
      columns: () => 80,
      unavailable: 'Standard input is not a terminal.',
    );
    final outcome = await askProject(session);
    expect(outcome.plan, defaultPlan);
    expect(outcome.exitCode, 0);
    await session.close();
  });

  test('answers typed in accessible mode make the plan', () async {
    final input = _LineInput();
    final output = StringBuffer();
    final session = createPromptSessionForTesting(
      output: output,
      input: input,
      columns: () => 80,
      accessible: true,
    );
    final outcome = askProject(session);
    input.type('Bad Name\nreport_tool\n3\nn\n');
    final result = await outcome;
    expect(result.plan, (name: 'report_tool', template: 'tui', git: false));
    expect(result.exitCode, 0);
    expect(output.toString(), contains('Use lowercase letters'));
    await session.close();
  });

  test('Ctrl+C stops the wizard with exit code 130', () async {
    final interrupts = StreamController<void>.broadcast(sync: true);
    final session = createPromptSessionForTesting(
      output: StringBuffer(),
      input: _LineInput(),
      columns: () => 80,
      accessible: true,
      interrupts: () => interrupts.stream,
    );
    final outcome = askProject(session);
    await Future<void>.delayed(Duration.zero);
    interrupts.add(null);
    final result = await outcome;
    expect(result.plan, isNull);
    expect(result.exitCode, 130);
    await session.close();
    await interrupts.close();
  });

  test(
    'a run without a terminal prints the default plan and reads no input',
    () async {
      final process = await Process.start(Platform.resolvedExecutable, <String>[
        'run',
        'example/new_project.dart',
      ], workingDirectory: Directory.current.path);
      // Input that a prompt would consume if it read the pipe.
      process.stdin.write('not_an_answer\n');
      await process.stdin.close();
      final stdoutText = process.stdout.transform(utf8.decoder).join();
      final stderrText = process.stderr.transform(utf8.decoder).join();
      final exitCode = await process.exitCode;
      final hookProgress = RegExp(r'Running (build|link) hooks\.\.\.');
      final out = (await stdoutText).replaceAll(hookProgress, '');
      final err = (await stderrText).replaceAll(hookProgress, '');
      expect(exitCode, 0, reason: '$out\n$err');
      expect(
        const LineSplitter().convert(out),
        containsAllInOrder(['name: my_app', 'template: console', 'git: true']),
      );
      expect(err, isNot(contains('\x1b')));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

/// Standard input that delivers typed lines, as a terminal in line mode
/// does.
final class _LineInput implements StdinInputSource {
  final _bytes = StreamController<List<int>>();

  void type(String text) => _bytes.add(utf8.encode(text));

  @override
  bool get hasTerminal => true;

  @override
  bool lineMode = true;

  @override
  bool echoMode = true;

  @override
  StreamSubscription<List<int>> listen(void Function(List<int>) onData) =>
      _bytes.stream.listen(onData);
}
