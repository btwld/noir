import 'package:meta/meta.dart';

/// Runs a sequence of cleanup actions to completion while retaining only the
/// first failure, then rethrows it with its original stack trace.
///
/// Framework- and app-layer teardown paths share this first-error-wins shape:
/// every action is attempted, later failures are swallowed, and the earliest
/// error escapes after the whole sequence (and any `finally` state reset) has
/// run. Internal to the framework — not exported from any barrel.
@internal
final class FirstErrorRecorder {
  Object? _error;
  StackTrace? _stackTrace;

  /// Runs [action], recording its error only when no earlier error exists.
  void attempt(void Function() action) {
    try {
      action();
    } on Object catch (error, stackTrace) {
      _error ??= error;
      _stackTrace ??= stackTrace;
    }
  }

  /// Rethrows the first recorded error with its stack trace, if any.
  void rethrowFirst() {
    final error = _error;
    if (error != null) {
      Error.throwWithStackTrace(error, _stackTrace!);
    }
  }
}

/// Attempts every [cleanup] step on a path that already failed with [error],
/// then rethrows [error] with its original [stackTrace].
///
/// The rollback counterpart of [FirstErrorRecorder]: the failure that led
/// here is the first error, so a cleanup step that also fails never replaces
/// it, and every later step still runs.
@internal
Never rethrowAfterCleanup(
  Object error,
  StackTrace stackTrace,
  Iterable<void Function()> cleanup,
) {
  for (final step in cleanup) {
    try {
      step();
    } on Object {
      // The failure that led here remains the one reported.
    }
  }
  Error.throwWithStackTrace(error, stackTrace);
}
