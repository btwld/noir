import 'dart:async';
import 'dart:io' as io;

import 'package:noir/noir.dart';
import 'package:noir/noir_low_level.dart';
import 'package:test/test.dart';

void main() {
  test('runTuiApp forwards parsed Ctrl+C to caller-owned cleanup', () async {
    final input = _SyntheticStdin();
    addTearDown(input.close);
    // This adapter borrows stdout; it does not own or close the process sink.
    // ignore: close_sinks
    final output = _NonTerminalStdout(io.stdout);
    await io.IOOverrides.runZoned(
      () async {
        final requested = <int>[];
        final disposals = <String>[];
        final cleanup = Completer<void>();
        final finished = Completer<void>();
        late final TuiApp app;
        app = runTuiApp(
          _DisposeProbe(onDispose: () => disposals.add('dispose')),
          onExitRequested: (code) {
            requested.add(code);
            unawaited(
              cleanup.future.then((_) {
                app.dispose();
                finished.complete();
              }),
            );
          },
        );
        addTearDown(app.dispose);

        input.add([3, 3]);

        expect(requested, [130]);
        expect(disposals, isEmpty);
        expect(input.lineMode, isFalse);
        expect(input.echoMode, isFalse);
        expect(input.cancellations, 0);
        cleanup.complete();
        await finished.future;
        expect(disposals, ['dispose']);
        expect(input.lineMode, isTrue);
        expect(input.echoMode, isTrue);
        // Standard input is released a turn after its last reader, so a
        // reader started at once could take it over.
        await Future<void>.delayed(Duration.zero);
        expect(input.cancellations, 1);
      },
      stdin: () => input,
      stdout: () => output,
    );
  });

  test(
    'runTuiApp mounts widget, schedules first frame, and returns facade',
    () {
      final key = GlobalKey<_BuildProbeState>();
      final app = runTuiApp(_BuildProbe(key: key), headless: true);

      try {
        expect(app, isA<TuiApp>());
        expect(app.isHeadless, isTrue);
        expect(key.currentState!.buildCount, 1);
      } finally {
        app.dispose();
      }
    },
  );

  test('binding input dispatch schedules frames and rebuilds state', () async {
    final key = GlobalKey<_CounterAppState>();
    final binding = TuiBinding(headless: true)..runApp(_CounterApp(key: key));

    try {
      final state = key.currentState!;
      expect(state.buildCount, 1);

      await Future<void>.delayed(Duration.zero);

      binding.inputManager.dispatchKey(
        KeyEvent(
          logicalKey: LogicalKeyboardKey.keyA,
          keyCode: 97,
          character: 'a',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(state.receivedKeys, ['a']);
      expect(state.buildCount, 2);
    } finally {
      binding.dispose();
    }
  });

  test(
    'a rebuild requested outside input schedules the frame that runs it',
    () {
      final key = GlobalKey<_BuildProbeState>();
      final binding = TuiBinding(width: 5, height: 2, headless: true)
        ..runApp(_BuildProbe(key: key));
      addTearDown(binding.dispose);
      binding.debugFlushFrame();
      expect(binding.debugHasScheduledFrame, isFalse);

      key.currentState!.rebuild();

      expect(binding.debugHasScheduledFrame, isTrue);
      binding.debugFlushFrame();
      expect(key.currentState!.buildCount, 2);
      expect(binding.debugHasScheduledFrame, isFalse);
    },
  );

  test('every dispatched input event schedules a frame', () {
    final binding = TuiBinding(width: 5, height: 2, headless: true)
      ..runApp(const Text('idle'));
    addTearDown(binding.dispose);
    final dispatches = <String, void Function()>{
      'key': () => binding.inputManager.dispatchKey(
        KeyEvent(
          logicalKey: LogicalKeyboardKey.keyA,
          keyCode: 97,
          character: 'a',
        ),
      ),
      'mouse': () => binding.inputManager.dispatchMouse(
        MouseEvent(
          type: MouseEventType.move,
          button: MouseButton.left,
          x: 1,
          y: 1,
        ),
      ),
      'paste': () => binding.inputManager.dispatchPaste(PasteEvent('p')),
    };

    for (final MapEntry(key: kind, value: dispatch) in dispatches.entries) {
      binding.debugFlushFrame();
      expect(binding.debugHasScheduledFrame, isFalse, reason: kind);

      dispatch();

      expect(binding.debugHasScheduledFrame, isTrue, reason: kind);
    }
  });

  test('binding rejects a second root mount', () {
    final firstDisposals = <String>[];
    final binding = TuiBinding(headless: true)
      ..runApp(_DisposeProbe(onDispose: () => firstDisposals.add('first')));

    try {
      expect(
        () => binding.runApp(const Text('second')),
        throwsA(isA<StateError>()),
      );
      expect(firstDisposals, isEmpty);
    } finally {
      binding.dispose();
    }

    expect(firstDisposals, ['first']);
  });

  test('binding rejects mounting after dispose', () {
    final binding = TuiBinding(headless: true)
      ..runApp(const Text('first'))
      ..dispose();

    expect(
      () => binding.runApp(const Text('second')),
      throwsA(isA<StateError>()),
    );
  });

  test(
    'headless injected renderer remains caller-owned through binding dispose',
    () async {
      final renderer = Renderer.create(8, 2, testing: true);
      final binding = TuiBinding(
        width: 8,
        height: 2,
        headless: true,
        renderer: renderer,
      )..runApp(const Text('ok'));

      try {
        await Future<void>.delayed(Duration.zero);

        binding.dispose();

        expect(() => renderer.nextBuffer.clear(Color.black), returnsNormally);
      } finally {
        renderer.dispose();
      }
    },
  );

  test('resize schedules only after a different positive size is applied', () {
    final binding = TuiBinding(width: 5, height: 2, headless: true);
    addTearDown(binding.dispose);

    expect(binding.debugHasScheduledFrame, isFalse);

    binding.handleResize(0, 4);
    expect(binding.debugHasScheduledFrame, isFalse);

    binding.handleResize(5, 2);
    expect(binding.debugHasScheduledFrame, isFalse);

    binding.handleResize(9, 4);
    expect(binding.debugHasScheduledFrame, isTrue);
  });

  test('failed resize preserves state and does not schedule', () {
    final renderer = Renderer.create(5, 2, testing: true);
    final binding = TuiBinding(
      width: 5,
      height: 2,
      headless: true,
      renderer: renderer,
    );
    renderer.dispose();

    addTearDown(binding.dispose);

    expect(binding.debugHasScheduledFrame, isFalse);
    expect(() => binding.handleResize(9, 4), throwsStateError);
    expect(binding.debugHasScheduledFrame, isFalse);

    expect(() => binding.handleResize(5, 2), returnsNormally);
    expect(binding.debugHasScheduledFrame, isFalse);
  });

  test('handleResize after dispose is a no-op', () {
    final binding = TuiBinding(width: 5, height: 2, headless: true)
      ..runApp(const Text('ok'));
    binding.dispose();

    expect(() => binding.handleResize(9, 4), returnsNormally);
    expect(binding.debugHasScheduledFrame, isFalse);
  });

  test('handleResize while the binding disposes changes nothing', () {
    final renderer = Renderer.create(5, 2, testing: true);
    addTearDown(renderer.dispose);
    late final TuiBinding binding;
    binding = TuiBinding(
      width: 5,
      height: 2,
      headless: true,
      renderer: renderer,
    )..runApp(_DisposeProbe(onDispose: () => binding.handleResize(9, 4)));

    binding.dispose();

    expect(renderer.nextBuffer.width, 5);
    expect(renderer.nextBuffer.height, 2);
  });
}

class _CounterApp extends StatefulWidget {
  const _CounterApp({super.key});

  @override
  State<StatefulWidget> createState() => _CounterAppState();
}

// Synthetic stdin and a non-terminal stdout exercise runTuiApp's public
// forwarding without acquiring a real terminal or raw-mode lease.
class _SyntheticStdin implements io.Stdin {
  _SyntheticStdin() {
    _controller = StreamController<List<int>>(
      sync: true,
      onCancel: () => cancellations++,
    );
  }

  late final StreamController<List<int>> _controller;
  int cancellations = 0;

  @override
  bool get hasTerminal => true;
  @override
  bool lineMode = true;
  @override
  bool echoMode = true;

  void add(List<int> bytes) => _controller.add(bytes);
  Future<void> close() => _controller.close();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _controller.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NonTerminalStdout implements io.Stdout {
  _NonTerminalStdout(this.delegate);

  final io.Stdout delegate;

  @override
  bool get hasTerminal => false;

  @override
  void write(Object? object) => delegate.write(object);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CounterAppState extends State<_CounterApp> {
  int buildCount = 0;
  final List<String> receivedKeys = [];
  late FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (!event.isPress) {
      return KeyEventResult.ignored;
    }
    receivedKeys.add(event.character ?? event.logicalKey.keyLabel);
    setState(() {});
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    buildCount++;
    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: const Container(),
    );
  }
}

class _BuildProbe extends StatefulWidget {
  const _BuildProbe({super.key});

  @override
  State<_BuildProbe> createState() => _BuildProbeState();
}

class _BuildProbeState extends State<_BuildProbe> {
  int buildCount = 0;

  void rebuild() => setState(() {});

  @override
  Widget build(BuildContext context) {
    buildCount++;
    return const Container();
  }
}

class _DisposeProbe extends StatefulWidget {
  const _DisposeProbe({required this.onDispose});

  final void Function() onDispose;

  @override
  State<_DisposeProbe> createState() => _DisposeProbeState();
}

class _DisposeProbeState extends State<_DisposeProbe> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Container();
}
