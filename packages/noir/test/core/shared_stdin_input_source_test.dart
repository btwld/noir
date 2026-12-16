import 'dart:async';

import 'package:noir/src/core/input.dart';
import 'package:noir/src/core/stdin_input_driver.dart';
import 'package:test/test.dart';

/// Standard input accepts one listener for the life of a Dart program, and a
/// subscription that is only paused keeps the program running. The shared
/// source lends that one subscription to one reader at a time, lets a reader
/// that starts right after another take it over, and releases it once no
/// reader has wanted it for a turn of the event loop.
void main() {
  test('lends the subscription to one reader at a time', () {
    final stdin = _OnceInput();
    final shared = SharedStdinInputSource(stdin);
    final read = <List<int>>[];
    final reader = shared.listen(read.add);
    addTearDown(reader.cancel);

    expect(shared.canListen, isFalse);
    expect(
      () => shared.listen((_) {}),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('already being read'),
        ),
      ),
    );
    stdin.add([1, 2]);
    expect(read, [
      [1, 2],
    ]);
  });

  test('a reader that starts in the same turn takes it over', () async {
    final stdin = _OnceInput();
    final shared = SharedStdinInputSource(stdin);
    final first = <List<int>>[];
    await shared.listen(first.add).cancel();
    expect(stdin.paused, isTrue, reason: 'nothing is read between readers');

    final second = <List<int>>[];
    final reader = shared.listen(second.add);
    stdin.add([3]);
    await Future<void>.delayed(Duration.zero);
    expect(stdin.listens, 1);
    expect(stdin.cancelled, isFalse, reason: 'held by the second reader');
    expect(first, isEmpty);
    expect(second, [
      [3],
    ]);
    await reader.cancel();
  });

  test('is released one turn after its last reader', () async {
    final stdin = _OnceInput();
    final shared = SharedStdinInputSource(stdin);
    await shared.listen((_) {}).cancel();
    expect(stdin.cancelled, isFalse);

    await Future<void>.delayed(Duration.zero);
    expect(stdin.cancelled, isTrue, reason: 'so the program can exit');
    expect(shared.canListen, isFalse);
    expect(
      () => shared.listen((_) {}),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('released'),
        ),
      ),
    );
    expect(stdin.listens, 1);
  });

  test('pausing a reader pauses the input', () {
    final stdin = _OnceInput();
    final shared = SharedStdinInputSource(stdin);
    final reader = shared.listen((_) {});
    addTearDown(reader.cancel);

    reader.pause();
    expect(stdin.paused, isTrue);
    expect(reader.isPaused, isTrue);
    reader.resume();
    expect(stdin.paused, isFalse);
  });

  test('the end of input ends the reader and every later one', () async {
    final stdin = _OnceInput();
    final shared = SharedStdinInputSource(stdin);
    var done = false;
    shared.listen((_) {}).onDone(() => done = true);

    await stdin.end();
    expect(done, isTrue);
    expect(shared.canListen, isFalse);
    expect(
      () => shared.listen((_) {}),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('ended'),
        ),
      ),
    );
  });

  test('a read error goes to the reader that holds the input', () {
    final stdin = _OnceInput();
    final shared = SharedStdinInputSource(stdin);
    final errors = <Object>[];
    final reader = shared.listen((_) {})..onError(errors.add);
    addTearDown(reader.cancel);

    final error = StateError('read failed');
    stdin.fail(error);
    expect(errors, [same(error)]);
  });

  test('a full-screen input driver can follow another reader', () async {
    final stdin = _OnceInput();
    final shared = SharedStdinInputSource(stdin);
    await shared.listen((_) {}).cancel();

    final keys = <KeyEvent>[];
    final dispatcher = InputDispatcher()..onKey(keys.add);
    final driver = StdinInputDriver(dispatcher, source: shared);
    expect(driver.start(), isTrue);
    stdin.add('a'.codeUnits);
    expect(keys.single.logicalKey, LogicalKeyboardKey.keyA);

    driver.stop();
    await Future<void>.delayed(Duration.zero);
    expect(stdin.cancelled, isTrue);
    expect(stdin.listens, 1);
  });

  group('a reader that takes over in another zone', () {
    // Two guarded zones stand in for a prompt that finished and a
    // full-screen app that starts in the same turn. Each reader's callbacks
    // run, and report their failures, in the zone it listened from.
    late _OnceInput source;
    late SharedStdinInputSource shared;
    late List<Object> firstErrors;
    late List<Object> secondErrors;
    late Zone first;
    late Zone second;

    setUp(() {
      source = _OnceInput();
      shared = SharedStdinInputSource(source);
      firstErrors = <Object>[];
      secondErrors = <Object>[];
      runZonedGuarded(() => first = Zone.current, (e, _) => firstErrors.add(e));
      runZonedGuarded(
        () => second = Zone.current,
        (e, _) => secondErrors.add(e),
      );
      first.run(() => shared.listen((_) {}).cancel());
    });

    test('receives data in its own zone', () {
      final zones = <Zone>[];
      second.run(() => shared.listen((_) => zones.add(Zone.current)));
      source.add([1]);
      expect(zones, [same(second)]);
    });

    test('reports a throwing data callback to its own zone', () {
      final failure = StateError('key handler failed');
      second.run(() => shared.listen((_) => throw failure));
      source.add([1]);
      expect(secondErrors, [same(failure)]);
      expect(firstErrors, isEmpty);
    });

    test('handles read errors in its own zone', () {
      final zones = <Zone>[];
      second.run(
        () => shared.listen((_) {}).onError((Object error) {
          zones.add(Zone.current);
        }),
      );
      source.fail(StateError('read failed'));
      expect(zones, [same(second)]);
    });

    test('reports a throwing error handler to its own zone', () {
      final failure = StateError('error handler failed');
      second.run(
        () => shared.listen((_) {}).onError((Object _) => throw failure),
      );
      source.fail(StateError('read failed'));
      expect(secondErrors, [same(failure)]);
      expect(firstErrors, isEmpty);
    });

    test('reports an unhandled read error to its own zone', () {
      final failure = StateError('read failed');
      second.run(() => shared.listen((_) {}));
      source.fail(failure);
      expect(secondErrors, [same(failure)]);
      expect(firstErrors, isEmpty);
    });

    test('is told the input ended in its own zone', () async {
      final zones = <Zone>[];
      final failure = StateError('done handler failed');
      second.run(
        () => shared.listen((_) {}).onDone(() {
          zones.add(Zone.current);
          throw failure;
        }),
      );
      await source.end();
      expect(zones, [same(second)]);
      expect(secondErrors, [same(failure)]);
      expect(firstErrors, isEmpty);
    });
  });
}

/// A terminal standard input: listened to at most once, as Dart's is.
final class _OnceInput implements StdinInputSource {
  final _bytes = StreamController<List<int>>(sync: true);
  int listens = 0;
  bool cancelled = false;
  // The source under test owns and cancels it; this keeps a handle to see
  // whether it is paused.
  // ignore: cancel_subscriptions
  StreamSubscription<List<int>>? _subscription;

  bool get paused => _subscription?.isPaused ?? false;

  @override
  bool get hasTerminal => true;

  @override
  bool lineMode = true;

  @override
  bool echoMode = true;

  @override
  StreamSubscription<List<int>> listen(void Function(List<int>) onData) {
    listens++;
    _bytes.onCancel = () => cancelled = true;
    return _subscription = _bytes.stream.listen(onData);
  }

  void add(List<int> bytes) => _bytes.add(bytes);

  void fail(Object error) => _bytes.addError(error);

  Future<void> end() async {
    await _bytes.close();
    await Future<void>.delayed(Duration.zero);
  }
}
