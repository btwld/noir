import 'package:noir/noir.dart';
import 'package:noir/src/app/driver.dart';
import 'package:test/test.dart';

/// A document view whose update is rejected keeps the previous widget, so
/// the document it shows, selects, and copies stays the previous one, and a
/// later update back to that widget's configuration shows it again.
///
/// Each case replaces document A with B while A holds a selection. Ending
/// that selection reports `null` through a callback that throws, which
/// rejects the update after the view has already prepared B.
void main() {
  const documentA = 'alpha';
  const documentB = 'bravo';

  final cases =
      <
        ({
          String name,
          Widget Function(
            String document, {
            required void Function(SelectedText?) onSelectionChanged,
            required SelectionCopyCallback onCopy,
            ScrollController? scrollController,
          })
          build,
        })
      >[
        (
          name: 'DiffView',
          build:
              (
                document, {
                required onSelectionChanged,
                required onCopy,
                scrollController,
              }) => DiffView(
                document: _diff(document),
                autofocus: true,
                scrollController: scrollController,
                onSelectionChanged: onSelectionChanged,
                onCopy: onCopy,
              ),
        ),
        (
          name: 'MarkdownView',
          build:
              (
                document, {
                required onSelectionChanged,
                required onCopy,
                scrollController,
              }) => MarkdownView(
                markdown: document,
                autofocus: true,
                controller: scrollController,
                onSelectionChanged: onSelectionChanged,
                onCopy: onCopy,
              ),
        ),
      ];

  for (final c in cases) {
    group(c.name, () {
      late DriverHost host;
      late GlobalKey<_SwapState> key;
      final failure = StateError('selection listener failed');
      var rejectClear = false;
      SelectedText? selected;
      SelectedText? copied;

      void onSelectionChanged(SelectedText? value) {
        if (value == null && rejectClear) throw failure;
        selected = value;
      }

      void onCopy(SelectedText value, {required bool success}) {
        copied = value;
      }

      Widget view(String document, {ScrollController? scrollController}) =>
          c.build(
            document,
            onSelectionChanged: onSelectionChanged,
            onCopy: onCopy,
            scrollController: scrollController,
          );

      String screen() =>
          (host.capture()['lines']! as List<Object?>).cast<String>().join('\n');

      void key0(String character, {int modifiers = 0}) {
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

      Future<void> mountSelected(Widget first) async {
        rejectClear = false;
        selected = null;
        copied = null;
        key = GlobalKey<_SwapState>();
        host = DriverHost.create(width: 40, height: 6);
        addTearDown(host.dispose);
        host.binding
          ..runApp(_Swap(key: key, initial: first))
          ..debugFlushFrame();
        await Future<void>.delayed(Duration.zero);
        host.binding.debugFlushFrame();
        key0('a', modifiers: KeyModifiers.ctrl);
        expect(selected?.text, contains(documentA));
      }

      void reject(Widget second) {
        rejectClear = true;
        key.currentState!.show(second);
        expect(
          () => host.binding.debugFlushFrame(),
          throwsA(same(failure)),
          reason: 'the listener failure rejects the update unchanged',
        );
        rejectClear = false;
      }

      void retry(Widget first) {
        key.currentState!.show(first);
        host.binding.debugFlushFrame();
      }

      void expectShowsSelectsAndCopiesA() {
        expect(screen(), contains(documentA));
        expect(screen(), isNot(contains(documentB)));
        key0('a', modifiers: KeyModifiers.ctrl);
        expect(selected?.text, contains(documentA));
        expect(selected?.text, isNot(contains(documentB)));
        key0('c', modifiers: KeyModifiers.ctrl);
        expect(copied?.text, contains(documentA));
        expect(copied?.text, isNot(contains(documentB)));
      }

      test(
        'a retried rejected replacement shows the accepted document',
        () async {
          await mountSelected(view(documentA));

          reject(view(documentB));
          retry(view(documentA));

          expectShowsSelectsAndCopiesA();
        },
      );

      test('a rejected replacement keeps the accepted document before any '
          'retry', () async {
        await mountSelected(view(documentA));

        reject(view(documentB));
        // A rebuild the view schedules itself, not its parent, uses the
        // state it kept.
        key0('a', modifiers: KeyModifiers.ctrl);

        expect(screen(), contains(documentA));
        expect(selected?.text, contains(documentA));
        expect(selected?.text, isNot(contains(documentB)));
      });

      test('a rejected replacement that adopted a caller scroll controller '
          'releases it on retry', () async {
        final rejected = ScrollController();
        addTearDown(rejected.dispose);
        await mountSelected(view(documentA));

        reject(view(documentB, scrollController: rejected));
        retry(view(documentA));
        expectShowsSelectsAndCopiesA();

        expect(rejected.hasListeners, isFalse);
        expect(rejected.viewportExtent, 0);
        // The caller still owns a usable controller.
        rejected
          ..jumpTo(0)
          ..addListener(() {});
      });

      test('a rejected replacement that dropped a caller scroll controller '
          'returns to it on retry', () async {
        final accepted = ScrollController();
        addTearDown(accepted.dispose);
        await mountSelected(view(documentA, scrollController: accepted));
        expect(accepted.viewportExtent, greaterThan(0));

        reject(view(documentB));
        retry(view(documentA, scrollController: accepted));
        expectShowsSelectsAndCopiesA();

        // The view scrolls with the controller its widget names again.
        host.binding.debugFlushFrame();
        expect(accepted.viewportExtent, greaterThan(0));
        expect(accepted.hasListeners, isTrue);
      });
    });
  }

  test('a rejected DiffView replacement keeps scrolling with its own '
      'controller', () async {
    final document = const UnifiedDiffParser().parse('''
--- a.txt
+++ a.txt
@@ -1 +1 @@ first
-a
+b
@@ -10 +10 @@ second
-c
+d
''');
    final failure = StateError('selection listener failed');
    final hunks = DiffViewController();
    final rejected = ScrollController();
    addTearDown(rejected.dispose);
    final key = GlobalKey<_SwapState>();
    var rejectClear = false;
    Widget view({ScrollController? scrollController}) => DiffView(
      document: scrollController == null ? document : _diff(documentB),
      controller: hunks,
      scrollController: scrollController,
      autofocus: true,
      onSelectionChanged: (value) {
        if (value == null && rejectClear) throw failure;
      },
    );
    final host = DriverHost.create(width: 40, height: 2);
    addTearDown(host.dispose);
    host.binding
      ..runApp(_Swap(key: key, initial: view()))
      ..debugFlushFrame();
    await Future<void>.delayed(Duration.zero);
    host.binding.inputManager.dispatchKey(
      KeyEvent(
        logicalKey: LogicalKeyboardKey.forCharacter('a'),
        keyCode: 'a'.codeUnitAt(0),
        character: 'a',
        modifiers: KeyModifiers.ctrl,
      ),
    );
    host.binding.debugFlushFrame();

    rejectClear = true;
    key.currentState!.show(view(scrollController: rejected));
    expect(() => host.binding.debugFlushFrame(), throwsA(same(failure)));

    // The scroll box was built with the view's own controller, which still
    // scrolls it, and the rejected caller controller stays untouched.
    hunks.jumpToHunk(1);
    host.binding.debugFlushFrame();
    final lines = (host.capture()['lines']! as List<Object?>).cast<String>();
    expect(lines, everyElement(isNot(contains('first'))));
    expect(lines, contains(contains('second')));
    expect(rejected.offset, 0);
    expect(rejected.hasListeners, isFalse);
  });
}

// Resubmitting a document resubmits the same parsed instance, as a caller
// that keeps its parsed document does.
final _diffs = <String, DiffDocument>{};

DiffDocument _diff(String word) => _diffs.putIfAbsent(
  word,
  () => const UnifiedDiffParser().parse(_patch(word)),
);

String _patch(String word) =>
    '''
--- a.txt
+++ a.txt
@@ -1 +1 @@
-$word old
+$word new
''';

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
