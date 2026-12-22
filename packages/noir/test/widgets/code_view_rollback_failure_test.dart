import 'dart:async';

import 'package:noir/noir.dart';
import 'package:test/test.dart';

import '../helpers/buffer_capture.dart';
import '../helpers/tui_test_app.dart';

void main() {
  late TuiTestApp app;
  late GlobalKey<_SwapState> key;

  void mount(Widget view) {
    key = GlobalKey<_SwapState>();
    app = createTuiTestApp(
      _Swap(key: key, initial: view),
      width: 12,
      height: 1,
    );
    addTearDown(app.dispose);
    app.pumpFrame();
  }

  String line() => app.captureFrame().toLines().single;

  /// Shows [view] and returns what the frame that applies it throws.
  (Object?, StackTrace?) reject(Widget view) {
    key.currentState!.show(view);
    try {
      app.pumpFrame();
    } on Object catch (error, stackTrace) {
      return (error, stackTrace);
    }
    return (null, null);
  }

  for (final rejected in [
    (name: 'throws', highlighter: const _Throws() as CodeHighlighter),
    (name: 'answers invalid ranges', highlighter: const _Invalid()),
  ]) {
    test('the previous highlighting stays when the highlighter '
        '${rejected.name}', () {
      final failure = StateError('highlight error handler failed');
      final failureTrace = StackTrace.current;
      final previous = _Red();
      CodeView view(String code) =>
          CodeView(code: code, showLineNumbers: false, highlighter: previous);
      mount(view('alpha'));
      expect(app.captureFrame(), BufferMatchers.hasColorAt(0, 0, Color.red));

      final (reported, reportedTrace) = reject(
        CodeView(
          code: 'bravo',
          showLineNumbers: false,
          highlighter: rejected.highlighter,
          onHighlightError: (error, stackTrace) =>
              Error.throwWithStackTrace(failure, failureTrace),
        ),
      );
      expect(reported, same(failure));
      expect(reportedTrace.toString(), failureTrace.toString());

      app.pumpFrame();
      expect(line(), startsWith('alpha'));
      expect(app.captureFrame(), BufferMatchers.hasColorAt(0, 0, Color.red));
      expect(
        app.captureFrame(),
        isNot(BufferMatchers.hasColorAt(3, 0, Color.red)),
      );
      // The previous highlighter is not asked again.
      expect(previous.requests, ['alpha']);

      key.currentState!.show(view('alpha'));
      app.pumpFrame();
      expect(app.captureFrame(), BufferMatchers.hasColorAt(0, 0, Color.red));

      key.currentState!.show(view('charlie'));
      app.pumpFrame();
      expect(line(), startsWith('charlie'));
      expect(app.captureFrame(), BufferMatchers.hasColorAt(0, 0, Color.red));
      expect(previous.requests, ['alpha', 'charlie']);
    });
  }

  group('with a previous asynchronous highlighter', () {
    CodeView rejectedView(StateError handlerError) => CodeView(
      code: 'bravo',
      showLineNumbers: false,
      highlighter: const _Throws(),
      onHighlightError: (error, stackTrace) => throw handlerError,
    );

    test('an answered request keeps its ranges', () async {
      final handlerError = StateError('handler');
      final previous = _Deferred();
      mount(
        CodeView(code: 'alpha', showLineNumbers: false, highlighter: previous),
      );
      previous.answer('alpha');
      await Future<void>.delayed(Duration.zero);
      app.pumpFrame();
      expect(app.captureFrame(), BufferMatchers.hasColorAt(0, 0, Color.red));

      expect(reject(rejectedView(handlerError)).$1, same(handlerError));
      app.pumpFrame();
      expect(line(), startsWith('alpha'));
      expect(app.captureFrame(), BufferMatchers.hasColorAt(0, 0, Color.red));
      expect(previous.requests, ['alpha']);
    });

    test('a pending request still applies its answer', () async {
      final handlerError = StateError('handler');
      final previous = _Deferred();
      CodeView view(String code) =>
          CodeView(code: code, showLineNumbers: false, highlighter: previous);
      mount(view('alpha'));

      expect(reject(rejectedView(handlerError)).$1, same(handlerError));
      app.pumpFrame();
      expect(
        app.captureFrame(),
        isNot(BufferMatchers.hasColorAt(0, 0, Color.red)),
      );

      previous.answer('alpha');
      await Future<void>.delayed(Duration.zero);
      app.pumpFrame();
      expect(line(), startsWith('alpha'));
      expect(app.captureFrame(), BufferMatchers.hasColorAt(0, 0, Color.red));
      expect(previous.requests, ['alpha']);
    });

    test('a pending request superseded by a later update is dropped', () async {
      final handlerError = StateError('handler');
      final previous = _Deferred();
      CodeView view(String code) =>
          CodeView(code: code, showLineNumbers: false, highlighter: previous);
      mount(view('alpha'));
      expect(reject(rejectedView(handlerError)).$1, same(handlerError));
      key.currentState!.show(view('charlie'));
      app.pumpFrame();
      previous.answer('alpha');
      await Future<void>.delayed(Duration.zero);
      app.pumpFrame();
      expect(line(), startsWith('charlie'));
      expect(
        app.captureFrame(),
        isNot(BufferMatchers.hasColorAt(0, 0, Color.red)),
      );

      previous.answer('charlie');
      await Future<void>.delayed(Duration.zero);
      app.pumpFrame();
      expect(app.captureFrame(), BufferMatchers.hasColorAt(0, 0, Color.red));
    });
  });

  test('a handler that returns lets the new code show plain', () {
    final errors = <Object>[];
    mount(CodeView(code: 'alpha', showLineNumbers: false, highlighter: _Red()));
    key.currentState!.show(
      CodeView(
        code: 'bravo',
        showLineNumbers: false,
        highlighter: const _Throws(),
        onHighlightError: (error, stackTrace) => errors.add(error),
      ),
    );
    app.pumpFrame();
    expect(line(), startsWith('bravo'));
    expect(
      app.captureFrame(),
      isNot(BufferMatchers.hasColorAt(0, 0, Color.red)),
    );
    expect(errors, hasLength(1));
  });
}

const _red = TextStyle(color: Color.red);

final class _Red implements CodeHighlighter {
  final requests = <String>[];

  @override
  List<StyledTextRange> highlight(String source, {String? language}) {
    requests.add(source);
    return const [StyledTextRange(start: 0, end: 3, style: _red)];
  }
}

final class _Throws implements CodeHighlighter {
  const _Throws();

  @override
  List<StyledTextRange> highlight(String source, {String? language}) =>
      throw StateError('cannot highlight $source');
}

final class _Invalid implements CodeHighlighter {
  const _Invalid();

  @override
  List<StyledTextRange> highlight(String source, {String? language}) => const [
    StyledTextRange(start: 0, end: 1, style: TextStyle(color: Color.blue)),
    StyledTextRange(start: 1, end: 99, style: _red),
  ];
}

final class _Deferred implements CodeHighlighter {
  final requests = <String>[];
  final _pending = <String, Completer<List<StyledTextRange>>>{};

  void answer(String source) => _pending[source]!.complete(const [
    StyledTextRange(start: 0, end: 3, style: _red),
  ]);

  @override
  Future<List<StyledTextRange>> highlight(String source, {String? language}) {
    requests.add(source);
    final completer = Completer<List<StyledTextRange>>();
    _pending[source] = completer;
    return completer.future;
  }
}

final class _Swap extends StatefulWidget {
  const _Swap({required this.initial, super.key});

  final Widget initial;

  @override
  State<_Swap> createState() => _SwapState();
}

final class _SwapState extends State<_Swap> {
  late Widget _child = widget.initial;

  void show(Widget child) => setState(() => _child = child);

  @override
  Widget build(BuildContext context) => _child;
}
