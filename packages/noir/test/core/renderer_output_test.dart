import 'dart:async';
import 'dart:io';

import 'package:noir/noir_low_level.dart';
import 'package:test/test.dart';

/// OpenTUI writes and flushes each frame natively. Rendering must not start
/// an asynchronous flush of Dart's stdout: that binds the sink, so an
/// immediate write is rejected, and its failure would escape unhandled.
void main() {
  test('render leaves Dart stdout writable and raises no async error', () {
    // A fake that holds nothing open.
    // ignore: close_sinks
    final out = _BindingStdout();
    final errors = <Object>[];
    runZonedGuarded(() {
      IOOverrides.runZoned(() {
        final renderer = Renderer.create(4, 1, testing: true);
        addTearDown(renderer.dispose);
        renderer.render(force: true);
        // A program's own output right after a frame.
        stdout.write('after frame');
      }, stdout: () => out);
    }, (error, _) => errors.add(error));

    expect(out.written, <String>['after frame']);
    return Future<void>.delayed(Duration.zero, () => expect(errors, isEmpty));
  });
}

/// Mimics an IOSink: a flush binds the sink until it completes, and this
/// one fails, as it does once the terminal has gone away.
final class _BindingStdout implements Stdout {
  final List<String> written = <String>[];
  bool _bound = false;

  @override
  Future<void> flush() {
    _bound = true;
    return Future<void>.delayed(Duration.zero, () {
      _bound = false;
      throw const StdoutException('broken pipe');
    });
  }

  @override
  void write(Object? object) {
    if (_bound) throw StateError('StreamSink is bound to a stream');
    written.add('$object');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
