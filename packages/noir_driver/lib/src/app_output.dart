import 'dart:async';
import 'dart:convert';

/// Delivers a driven app's output to [report] line by line, from each of
/// [streams], and completes once every stream has ended.
///
/// Bytes that are not valid UTF-8 decode to U+FFFD, so malformed output
/// never stops a stream. Every stream is drained to its end whatever else
/// happens, so the app never blocks writing to a full pipe. The first
/// failure — [report] throwing, or a stream reporting an error — goes to
/// [onFailure] once, with its own stack trace, and later ones are dropped.
/// After [report] throws, it is not called again. Internal to the driver
/// client.
Future<void> drainAppOutput(
  List<Stream<List<int>>> streams,
  void Function(String line) report, {
  required void Function(Object error, StackTrace stackTrace) onFailure,
}) {
  var reporting = true;
  var failed = false;
  void fail(Object error, StackTrace stackTrace) {
    if (failed) return;
    failed = true;
    onFailure(error, stackTrace);
  }

  void deliver(String line) {
    if (!reporting) return;
    try {
      report(line);
    } on Object catch (error, stackTrace) {
      reporting = false;
      fail(error, stackTrace);
    }
  }

  return Future.wait(<Future<void>>[
    for (final stream in streams)
      () {
        final done = Completer<void>();
        stream
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter())
            .listen(deliver, onError: fail, onDone: done.complete);
        return done.future;
      }(),
  ]);
}
