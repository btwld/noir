@TestOn('vm')
@Tags(['safe-process-spawning'])
library;

import 'dart:async';
import 'dart:io';

import 'package:noir_driver/noir_driver.dart';
import 'package:noir_driver/src/driver_polling.dart';
import 'package:noir_driver/src/driver_shutdown.dart';
import 'package:test/test.dart';
import 'package:vm_service/vm_service.dart';

const _probe = 'test/fixtures/driver_stalled_service_probe.dart';

/// Every way a driven process ends shares one shutdown and one release.
void main() {
  group('NoirDriver shutdown', () {
    test('concurrent quits share one future and send one request', () async {
      final output = <String>[];
      final driver = await NoirDriver.launch(_probe, onAppOutput: output.add);
      addTearDown(driver.kill);

      final first = driver.quit();
      final second = driver.quit();

      expect(second, same(first));
      expect(await first, 0);
      expect(await driver.quit(), 0, reason: 'a finished shutdown is reused');
      expect(output.where((line) => line == 'quit requested'), hasLength(1));
    });

    test('kill during a pending quit kills and joins that shutdown', () async {
      final driver = await NoirDriver.launch(
        _probe,
        arguments: ['--ignore-quit'],
        onAppOutput: (_) {},
      );
      addTearDown(driver.kill);

      final quitting = driver.quit();
      final killing = driver.kill();

      expect(killing, same(quitting));
      expect(await killing.timeout(const Duration(seconds: 5)), isNot(0));
    });

    test('a natural exit releases the connection and workspace once', () async {
      var deletions = 0;
      final driver = await _launchTracked(
        arguments: ['--exit-after-ready'],
        onDelete: () => deletions++,
      );
      addTearDown(driver.kill);

      expect(await driver.waitForExit(), 7);
      expect(deletions, 1, reason: 'released once the process has exited');
      await expectLater(
        driver.info().timeout(const Duration(seconds: 2)),
        throwsA(_disposedConnection),
      );

      expect(await driver.quit(), 7);
      expect(await driver.kill(), 7);
      expect(await driver.waitForExit(), 7);
      expect(deletions, 1, reason: 'release never runs twice');
    });

    test(
      'a failing release step keeps the first error and runs the rest',
      () async {
        final failure = StateError('workspace delete failed');
        var deletions = 0;
        final driver = await _launchTracked(
          onDelete: () {
            deletions++;
            throw failure;
          },
        );

        await expectLater(driver.quit(), throwsA(same(failure)));
        await expectLater(driver.kill(), throwsA(same(failure)));
        await expectLater(driver.waitForExit(), throwsA(same(failure)));
        expect(deletions, 1);
        await expectLater(
          driver.info().timeout(const Duration(seconds: 2)),
          throwsA(_disposedConnection),
          reason: 'the connection is released after the failed step',
        );
      },
    );

    test('an acknowledged quit that outlives its budget is killed', () async {
      final acknowledged = Completer<void>();
      var deletions = 0;
      final driver = await _launchTracked(
        arguments: ['--ignore-quit'],
        onAppOutput: (line) {
          if (line == 'quit acknowledged') acknowledged.complete();
        },
        onDelete: () => deletions++,
      );
      addTearDown(driver.kill);

      // Long enough for the request to be acknowledged, short of the exit
      // the app never makes.
      const budget = Duration(seconds: 1);
      await expectLater(
        driver
            .quit(timeout: budget)
            .timeout(
              const Duration(seconds: 5),
              onTimeout: () => throw StateError('quit exceeded its deadline'),
            ),
        throwsA(
          isA<TimeoutException>().having((e) => e.duration, 'budget', budget),
        ),
      );
      await acknowledged.future.timeout(const Duration(seconds: 5));

      // The timed-out shutdown is not reused: this waits for the kill.
      expect(
        await driver.waitForExit(timeout: const Duration(seconds: 5)),
        isNot(0),
      );
      expect(await driver.quit(), isNot(0));
      expect(deletions, 1);
    });

    test('a failed launch releases its workspace once', () async {
      final deleted = Completer<void>();
      var deletions = 0;
      await expectLater(
        _launchTracked(
          // Spent before the process has even started, so the start lands
          // after the launch has already failed.
          timeout: Duration.zero,
          onDelete: () {
            deletions++;
            if (!deleted.isCompleted) deleted.complete();
          },
        ),
        throwsA(isA<TimeoutException>()),
      );

      await deleted.future.timeout(const Duration(seconds: 10));
      // Give a duplicate release the chance to show up.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(deletions, 1);
    });
  });

  group('DriverShutdown', () {
    test('releases only after the exit, once, in order', () async {
      final exit = Completer<int>();
      final events = <String>[];
      final shutdown = DriverShutdown(
        exitCode: exit.future,
        terminate: () => events.add('terminate'),
        release: [() => events.add('workspace'), () => events.add('service')],
      );

      final waiting = shutdown.wait(PollDeadline(const Duration(seconds: 5)));
      shutdown
        ..terminate()
        ..terminate();
      await Future<void>.delayed(Duration.zero);
      expect(events, ['terminate'], reason: 'nothing is released while alive');

      exit.complete(3);
      expect(await waiting, 3);
      expect(await shutdown.shutdown(Duration.zero), 3);
      expect(events, ['terminate', 'workspace', 'service']);
    });

    test('attempts every release step and reports the first failure', () {
      final first = StateError('first');
      final events = <String>[];
      final shutdown = DriverShutdown(
        exitCode: Future.value(0),
        terminate: () {},
        release: [
          () => throw first,
          () async {
            events.add('second ran');
            throw StateError('second');
          },
          () => events.add('third ran'),
        ],
      );

      return expectLater(shutdown.closed, throwsA(same(first))).then((_) {
        expect(events, ['second ran', 'third ran']);
      });
    });

    test('a failed request terminates; an exited process gets none', () async {
      final exit = Completer<int>();
      var terminations = 0;
      var requests = 0;
      final shutdown = DriverShutdown(
        exitCode: exit.future,
        terminate: () {
          terminations++;
          exit.complete(-9);
        },
        release: const [],
      );

      final code = shutdown.shutdown(
        const Duration(seconds: 5),
        request: (_) async {
          requests++;
          throw StateError('rejected');
        },
      );
      expect(await code, -9);
      expect(terminations, 1);

      final done = DriverShutdown(
        exitCode: Future.value(0),
        terminate: () => terminations++,
        release: const [],
      );
      await done.closed;
      expect(
        await done.shutdown(
          const Duration(seconds: 1),
          request: (_) async => requests++,
        ),
        0,
      );
      expect(requests, 1, reason: 'no request goes to an exited process');
      expect(terminations, 1);
    });
  });
}

final Matcher _disposedConnection = isA<RPCError>().having(
  (error) => error.message,
  'message',
  'Service connection disposed',
);

/// Launches the probe with its workspace deletions reported to [onDelete].
Future<NoirDriver> _launchTracked({
  required void Function() onDelete,
  List<String> arguments = const <String>[],
  void Function(String line)? onAppOutput,
  Duration timeout = const Duration(seconds: 60),
}) {
  final systemTemp = Directory.systemTemp;
  return IOOverrides.runZoned(
    () => NoirDriver.launch(
      _probe,
      arguments: arguments,
      onAppOutput: onAppOutput ?? (_) {},
      timeout: timeout,
    ),
    getSystemTempDirectory: () => _TrackedDirectory(systemTemp, onDelete),
  );
}

/// Reports each deletion after it happened, so a throwing [onDelete] still
/// leaves no directory behind.
class _TrackedDirectory implements Directory {
  _TrackedDirectory(this.directory, this.onDelete);

  final Directory directory;
  final void Function() onDelete;

  @override
  String get path => directory.path;

  @override
  Directory createTempSync([String? prefix]) =>
      _TrackedDirectory(directory.createTempSync(prefix), onDelete);

  @override
  bool existsSync() => directory.existsSync();

  @override
  void deleteSync({bool recursive = false}) {
    directory.deleteSync(recursive: recursive);
    onDelete();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
