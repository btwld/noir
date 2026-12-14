import 'package:noir/noir.dart';
import 'package:noir/src/app/app.dart' show mountTuiAppForTesting;
import 'package:noir/src/app/driver.dart';
import 'package:test/test.dart';

/// A focused editor publishes its terminal cursor only on a cell its paint
/// can reach: a caret clipped away, as by a column that overflows a frame
/// shrunk under it, is hidden, and it returns once the editor is visible
/// again, without the editor regaining focus.
void main() {
  final editors = <(String, Widget Function(TextEditingController))>[
    ('TextInput', (controller) => TextInput(controller: controller)),
    ('TextArea', (controller) => TextArea(controller: controller, height: 1)),
  ];

  for (final (name, editor) in editors) {
    test('a $name clipped out of a shrunk frame shows no caret until it '
        'is visible again', () async {
      final field = TextEditingController(text: 'ab');
      addTearDown(field.dispose);
      final node = FocusNode();
      addTearDown(node.dispose);
      final host = DriverHost.create(width: 12, height: 3);
      addTearDown(host.dispose);
      final app = mountTuiAppForTesting(
        host.binding,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('last good'),
            Focus(focusNode: node, child: editor(field)),
          ],
        ),
        exitCodeSink: (_) {},
      );
      addTearDown(app.dispose);
      host.binding.debugFlushFrame();
      node.children.single.requestFocus();
      await Future<void>.delayed(Duration.zero);
      host.binding.debugFlushFrame(const Duration(milliseconds: 8));
      final shown = host.capture();
      expect(shown['cursor'], containsPair('visible', true));
      expect(shown['cursor'], containsPair('x', 2));
      expect(shown['cursor'], containsPair('y', 1));

      final cursor = host.binding.buildOwner.cursorController;
      void expectNoCaretOutside(Map<String, Object?> capture) {
        expect(
          cursor.isVisible &&
              (cursor.x >= (capture['width']! as int) ||
                  cursor.y >= (capture['height']! as int)),
          isFalse,
          reason:
              'the binding shows a caret at (${cursor.x}, ${cursor.y}) '
              'outside the frame',
        );
        final captured = capture['cursor']! as Map<String, Object?>;
        if (captured['visible'] == true) {
          expect(captured['x']! as int, lessThan(capture['width']! as int));
          expect(captured['y']! as int, lessThan(capture['height']! as int));
        }
      }

      // The label wraps to fill the single row, so the column overflows and
      // clips the editor below it.
      host.resize(1, 1);
      host.binding.debugFlushFrame(const Duration(milliseconds: 16));
      final shrunk = host.capture();
      expect(shrunk['lines'], ['l']);
      expect(shrunk['cursor'], containsPair('visible', false));
      expect(cursor.isVisible, isFalse);
      expectNoCaretOutside(shrunk);

      // The editor kept focus, so growing back shows its caret again.
      host.resize(12, 3);
      host.binding.debugFlushFrame(const Duration(milliseconds: 24));
      expect(host.capture(), shown);
      expect(field.selection.baseOffset, 2);
    });

    // An unclipped stack lets the editor sit wherever it is positioned, so
    // no ancestor clip stands between its caret and the frame's edges.
    for (final (top, visible) in [(5, false), (-1, false), (2, true)]) {
      final where = visible ? 'inside' : 'outside';
      test('a $name positioned $where an unclipped frame, at row $top, '
          '${visible ? 'shows' : 'shows no'} caret', () async {
        final field = TextEditingController(text: 'ab');
        addTearDown(field.dispose);
        final node = FocusNode();
        addTearDown(node.dispose);
        final host = DriverHost.create(width: 12, height: 3);
        addTearDown(host.dispose);
        final app = mountTuiAppForTesting(
          host.binding,
          Stack(
            clip: false,
            children: [
              const Text('top'),
              Positioned(
                top: top,
                left: 0,
                width: 6,
                height: 1,
                child: Focus(focusNode: node, child: editor(field)),
              ),
            ],
          ),
          exitCodeSink: (_) {},
        );
        addTearDown(app.dispose);
        host.binding.debugFlushFrame();
        node.children.single.requestFocus();
        await Future<void>.delayed(Duration.zero);
        host.binding.debugFlushFrame(const Duration(milliseconds: 8));

        final cursor = host.binding.buildOwner.cursorController;
        final captured = host.capture()['cursor']! as Map<String, Object?>;
        expect(node.children.single.hasFocus, isTrue);
        if (visible) {
          expect(cursor.isVisible, isTrue);
          expect((cursor.x, cursor.y), (2, top));
          expect(captured, containsPair('visible', true));
          expect(captured, containsPair('x', 2));
          expect(captured, containsPair('y', top));
        } else {
          expect(
            cursor.isVisible,
            isFalse,
            reason: 'the binding shows a caret at (${cursor.x}, ${cursor.y})',
          );
          expect(captured, containsPair('visible', false));
        }
      });
    }
  }
}
