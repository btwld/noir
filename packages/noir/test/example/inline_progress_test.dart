@Tags(['safe-process-spawning'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:noir/noir.dart';
import 'package:noir/noir_low_level.dart';
import 'package:noir/src/app/inline_host.dart';
import 'package:test/test.dart';

import '../../example/inline_progress.dart' hide main;
import '../../example/inline_progress.dart' as example show main;

void main() {
  group('reportScan', () {
    test('unavailable stderr cannot prevent a successful scan', () async {
      final output = _ReportOutput();
      addTearDown(output.close);
      await IOOverrides.runZoned(
        () => example.main(['1']),
        stderr: () => throw StateError('no stderr'),
        stdout: () => output,
      );
      expect(output.text.toString(), 'Scan complete: 5 steps.\n');
    });

    test('a write failure on the report itself still propagates', () async {
      final error = StateError('report unavailable');
      final output = _ReportOutput(error);
      addTearDown(output.close);
      await expectLater(
        reportScan(
          Stream<Object?>.fromIterable(<Object?>[
            for (var i = 0; i < scanSteps.length; i++) i,
            scanFinished,
          ]),
          progress: _ProbeProgress('finished'),
          output: output,
        ),
        throwsA(same(error)),
      );
    });

    for (final failure in ['started', 'finished', 'frame', 'close', 'stream']) {
      test(
        'a $failure failure leaves the report intact and stops progress',
        () async {
          final output = StringBuffer();
          final done = Completer<void>();
          final progress = _ProbeProgress(failure);
          Stream<Object?> events() async* {
            yield 0;
            if (failure == 'stream') done.completeError(StateError('closed'));
            await Future<void>.delayed(Duration.zero);
            for (var i = 1; i < scanSteps.length; i++) {
              yield i;
            }
            yield scanFinished;
          }

          await reportScan(
            events(),
            progress: progress,
            output: output,
            progressDone: done.future,
          );
          expect(output.toString(), 'Scan complete: 5 steps.\n');
          expect(progress.closes, 1);
          expect(progress.starts, failure == 'close' ? scanSteps.length : 1);
        },
      );
    }

    group('reports success only for a whole, ordered scan', () {
      final all = <Object?>[for (var i = 0; i < scanSteps.length; i++) i];

      Future<void> expectFailure(List<Object?> events, Matcher error) async {
        final output = StringBuffer();
        final progress = _ProbeProgress('none');
        await expectLater(
          reportScan(
            Stream<Object?>.fromIterable(events),
            progress: progress,
            output: output,
          ),
          throwsA(error),
        );
        expect(output.isEmpty, isTrue, reason: 'no success line');
        expect(progress.closes, 1);
      }

      test(
        'a stream that ends after the first step is not a success',
        () => expectFailure(
          <Object?>[0],
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('1 of 5 steps'),
          ),
        ),
      );

      test(
        'a worker that exits before finishing is not a success',
        () => expectFailure(
          <Object?>[0, 1, null, 2],
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('2 of 5 steps'),
          ),
        ),
      );

      test(
        'a worker error is the reported failure',
        () => expectFailure(
          <Object?>[
            0,
            <String>['disk unreadable', '#0 scan'],
          ],
          isA<RemoteError>().having(
            (error) => error.toString(),
            'message',
            'disk unreadable',
          ),
        ),
      );

      test(
        'a step out of order is a protocol failure',
        () => expectFailure(
          <Object?>[0, 2],
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('step 3 before step 2'),
          ),
        ),
      );

      test(
        'finishing before every step ran is not a success',
        () => expectFailure(
          <Object?>[0, 1, scanFinished],
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('2 of 5 steps'),
          ),
        ),
      );

      test('every step in order and an explicit finish is a success', () {
        final output = StringBuffer();
        final progress = _ProbeProgress('none');
        return reportScan(
          Stream<Object?>.fromIterable(<Object?>[...all, scanFinished, null]),
          progress: progress,
          output: output,
        ).then((_) {
          expect(output.toString(), 'Scan complete: 5 steps.\n');
          expect(progress.starts, scanSteps.length);
          expect(progress.finishes, scanSteps.length);
        });
      });
    });

    test('a cleanup failure cannot replace a scan failure', () async {
      final output = StringBuffer();
      final error = StateError('scan failed');
      await expectLater(
        reportScan(
          Stream<int>.error(error),
          progress: _ProbeProgress('close'),
          output: output,
        ),
        throwsA(same(error)),
      );
      expect(output.isEmpty, isTrue);
    });
  });

  group('ScanRow', () {
    test('shows the spinner, counter, name, and time on the step', () {
      final row = _Row.start(columns: 60);
      addTearDown(row.dispose);

      row.start();
      expect(
        row.text,
        startsWith('${SpinnerFrames.dots.first} 1/5 Line counts'),
      );
      expect(row.text, endsWith(' 0 s'));
      expect(terminalStringWidth(row.text), 59);

      row.pump(const Duration(seconds: 12));
      expect(row.text, endsWith(' 12 s'));

      row.pump(const Duration(minutes: 3, seconds: 5));
      expect(row.text, endsWith(' 3 min 5 s'));
    });

    test('a new step shows its name and starts the clock again', () {
      final row = _Row.start(columns: 60);
      addTearDown(row.dispose);
      row
        ..start()
        ..pump(const Duration(seconds: 12));
      expect(row.text, endsWith(' 12 s'));

      row.step.value = 1;
      row.pump(const Duration(seconds: 12));

      expect(
        row.text,
        contains(' 2/5 Function complexity and duplicated code'),
      );
      expect(row.text, endsWith(' 0 s'));

      row.pump(const Duration(seconds: 15));
      expect(row.text, endsWith(' 3 s'));
    });

    test('cuts a long name with an ellipsis and keeps the time', () {
      final row = _Row.start(columns: 30, step: 1);
      addTearDown(row.dispose);

      row.start();

      expect(
        row.text,
        '${SpinnerFrames.dots.first} 2/5 Function complex... 0 s',
      );
      expect(terminalStringWidth(row.text), 29);
    });

    test('keeps the time on the step while the row is compact', () {
      final row = _Row.start(columns: 60);
      addTearDown(row.dispose);
      row
        ..start()
        ..pump(const Duration(seconds: 12));
      expect(row.text, endsWith(' 12 s'));

      row
        ..resizeTo(compactRowWidth)
        ..pump(const Duration(seconds: 13));
      expect(row.text, endsWith(' 1/5'));

      // Wide again, in the middle of the same step: the clock kept running.
      row
        ..resizeTo(60)
        ..pump(const Duration(seconds: 15));
      expect(row.text, contains(' 1/5 Line counts'));
      expect(row.text, endsWith(' 15 s'));
    });

    test('below the compact width keeps only the spinner and counter', () {
      final row = _Row.start(columns: compactRowWidth);
      addTearDown(row.dispose);

      row.start();

      expect(row.text, '${SpinnerFrames.dots.first} 1/5');
    });
  });

  test(
    'LiveProgress draws the row, prints finished steps above, and clears',
    () async {
      final output = StringBuffer();
      final progress = LiveProgress(output, colors: false, columns: () => 60)
        ..started(0);
      // The first frame runs from a zero-delay timer that the host created.
      await Future<void>.delayed(Duration.zero);
      progress
        ..finished(0, const Duration(milliseconds: 900))
        ..started(1)
        ..close();

      final written = output.toString();
      expect(
        written,
        startsWith('\r${SpinnerFrames.dots.first} 1/5 Line counts'),
      );
      expect(written, contains('\r\x1b[K  ✓ 1/5 Line counts  0.9 s\n'));
      expect(written, endsWith('\r\x1b[K'));
    },
  );

  test('formatElapsed switches units as the time grows', () {
    expect(formatElapsed(const Duration(milliseconds: 940)), '0 s');
    expect(
      formatElapsed(const Duration(milliseconds: 940), tenths: true),
      '0.9 s',
    );
    expect(formatElapsed(const Duration(seconds: 12), tenths: true), '12 s');
    expect(formatElapsed(const Duration(minutes: 3, seconds: 5)), '3 min 5 s');
    expect(
      formatElapsed(const Duration(minutes: 1234, seconds: 5)),
      '1234 min 5 s',
    );
  });

  test(
    'outside a terminal, reports plain lines and keeps stdout for the report',
    () async {
      final result = await Process.run(
        Platform.resolvedExecutable,
        <String>['run', 'example/inline_progress.dart', '5'],
        workingDirectory: Directory.current.path,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
      // `dart run` reports build-hook progress itself, on stdout or on
      // stderr depending on the SDK, and with no line break after it.
      final hookProgress = RegExp(r'Running (build|link) hooks\.\.\.');
      final stdoutText = (result.stdout as String).replaceAll(hookProgress, '');
      final stderrText = (result.stderr as String).replaceAll(hookProgress, '');
      expect(result.exitCode, 0, reason: '$stdoutText\n$stderrText');

      expect(stdoutText, contains('Scan complete: 5 steps.'));
      expect(stdoutText, isNot(contains('Line counts')));

      expect(stderrText, isNot(contains('\x1b')));
      expect(stderrText, isNot(contains('\r')));
      final lines = const LineSplitter().convert(stderrText);
      expect(
        lines,
        containsAllInOrder(<Matcher>[
          equals('1/5 Line counts...'),
          matches(RegExp(r'^1/5 Line counts  \d+\.\d s$')),
          equals('5/5 Report...'),
          matches(RegExp(r'^5/5 Report  \d+\.\d s$')),
        ]),
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

final class _ReportOutput implements Stdout {
  _ReportOutput([this.error]);
  final StateError? error;
  final text = StringBuffer();

  @override
  Future<void> close() async {}

  @override
  void writeln([Object? object = '']) {
    if (error case final failure?) throw failure;
    text.writeln(object);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _ProbeProgress implements ScanProgress {
  _ProbeProgress(this.failure);
  final String failure;
  int starts = 0;
  int finishes = 0;
  int closes = 0;

  @override
  void started(int index) {
    starts++;
    if (failure == 'started') throw StateError('closed');
    if (failure == 'frame') {
      scheduleMicrotask(() => throw StateError('frame write failed'));
    }
  }

  @override
  void finished(int index, Duration took) {
    finishes++;
    if (failure == 'finished') throw StateError('closed');
  }

  @override
  void close() {
    closes++;
    if (failure == 'close') throw StateError('cleanup failed');
  }
}

/// [ScanRow] mounted in an inline host that the test paces frame by frame.
final class _Row {
  _Row._(
    this.step,
    this._host,
    this._binding,
    this._output,
    this._resizes,
    this._columns,
  );

  factory _Row.start({required int columns, int step = 0}) {
    final notifier = ValueNotifier<int>(step);
    final output = StringBuffer();
    final width = <int>[columns];
    // Closed by dispose().
    // ignore: close_sinks
    final resizes = StreamController<void>(sync: true);
    final mounted = createInlineHostForTesting(
      child: ScanRow(step: notifier),
      sink: output,
      columns: () => width[0],
      resizes: resizes.stream,
    );
    return _Row._(
      notifier,
      mounted.host,
      mounted.binding,
      output,
      resizes,
      width,
    );
  }

  final ValueNotifier<int> step;
  final InlineHost _host;
  final TuiBinding _binding;
  final StringBuffer _output;
  final StreamController<void> _resizes;
  final List<int> _columns;

  /// The row as last drawn, without control sequences.
  String get text => _output
      .toString()
      .split('\r')
      .last
      .replaceAll(RegExp(r'\x1b\[[0-9;?]*[A-Za-z]'), '');

  /// Mounts the row and starts its clocks at frame time zero.
  ///
  /// `LayoutBuilder` builds its subtree during the first layout, which is
  /// after that frame ticked, so the spinner takes its start from the frame
  /// that follows.
  void start() {
    pump();
    pump();
  }

  void pump([Duration timestamp = Duration.zero]) {
    _binding.debugFlushFrame(timestamp);
  }

  /// Reports a new terminal width, as a resize notification would.
  void resizeTo(int columns) {
    _columns[0] = columns;
    _resizes.add(null);
  }

  void dispose() {
    _host.dispose();
    step.dispose();
    unawaited(_resizes.close());
  }
}
