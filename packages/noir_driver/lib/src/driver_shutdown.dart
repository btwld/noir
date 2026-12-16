import 'dart:async';

import 'driver_polling.dart';

/// One driven process's shutdown, shared by every call that ends or awaits it.
///
/// The resources a launch acquires for the process — its VM service
/// connection and its temporary workspace — are released by [release] after
/// the process has exited, exactly once, whichever call observed or caused
/// the exit, including an exit nobody waited for. Every step is attempted even
/// when an earlier one fails, and the first failure is what [closed] reports.
///
/// A launch that fails and a driver that quits, is killed, or waits for its
/// app all end the process through this one path. Internal to the driver
/// client.
final class DriverShutdown {
  /// Takes ownership of the process behind [exitCode].
  ///
  /// [terminate] ends the process immediately; it is called at most once.
  /// [release] runs in order once the process has exited.
  DriverShutdown({
    required Future<int> exitCode,
    required void Function() terminate,
    required List<FutureOr<void> Function()> release,
  }) : _terminate = terminate {
    _closed = () async {
      final code = await exitCode;
      _exited = true;
      await releaseInOrder(release);
      return code;
    }();
    // Errors reach the calls that await [closed]; with none, a failed release
    // is not an unhandled error of whichever zone launched the app.
    _closed.ignore();
  }

  final void Function() _terminate;
  late final Future<int> _closed;
  Future<int>? _inFlight;
  bool _exited = false;
  bool _terminated = false;

  /// Whether the process has exited. Release may still be running.
  bool get hasExited => _exited;

  /// Whether [terminate] has been requested.
  bool get isTerminated => _terminated;

  /// Completes with the exit code once the process has exited and every
  /// release step has run, or with the first release failure.
  Future<int> get closed => _closed;

  /// Ends the process immediately unless it has already exited. Idempotent.
  void terminate() {
    if (_exited || _terminated) return;
    _terminated = true;
    _terminate();
  }

  /// Waits for [closed] within [deadline].
  ///
  /// On expiry the process is terminated and a [TimeoutException] carrying
  /// the deadline's budget is thrown; release still follows the exit.
  Future<int> wait(PollDeadline deadline) => deadline.bound(
    _closed,
    onExpired: () {
      terminate();
      throw TimeoutException(
        'Waiting for the driven app to exit',
        deadline.budget,
      );
    },
  );

  /// Starts the one shutdown, or returns the one already in flight.
  ///
  /// A new shutdown sends [request], when given, unless the process has
  /// already exited or been terminated, and terminates the process if the
  /// request fails. It then waits for [closed] within [timeout]. Concurrent
  /// and repeated calls receive the identical future, so they share one
  /// outcome. Only a shutdown that ran out of time is forgotten, so a later
  /// call waits again for the process it already terminated.
  Future<int> shutdown(
    Duration timeout, {
    Future<void> Function(PollDeadline deadline)? request,
  }) => _inFlight ??= _shutdown(PollDeadline(timeout), request);

  Future<int> _shutdown(
    PollDeadline deadline,
    Future<void> Function(PollDeadline deadline)? request,
  ) async {
    try {
      if (request != null && !_exited && !_terminated) {
        try {
          await request(deadline);
        } on Object {
          // A request that fails means the app cannot acknowledge it.
          terminate();
        }
      }
      return await wait(deadline);
    } on TimeoutException {
      _inFlight = null;
      rethrow;
    }
  }
}

/// Runs every step of [steps] in order, then rethrows the first failure.
///
/// A step that fails does not stop the ones after it. Internal to the driver
/// client.
Future<void> releaseInOrder(List<FutureOr<void> Function()> steps) async {
  Object? firstError;
  StackTrace? firstStackTrace;
  for (final step in steps) {
    try {
      await step();
    } on Object catch (error, stackTrace) {
      if (firstError == null) {
        firstError = error;
        firstStackTrace = stackTrace;
      }
    }
  }
  if (firstError != null) {
    Error.throwWithStackTrace(firstError, firstStackTrace!);
  }
}
