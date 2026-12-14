import 'package:noir/noir.dart';
import 'package:noir/src/app/driver.dart';
import 'package:test/test.dart';

/// `waitStable` measures its budget on the host's monotonic clock: it never
/// sleeps past the time it has left, and a quiet poll that lands after the
/// deadline does not count. A fake clock and sleep make each case exact.
void main() {
  test(
    'a final quiet poll that lands after the deadline is rejected',
    () async {
      final time = _FakeTime(lateBy: const Duration(milliseconds: 5));
      final host = time.host();
      addTearDown(host.dispose);

      final result = await host.waitStable(timeoutMs: 40);

      expect(result['stable'], isFalse);
      expect(
        time.sleeps,
        const [Duration(milliseconds: 25), Duration(milliseconds: 15)],
        reason: 'the last sleep is cut to the 15 ms left of the budget',
      );
    },
  );

  test('a final quiet poll that lands on the deadline counts', () async {
    final time = _FakeTime();
    final host = time.host();
    addTearDown(host.dispose);

    final result = await host.waitStable(timeoutMs: 40);

    expect(result['stable'], isTrue);
    expect(time.now, const Duration(milliseconds: 40));
  });

  test('a poll that finds a frame scheduled restarts the count', () async {
    final time = _FakeTime();
    final host = time.host();
    addTearDown(host.dispose);
    host.binding.runApp(const Text('x'));
    // The mount scheduled the first frame, which the first poll sees. The
    // frame runs during the second sleep, so two quiet polls end the wait.
    expect(host.binding.debugHasScheduledFrame, isTrue);
    time.onSleep = () {
      if (time.sleeps.length == 2) host.binding.debugFlushFrame();
    };

    final result = await host.waitStable(timeoutMs: 75);

    expect(result['stable'], isTrue);
    expect(time.sleeps, hasLength(3));
    expect(time.now, const Duration(milliseconds: 75));
  });

  test('an exhausted budget does not sleep at all', () async {
    final time = _FakeTime();
    final host = time.host();
    addTearDown(host.dispose);

    final result = await host.waitStable(timeoutMs: 0);

    expect(result['stable'], isFalse);
    expect(time.sleeps, isEmpty);
  });
}

/// A clock that only moves when the host sleeps, by the requested duration
/// plus [lateBy] on each sleep shorter than a full poll interval.
final class _FakeTime {
  _FakeTime({this.lateBy = Duration.zero});

  final Duration lateBy;
  final List<Duration> sleeps = <Duration>[];
  Duration now = Duration.zero;
  void Function()? onSleep;

  DriverHost host() => DriverHost.create(
    width: 8,
    height: 2,
    clock: () => now,
    sleep: (duration) async {
      sleeps.add(duration);
      now += duration;
      if (duration < const Duration(milliseconds: 25)) now += lateBy;
      onSleep?.call();
    },
  );
}
