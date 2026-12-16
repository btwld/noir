import 'package:noir/noir.dart';
import 'package:noir/src/app/driver.dart';
import 'package:test/test.dart';

/// A DiffView update rejected after it began reports the failure that
/// rejected it, even when returning to the previous widget fails too, and a
/// caller scroll controller that is already disposed is rejected before the
/// view changes anything.
void main() {
  late DriverHost host;
  late GlobalKey<_SwapState> key;

  Future<void> mount(Widget view, {bool select = true}) async {
    key = GlobalKey<_SwapState>();
    host = DriverHost.create(width: 40, height: 4);
    addTearDown(host.dispose);
    host.binding
      ..runApp(_Swap(key: key, initial: view))
      ..debugFlushFrame();
    await Future<void>.delayed(Duration.zero);
    host.binding.debugFlushFrame();
    if (select) _key(host, 'a', modifiers: KeyModifiers.ctrl);
  }

  String screen() =>
      (host.capture()['lines']! as List<Object?>).cast<String>().join('\n');

  group('a failing rollback keeps the failure that rejected the update', () {
    test('when re-highlighting the previous document fails', () async {
      final failure = StateError('selection listener failed');
      final failureTrace = StackTrace.current;
      final acceptedErrors = <Object>[];
      var rejectClear = false;
      Widget view(String word, {HighlightErrorCallback? onHighlightError}) =>
          DiffView(
            document: _diff(word),
            autofocus: true,
            // Highlighting fails for the accepted document only.
            highlighter: const _FailsOn('alpha'),
            onHighlightError:
                onHighlightError ??
                (error, stackTrace) => acceptedErrors.add(error),
            onSelectionChanged: (value) {
              if (value == null && rejectClear) {
                Error.throwWithStackTrace(failure, failureTrace);
              }
            },
          );
      await mount(view('alpha'));
      expect(acceptedErrors, hasLength(1));

      rejectClear = true;
      key.currentState!.show(
        view(
          'bravo',
          onHighlightError: (error, stackTrace) =>
              throw StateError('rejected handler failed'),
        ),
      );
      Object? reported;
      StackTrace? reportedTrace;
      try {
        host.binding.debugFlushFrame();
      } on Object catch (error, stackTrace) {
        reported = error;
        reportedTrace = stackTrace;
      }
      rejectClear = false;
      expect(reported, same(failure));
      // The listener's own trace, not a rollback step's.
      expect(reportedTrace.toString(), failureTrace.toString());
      // The previous document's highlight failure goes to its own handler.
      expect(acceptedErrors, hasLength(2));

      _key(host, 'a', modifiers: KeyModifiers.ctrl);
      expect(screen(), contains('alpha'));
      expect(screen(), isNot(contains('bravo')));

      key.currentState!.show(view('alpha'));
      host.binding.debugFlushFrame();
      expect(screen(), contains('alpha'));
      expect(screen(), isNot(contains('bravo')));
    });

    test('when the previous caller scroll controller was disposed', () async {
      final failure = StateError('selection listener failed');
      final accepted = ScrollController();
      final rejected = ScrollController();
      final corrected = ScrollController();
      addTearDown(rejected.dispose);
      addTearDown(corrected.dispose);
      var rejectClear = false;
      Widget view(String word, ScrollController controller) => DiffView(
        document: _diff(word),
        autofocus: true,
        scrollController: controller,
        onSelectionChanged: (value) {
          if (value == null && rejectClear) {
            // The caller drops its previous controller before failing.
            accepted.dispose();
            throw failure;
          }
        },
      );
      await mount(view('alpha', accepted));

      rejectClear = true;
      key.currentState!.show(view('bravo', rejected));
      expect(() => host.binding.debugFlushFrame(), throwsA(same(failure)));
      rejectClear = false;
      expect(screen(), contains('alpha'));

      // A corrected update replaces whichever controller the view held, and
      // releases the caller's rejected one without disposing it.
      key.currentState!.show(view('alpha', corrected));
      host.binding.debugFlushFrame();
      expect(screen(), contains('alpha'));
      expect(screen(), isNot(contains('bravo')));
      expect(rejected.hasListeners, isFalse);
      expect(corrected.hasListeners, isTrue);
      expect(corrected.viewportExtent, greaterThan(0));
      rejected.addListener(() {});
    });
  });

  group('a highlight error handler that throws rejects the update', () {
    test('and the view keeps the previous document and highlights', () async {
      final failure = StateError('highlight error handler failed');
      final failureTrace = StackTrace.current;
      final recording = _Recording(failsOn: 'bravo');
      Widget view(String word, {HighlightErrorCallback? onHighlightError}) =>
          DiffView(
            document: _diff(word),
            autofocus: true,
            highlighter: recording,
            onHighlightError: onHighlightError,
          );
      await mount(view('alpha'));

      key.currentState!.show(
        view(
          'bravo',
          onHighlightError: (error, stackTrace) =>
              Error.throwWithStackTrace(failure, failureTrace),
        ),
      );
      Object? reported;
      StackTrace? reportedTrace;
      try {
        host.binding.debugFlushFrame();
      } on Object catch (error, stackTrace) {
        reported = error;
        reportedTrace = stackTrace;
      }
      expect(reported, same(failure));
      expect(reportedTrace.toString(), failureTrace.toString());

      _key(host, 'a', modifiers: KeyModifiers.ctrl);
      expect(screen(), contains('alpha'));
      expect(screen(), isNot(contains('bravo')));
      expect(recording.requests.last, contains('alpha'));
      expect(recording.requests, hasLength(3));

      key.currentState!.show(view('alpha'));
      host.binding.debugFlushFrame();
      expect(screen(), contains('alpha'));
      expect(screen(), isNot(contains('bravo')));

      final errors = <Object>[];
      key.currentState!.show(
        view(
          'bravo',
          onHighlightError: (error, stackTrace) => errors.add(error),
        ),
      );
      host.binding.debugFlushFrame();
      expect(screen(), contains('bravo'));
      expect(errors, hasLength(1));
    });

    for (final (previousOwner, rejectedOwner) in [
      ('caller', 'caller'),
      ('owned', 'caller'),
      ('caller', 'owned'),
    ]) {
      test('and the view keeps scrolling with the previous controller '
          '($previousOwner → $rejectedOwner)', () async {
        final failure = StateError('highlight error handler failed');
        final hunks = DiffViewController();
        final previous = previousOwner == 'caller' ? ScrollController() : null;
        final rejected = rejectedOwner == 'caller' ? ScrollController() : null;
        final corrected = ScrollController();
        if (previous != null) addTearDown(previous.dispose);
        if (rejected != null) addTearDown(rejected.dispose);
        addTearDown(corrected.dispose);
        Widget view(
          String word,
          ScrollController? controller, {
          HighlightErrorCallback? onHighlightError,
        }) => DiffView(
          document: _twoHunks(word),
          controller: hunks,
          scrollController: controller,
          highlighter: const _FailsOn('bravo'),
          onHighlightError: onHighlightError,
        );
        await mount(view('alpha', previous), select: false);

        key.currentState!.show(
          view(
            'bravo',
            rejected,
            onHighlightError: (error, stackTrace) => throw failure,
          ),
        );
        expect(host.binding.debugFlushFrame, throwsA(same(failure)));
        if (rejected != null) {
          expect(rejected.hasListeners, isFalse);
          void listen() {}
          rejected
            ..addListener(listen)
            ..removeListener(listen);
        }

        hunks.jumpToHunk(1);
        host.binding.debugFlushFrame();
        expect(screen(), contains('alpha second'));
        expect(screen(), isNot(contains('alpha first')));

        key.currentState!.show(view('alpha', corrected));
        host.binding.debugFlushFrame();
        expect(corrected.hasListeners, isTrue);
        expect(corrected.viewportExtent, greaterThan(0));
        if (previous != null) expect(previous.hasListeners, isFalse);
      });
    }

    test('when only the highlighter changes', () async {
      final failure = StateError('highlight error handler failed');
      final previous = _Recording();
      final rejected = _Recording(failsOn: 'alpha');
      final previousErrors = <Object>[];
      await mount(
        DiffView(
          document: _diff('alpha'),
          highlighter: previous,
          onHighlightError: (error, stackTrace) => previousErrors.add(error),
        ),
        select: false,
      );
      final source = previous.requests.single;

      key.currentState!.show(
        DiffView(
          document: _diff('alpha'),
          highlighter: rejected,
          onHighlightError: (error, stackTrace) => throw failure,
        ),
      );
      expect(host.binding.debugFlushFrame, throwsA(same(failure)));
      expect(previous.requests, [source, source]);
      expect(rejected.requests, hasLength(1));
      expect(previousErrors, isEmpty);
    });

    test('when restoring the previous highlights fails too', () async {
      final failure = StateError('replacement highlight handler failed');
      final failureTrace = StackTrace.current;
      final previous = _Recording();
      final previousErrors = <Object>[];
      await mount(
        DiffView(
          document: _diff('alpha'),
          autofocus: true,
          highlighter: previous,
          onHighlightError: (error, stackTrace) {
            previousErrors.add(error);
            if (previous.failsOn != null) {
              throw StateError('previous highlight handler failed');
            }
          },
        ),
      );
      previous.failsOn = 'alpha';

      key.currentState!.show(
        DiffView(
          document: _diff('bravo'),
          autofocus: true,
          highlighter: const _FailsOn('bravo'),
          onHighlightError: (error, stackTrace) =>
              Error.throwWithStackTrace(failure, failureTrace),
        ),
      );
      Object? reported;
      StackTrace? reportedTrace;
      try {
        host.binding.debugFlushFrame();
      } on Object catch (error, stackTrace) {
        reported = error;
        reportedTrace = stackTrace;
      }
      expect(reported, same(failure));
      expect(reportedTrace.toString(), failureTrace.toString());
      expect(previousErrors, hasLength(1));
      _key(host, 'a', modifiers: KeyModifiers.ctrl);
      expect(screen(), contains('alpha'));
      expect(screen(), isNot(contains('bravo')));
    });
  });

  group(
    'a disposed caller scroll controller is rejected before any change',
    () {
      for (final ownsFirst in [true, false]) {
        final first = ownsFirst ? 'its own' : 'a caller';
        test(
          'and the view keeps $first controller, content, and focus',
          () async {
            final hunks = DiffViewController();
            final callerFirst = ownsFirst ? null : ScrollController();
            if (callerFirst != null) addTearDown(callerFirst.dispose);
            final disposed = ScrollController()..dispose();
            final corrected = ScrollController();
            addTearDown(corrected.dispose);
            final node = FocusNode();
            final offered = FocusNode();
            addTearDown(node.dispose);
            addTearDown(offered.dispose);
            Widget view(
              String word, {
              ScrollController? scrollController,
              FocusNode? focusNode,
            }) => DiffView(
              document: _twoHunks(word),
              controller: hunks,
              focusNode: focusNode ?? node,
              autofocus: true,
              scrollController: scrollController,
            );
            await mount(
              view('alpha', scrollController: callerFirst),
              select: false,
            );
            expect(node.hasFocus, isTrue);

            key.currentState!.show(
              view('bravo', scrollController: disposed, focusNode: offered),
            );
            expect(
              () => host.binding.debugFlushFrame(),
              throwsA(
                isA<StateError>().having(
                  (error) => error.message,
                  'message',
                  contains('scrollController'),
                ),
              ),
            );
            expect(offered.isAttached, isFalse);
            expect(node.hasFocus, isTrue);
            if (callerFirst != null) expect(callerFirst.hasListeners, isTrue);

            // The view still scrolls with the controller it was built with.
            hunks.jumpToHunk(1);
            host.binding.debugFlushFrame();
            expect(screen(), contains('alpha second'));
            expect(screen(), isNot(contains('alpha first')));
            expect(screen(), isNot(contains('bravo')));

            key.currentState!.show(view('bravo', scrollController: corrected));
            host.binding.debugFlushFrame();
            expect(screen(), contains('bravo'));
            expect(corrected.hasListeners, isTrue);
            expect(corrected.viewportExtent, greaterThan(0));
            if (callerFirst != null) expect(callerFirst.hasListeners, isFalse);
            expect(node.hasFocus, isTrue);
          },
        );
      }
    },
  );
}

void _key(DriverHost host, String character, {int modifiers = 0}) {
  host.binding.inputManager.dispatchKey(
    KeyEvent(
      logicalKey: LogicalKeyboardKey.forCharacter(character),
      keyCode: character.codeUnitAt(0),
      character: character,
      modifiers: modifiers,
    ),
  );
  host.binding.debugFlushFrame();
}

final _diffs = <String, DiffDocument>{};

DiffDocument _diff(String word) => _diffs.putIfAbsent(
  word,
  () => const UnifiedDiffParser().parse('''
--- a.txt
+++ a.txt
@@ -1 +1 @@
-$word old
+$word new
'''),
);

final _twoHunkDiffs = <String, DiffDocument>{};

DiffDocument _twoHunks(String word) => _twoHunkDiffs.putIfAbsent(
  word,
  () => const UnifiedDiffParser().parse('''
--- a.txt
+++ a.txt
@@ -1 +1 @@ $word first
-a
+b
@@ -10 +10 @@ $word second
-c
+d
'''),
);

/// Fails synchronously for any source containing [word].
final class _FailsOn implements CodeHighlighter {
  const _FailsOn(this.word);

  final String word;

  @override
  List<StyledTextRange> highlight(String source, {String? language}) {
    if (source.contains(word)) throw StateError('cannot highlight $word');
    return const [];
  }
}

final class _Recording implements CodeHighlighter {
  _Recording({this.failsOn});

  final requests = <String>[];
  String? failsOn;

  @override
  List<StyledTextRange> highlight(String source, {String? language}) {
    requests.add(source);
    final word = failsOn;
    if (word != null) {
      return _FailsOn(word).highlight(source, language: language);
    }
    return const [];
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
