import 'dart:async';

import 'package:noir_driver/src/app_output.dart';
import 'package:test/test.dart';

/// A driven app's output reaches the report callback line by line from both
/// streams, which stay drained however the callback or the streams fail.
void main() {
  late StreamController<List<int>> out;
  late StreamController<List<int>> err;
  late List<String> lines;
  late List<(Object, StackTrace)> failures;

  setUp(() {
    out = StreamController<List<int>>();
    err = StreamController<List<int>>();
    lines = <String>[];
    failures = <(Object, StackTrace)>[];
  });

  Future<void> drain(void Function(String line) report) => drainAppOutput(
    [out.stream, err.stream],
    report,
    onFailure: (error, stackTrace) => failures.add((error, stackTrace)),
  );

  Future<void> close() async {
    await out.close();
    await err.close();
  }

  test('malformed bytes decode to replacement characters', () async {
    final done = drain(lines.add);
    out.add([0x61, 0xff, 0x62, 0x0a, 0x63, 0x0a]);
    err.add([0xc3, 0x0a, 0x64]);
    await close();
    await done;

    expect(lines, containsAll(<String>['a�b', 'c', '�', 'd']));
    expect(failures, isEmpty);
  });

  test('a throwing report is reported once and not called again', () async {
    final failure = StateError('report failed');
    var calls = 0;
    final done = drain((line) {
      calls++;
      throw failure;
    });
    for (var i = 0; i < 3; i++) {
      out.add('out $i\n'.codeUnits);
      err.add('err $i\n'.codeUnits);
    }
    await close();
    await done;

    expect(calls, 1);
    expect(failures, hasLength(1));
    expect(failures.single.$1, same(failure));
    expect(
      failures.single.$2.toString(),
      contains('app_output_test.dart'),
      reason: 'the failure keeps the stack of the throwing callback',
    );
    expect(out.hasListener, isFalse, reason: 'drained to the end');
    expect(err.hasListener, isFalse, reason: 'drained to the end');
  });

  test('a stream error is reported once and lines keep arriving', () async {
    final done = drain(lines.add);
    final readFailure = StateError('read failed');
    out
      ..add('before\n'.codeUnits)
      ..addError(readFailure);
    await pumpEventQueue();
    err.addError(StateError('second'));
    out.add('after\n'.codeUnits);
    err.add('other\n'.codeUnits);
    await close();
    await done;

    expect(lines, containsAll(<String>['before', 'after', 'other']));
    expect(failures, hasLength(1));
    expect(failures.single.$1, same(readFailure));
  });

  test('output keeps draining after the report fails', () async {
    final done = drain((line) => throw StateError('report failed'));
    var delivered = 0;
    // A paused or cancelled subscription would leave these buffered.
    for (var i = 0; i < 1000; i++) {
      out.add('line $i\n'.codeUnits);
      await Future<void>.delayed(Duration.zero);
      if (!out.isPaused) delivered++;
    }
    await close();
    await done;
    expect(delivered, 1000);
    expect(failures, hasLength(1));
  });
}
