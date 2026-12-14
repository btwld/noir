import 'package:noir/noir.dart';
import 'package:noir/src/app/driver.dart';
import 'package:test/test.dart';

/// A caller scroll controller that is already disposed is rejected before a
/// DiffView update changes anything.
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
