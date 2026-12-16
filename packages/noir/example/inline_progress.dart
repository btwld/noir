// Inline progress: one live row on stderr while the report goes to stdout.
//
//   dart run example/inline_progress.dart
//   dart run example/inline_progress.dart 2> progress.log
//
// Dart 3.10 can prefix stdout with hook status even with --verbosity=error.
// With stdout redirected the row still animates on the terminal. Redirect
// stderr to log the start and finish of each step as plain lines.
//
// The simulated scan runs in a second isolate and reports over a port. The
// main isolate stays idle, which is what lets the spinner keep turning. Pass
// a number to set how long each simulated step takes, in milliseconds.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:noir/noir.dart';

/// The steps of the simulated scan, in order.
const scanSteps = <String>[
  'Line counts',
  'Function complexity and duplicated code',
  'Dependency graph',
  'Unused declarations',
  'Report',
];

/// Below this row width, [ScanRow] shows only the spinner and the counter.
const compactRowWidth = 24;

Future<void> main(List<String> arguments) async {
  final stepDuration = Duration(
    milliseconds: arguments.isEmpty ? 900 : int.parse(arguments.single),
  );
  final events = ReceivePort();
  try {
    // The worker reports its own errors and its exit on the same port, so a
    // scan that dies part way through ends the report instead of hanging it.
    await Isolate.spawn(
      _scan,
      (events: events.sendPort, stepDuration: stepDuration),
      onError: events.sendPort,
      onExit: events.sendPort,
    );
    ScanProgress? progress;
    Future<void>? done;
    try {
      final sink = stderr;
      done = sink.done;
      progress = InlineHost.canDrawOn(sink)
          ? LiveProgress(
              sink,
              colors: (Platform.environment['NO_COLOR'] ?? '').isEmpty,
            )
          : PlainProgress(sink);
    } on Object {
      // Some launchers provide no usable stderr. Keep the scan running.
    }
    await reportScan(
      events,
      progress: progress,
      progressDone: done,
      output: stdout,
    );
  } on Object catch (error) {
    // The report on stdout stays empty, and the exit code says why.
    exitCode = 1;
    try {
      stderr.writeln('Scan failed: $error');
    } on Object {
      // The exit code alone reports the failure.
    }
  } finally {
    events.close();
  }
}

/// Sent by the worker once every step has run. Anything else that ends the
/// scan — an error, an exit, or a closed stream — is a failure.
const String scanFinished = 'finished';

/// Follows the scan to completion and writes its result to [output].
///
/// [events] carries the index of each step as it starts, in order, then
/// [scanFinished]. A worker error arrives as the `[message, stack]` pair an
/// isolate's error port sends and is rethrown as a [RemoteError]; `null` is
/// the worker's exit. The success line is written only after every step has
/// started in order and the worker has said it finished. Otherwise this
/// throws and writes nothing to [output].
///
/// Progress is optional: a reporter that fails is stopped, and the result or
/// the scan's own error is unchanged.
Future<void> reportScan(
  Stream<Object?> events, {
  required ScanProgress? progress,
  required StringSink output,
  Future<void>? progressDone,
}) async {
  var reporter = progress;
  void stopProgress() {
    final active = reporter;
    reporter = null;
    try {
      active?.close();
    } on Object {
      // Reporting is optional. Preserve the scan result or its original error.
    }
  }

  /// Runs one reporter step. The live row also writes from timers, so guard
  /// the whole zone: only the reporter is stopped by its failures.
  void report(void Function(ScanProgress active) step) {
    final active = reporter;
    if (active == null) return;
    runZonedGuarded(() => step(active), (_, _) => stopProgress());
  }

  // An IOSink can fail after write() returns. Never wait for stderr to close.
  if (progressDone != null) {
    unawaited(
      progressDone.then<void>(
        (_) => stopProgress(),
        onError: (Object _) => stopProgress(),
      ),
    );
  }

  final watch = Stopwatch();
  var started = 0;
  var finished = false;
  try {
    await for (final event in events) {
      if (event is int) {
        if (event != started) {
          throw StateError(
            'The scan reported step ${event + 1} before step ${started + 1}.',
          );
        }
        final previous = started - 1;
        final took = watch.elapsed;
        report((active) {
          if (previous >= 0) active.finished(previous, took);
          active.started(event);
        });
        started++;
        watch
          ..reset()
          ..start();
        continue;
      }
      if (event == scanFinished && started == scanSteps.length) {
        final took = watch.elapsed;
        report((active) => active.finished(started - 1, took));
        finished = true;
        break;
      }
      if (event case [final String message, final String stack]) {
        throw RemoteError(message, stack);
      }
      // The worker exited, or finished early.
      break;
    }
    if (!finished) {
      throw StateError(
        'The scan stopped after $started of ${scanSteps.length} steps.',
      );
    }
  } finally {
    stopProgress();
  }

  output.writeln('Scan complete: ${scanSteps.length} steps.');
}

/// The simulated work. It only waits, where a real scan would compute.
Future<void> _scan(({SendPort events, Duration stepDuration}) job) async {
  for (var index = 0; index < scanSteps.length; index++) {
    job.events.send(index);
    await Future<void>.delayed(job.stepDuration);
  }
  job.events.send(scanFinished);
}

/// Where the scan reports each step.
abstract interface class ScanProgress {
  /// Step [index] has begun.
  void started(int index);

  /// Step [index] ended after [took].
  void finished(int index, Duration took);

  /// Releases whatever the reporter holds.
  void close();
}

/// Draws the running step as one live row and prints finished steps above it.
final class LiveProgress implements ScanProgress {
  /// Reports on [sink], which must be a terminal the host can draw on.
  ///
  /// [columns] is only needed for a sink that is not a terminal stream.
  LiveProgress(this._sink, {required bool colors, int Function()? columns})
    : _colors = colors,
      _columns = columns;

  final StringSink _sink;
  final bool _colors;
  final int Function()? _columns;
  final ValueNotifier<int> _step = ValueNotifier<int>(0);
  InlineHost? _host;

  @override
  void started(int index) {
    _step.value = index;
    // The row is mounted when the first step starts, so its clock starts
    // with the step and not with the program.
    _host ??= InlineHost.start(
      sink: _sink,
      columns: _columns,
      colors: _colors,
      child: ScanRow(step: _step),
    );
  }

  @override
  void finished(int index, Duration took) {
    _host?.printAbove('  ✓ ${describeFinishedStep(index, took)}');
  }

  @override
  void close() {
    try {
      _host?.dispose();
    } finally {
      _step.dispose();
    }
  }
}

/// Logs the start and finish of each step on a redirected stream.
final class PlainProgress implements ScanProgress {
  /// Reports on [sink] without any control sequence.
  PlainProgress(this._sink);

  final StringSink _sink;

  @override
  void started(int index) {
    _sink.writeln('${index + 1}/${scanSteps.length} ${scanSteps[index]}...');
  }

  @override
  void finished(int index, Duration took) {
    _sink.writeln(describeFinishedStep(index, took));
  }

  @override
  void close() {}
}

/// The line for a finished step, such as `1/5 Line counts  0.9 s`.
String describeFinishedStep(int index, Duration took) =>
    '${index + 1}/${scanSteps.length} ${scanSteps[index]}  '
    '${formatElapsed(took, tenths: true)}';

/// Formats [elapsed] as `12 s` or `3 min 5 s`.
///
/// With [tenths], a time under ten seconds keeps one decimal: `0.9 s`.
String formatElapsed(Duration elapsed, {bool tenths = false}) {
  if (elapsed.inMinutes > 0) {
    return '${elapsed.inMinutes} min ${elapsed.inSeconds % 60} s';
  }
  if (tenths && elapsed.inSeconds < 10) {
    return '${(elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s';
  }
  return '${elapsed.inSeconds} s';
}

/// The live row: spinner, counter, step name, and time on the step so far.
///
/// The name takes the space the other parts leave and is cut with an
/// ellipsis. Below [compactRowWidth] the name and the time are dropped.
///
/// The step clock belongs to this widget's state, not to the label that
/// shows it. A narrow terminal hides the label, and the clock keeps running
/// for when the terminal is wide again.
class ScanRow extends StatefulWidget {
  /// Shows the step whose index [step] holds.
  const ScanRow({required this.step, super.key});

  /// Index into [scanSteps] of the running step.
  final ValueListenable<int> step;

  @override
  State<ScanRow> createState() => _ScanRowState();
}

class _ScanRowState extends State<ScanRow>
    with SingleTickerProviderStateMixin<ScanRow> {
  late final Ticker _clock;

  /// Frame time at the last tick, and frame time when the running step began.
  ///
  /// Reading frame time from a [Ticker] costs no timer of its own, and lets a
  /// test advance the clock by pumping frames.
  var _now = Duration.zero;
  var _stepBegan = Duration.zero;

  Duration get _onStep => _now - _stepBegan;

  @override
  void initState() {
    super.initState();
    widget.step.addListener(_handleStepChange);
    _clock = createTicker(_handleTick)..start();
  }

  @override
  void didUpdateWidget(ScanRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.step, widget.step)) {
      oldWidget.step.removeListener(_handleStepChange);
      widget.step.addListener(_handleStepChange);
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    widget.step.removeListener(_handleStepChange);
    super.dispose();
  }

  void _handleTick(Duration elapsed) {
    final shown = _onStep.inSeconds;
    _now = elapsed;
    // The label shows whole seconds, so that is how often it repaints.
    if (_onStep.inSeconds != shown) {
      setState(() {});
    }
  }

  void _handleStepChange() => setState(() => _stepBegan = _now);

  @override
  Widget build(BuildContext context) {
    final index = widget.step.value;
    final counter = Text(' ${index + 1}/${scanSteps.length} ');
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (width != null && width < compactRowWidth) {
          return Row(children: <Widget>[const Spinner(), counter]);
        }
        return Row(
          children: <Widget>[
            const Spinner(),
            counter,
            Expanded(
              child: Text(
                scanSteps[index],
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              ' ${formatElapsed(_onStep)}',
              style: TextStyle(color: Theme.of(context).textMuted),
            ),
          ],
        );
      },
    );
  }
}
