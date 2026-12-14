import 'dart:async';

import 'package:noir/noir.dart';
import 'package:noir/noir_low_level.dart';
import 'package:noir/src/app/terminal_session.dart';
import 'package:noir/src/app/tui_binding.dart' show createTuiBindingForTesting;
import 'package:noir/src/core/input.dart'
    show InputDispatcher, InputManagerKernelAccess;
import 'package:test/test.dart';

/// A frame or an input handler that fails where nothing will catch it ends
/// the process. A session that set up the terminal itself restores it first,
/// then lets the original error go. Every other host keeps running so it can
/// recover.
void main() {
  test('an uncaught build failure restores an owned terminal first', () {
    final fixture = _Fixture.owned();
    final error = StateError('build failed');
    fixture.failNextBuild(error);

    expect(
      () => Zone.root.run(fixture.binding.debugFlushFrame),
      throwsA(same(error)),
    );

    expect(fixture.platform.writes.join(), contains('\x1b[?1049l'));
    expect(fixture.disposals, 1, reason: 'the tree was unmounted');
    expect(fixture.binding.renderer, isNull, reason: 'session closed');
  });

  test('a guarded zone keeps an owned session running to recover', () {
    final fixture = _Fixture.owned();
    final error = StateError('build failed');
    fixture.failNextBuild(error);

    expect(fixture.binding.debugFlushFrame, throwsA(same(error)));

    expect(fixture.platform.writes.join(), isNot(contains('\x1b[?1049l')));
    expect(fixture.disposals, 0);
    fixture.binding.debugFlushFrame(const Duration(milliseconds: 16));
    expect(fixture.builds, greaterThan(1), reason: 'the next frame rebuilt');
    fixture.binding.dispose();
  });

  test('a headless host keeps running after an uncaught build failure', () {
    final fixture = _Fixture.headless();
    final error = StateError('build failed');
    fixture.failNextBuild(error);

    expect(
      () => Zone.root.run(fixture.binding.debugFlushFrame),
      throwsA(same(error)),
    );
    expect(fixture.disposals, 0);
    fixture.binding.debugFlushFrame(const Duration(milliseconds: 16));
    fixture.binding.dispose();
  });

  test('a borrowed renderer keeps its host running after a build failure', () {
    final fixture = _Fixture.owned(borrowRenderer: true);
    final error = StateError('build failed');
    fixture.failNextBuild(error);

    expect(
      () => Zone.root.run(fixture.binding.debugFlushFrame),
      throwsA(same(error)),
    );
    expect(fixture.disposals, 0);
    fixture.binding.dispose();
  });

  test('an output failure stops the host and keeps the original error', () {
    final error = StateError('terminal gone');
    var failing = false;
    final fixture = _Fixture.owned(
      render: (renderer) {
        if (failing) throw error;
        renderer.render(force: true);
      },
    );
    failing = true;
    fixture.rebuild.value++;

    expect(fixture.binding.debugFlushFrame, throwsA(same(error)));

    expect(fixture.disposals, 1);
    expect(fixture.platform.writes.join(), contains('\x1b[?1049l'));
    expect(fixture.binding.debugHasScheduledFrame, isFalse);
    // Ending the stopped host again is a no-op.
    fixture.binding.dispose();
  });

  group('input', _inputTests);
}

void _inputTests() {
  KeyEvent key() => KeyEvent(logicalKey: LogicalKeyboardKey.keyA, keyCode: 97);

  test('an uncaught input handler failure restores an owned terminal', () {
    final fixture = _Fixture.owned();
    final error = StateError('handler failed');
    fixture.binding.inputManager.onKey((_) => throw error);

    expect(
      () => Zone.root.run(() => fixture.dispatcher.dispatchKeyEvent(key())),
      throwsA(same(error)),
    );

    expect(fixture.platform.writes.join(), contains('\x1b[?1049l'));
    expect(fixture.disposals, 1, reason: 'the tree was unmounted');
    expect(fixture.binding.renderer, isNull, reason: 'session closed');
  });

  test('a guarded zone keeps an owned session running after a handler', () {
    final fixture = _Fixture.owned();
    final error = StateError('handler failed');
    var fail = true;
    var handled = 0;
    fixture.binding.inputManager.onKey((_) {
      handled++;
      if (fail) throw error;
    });

    expect(
      () => fixture.dispatcher.dispatchKeyEvent(key()),
      throwsA(same(error)),
    );

    expect(fixture.platform.writes.join(), isNot(contains('\x1b[?1049l')));
    expect(fixture.disposals, 0);
    fail = false;
    fixture.dispatcher.dispatchKeyEvent(key());
    expect(handled, 2, reason: 'the next event still reached the handler');
    fixture.binding.dispose();
  });

  test('a headless host keeps running after an uncaught handler failure', () {
    final fixture = _Fixture.headless();
    final error = StateError('handler failed');
    fixture.binding.inputManager.onKey((_) => throw error);

    expect(
      () => Zone.root.run(() => fixture.dispatcher.dispatchKeyEvent(key())),
      throwsA(same(error)),
    );
    expect(fixture.disposals, 0);
    fixture.binding.dispose();
  });
}

final class _Fixture {
  _Fixture._({
    required bool headless,
    bool borrowRenderer = false,
    void Function(Renderer renderer)? render,
  }) {
    final borrowed = borrowRenderer
        ? (Renderer.create(20, 3, testing: true)..setAutoFlush(false))
        : null;
    if (borrowed != null) addTearDown(borrowed.dispose);
    binding = createTuiBindingForTesting(
      width: 20,
      height: 3,
      headless: headless,
      renderer: headless
          ? (Renderer.create(20, 3, testing: true)..setAutoFlush(false))
          : borrowed,
      terminalPlatform: platform,
      rendererFactory: (width, height) =>
          Renderer.create(width, height, testing: true),
      inputDriverFactory: (dispatcher) {
        _dispatcher = dispatcher;
        return _NoopInputDriver();
      },
      exitProcess: (_) {},
      renderFrame: render,
    );
    addTearDown(binding.dispose);
    binding
      ..runApp(
        _Probe(
          rebuild: rebuild,
          onBuild: () {
            builds++;
            final failure = _failure;
            _failure = null;
            if (failure != null) throw failure;
          },
          onDispose: () => disposals++,
        ),
      )
      ..debugFlushFrame();
  }

  factory _Fixture.owned({
    bool borrowRenderer = false,
    void Function(Renderer renderer)? render,
  }) => _Fixture._(
    headless: false,
    borrowRenderer: borrowRenderer,
    render: render,
  );

  factory _Fixture.headless() => _Fixture._(headless: true);

  final _Platform platform = _Platform();
  final ValueNotifier<int> rebuild = ValueNotifier<int>(0);
  late final TuiBinding binding;
  InputDispatcher? _dispatcher;
  int builds = 0;
  int disposals = 0;
  StateError? _failure;

  /// The dispatcher the session hands its input driver, which is where
  /// terminal input enters the binding.
  InputDispatcher get dispatcher =>
      _dispatcher ?? binding.inputManager.dispatcher;

  void failNextBuild(StateError error) {
    _failure = error;
    rebuild.value++;
  }
}

class _Probe extends StatefulWidget {
  const _Probe({
    required this.rebuild,
    required this.onBuild,
    required this.onDispose,
  });

  final ValueNotifier<int> rebuild;
  final void Function() onBuild;
  final void Function() onDispose;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    widget.rebuild.addListener(_rebuild);
  }

  void _rebuild() => setState(() {});

  @override
  void dispose() {
    widget.rebuild.removeListener(_rebuild);
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    widget.onBuild();
    return const Text('probe');
  }
}

class _NoopInputDriver implements TerminalInputDriver {
  @override
  bool start() => true;

  @override
  void stop() {}
}

class _Platform implements TerminalPlatform {
  final List<String> writes = <String>[];

  @override
  String? get terminalProgram => null;

  @override
  bool get stdoutHasTerminal => true;

  @override
  bool get isWindows => false;

  @override
  int get terminalColumns => 20;

  @override
  int get terminalLines => 3;

  @override
  void stdoutWrite(String data) => writes.add(data);

  @override
  Stream<void> watchSignal(TerminalSignal signal) => const Stream<void>.empty();
}
