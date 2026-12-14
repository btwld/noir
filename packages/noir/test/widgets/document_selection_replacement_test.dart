import 'package:noir/noir.dart';
import 'package:test/test.dart';

import '../helpers/buffer_capture.dart';
import '../helpers/tui_test_app.dart';

/// Selection fill no viewport paints unless a selection covers a cell.
const _selected = Color.magenta;

/// A ZWJ family emoji: one grapheme, one two-cell glyph, eight UTF-16 units.
const _family = '\u{1F468}‍\u{1F469}‍\u{1F467}';

void main() {
  for (final viewport in _viewports) {
    group(viewport.name, () {
      test(
        'semantic replacement clears a stale selection and drag once',
        () async {
          final log = _SelectionLog();
          final key = GlobalKey<_SwapState>();
          final app = createTuiTestApp(
            _Swap(
              key: key,
              before: viewport.build('ab', log),
              after: viewport.build('😀', log),
            ),
            width: 20,
            height: 8,
          );
          addTearDown(app.dispose);
          await _settle(app);

          // Press and drag across the first two cells, keeping the button held.
          _mouse(app, MouseEventType.down, 0);
          _mouse(app, MouseEventType.move, 2);
          expect(log.selections.last, isNotNull);
          log.selections.clear();

          key.currentState!.swap();
          app.pumpFrame();
          app.pumpFrame();
          expect(log.selections, [isNull], reason: 'one clearing notification');
          expect(_highlightedCells(app.captureFrame()), isEmpty);

          // Explicit copy has nothing left to copy.
          _ctrl(app, 'c');
          expect(log.copies, isEmpty);

          // The physical drag that began before the replacement is over: it
          // neither revives the old selection nor extends a fresh keyboard
          // selection while the button is still held.
          _mouse(app, MouseEventType.move, 1);
          expect(log.selections, [isNull]);
          _ctrl(app, 'a');
          final all = log.selections.last;
          expect(all?.text, contains('😀'));
          _mouse(app, MouseEventType.move, 0);
          _mouse(app, MouseEventType.up, 0);
          expect(log.selections, [isNull, all]);

          _ctrl(app, 'c');
          expect(log.copies, [all]);
        },
      );

      test('a style-only update keeps the selection', () async {
        final log = _SelectionLog();
        final key = GlobalKey<_SwapState>();
        final app = createTuiTestApp(
          _Swap(
            key: key,
            before: viewport.build('ab', log),
            after: viewport.build('ab', log, restyled: true),
          ),
          width: 20,
          height: 8,
        );
        addTearDown(app.dispose);
        await _settle(app);

        _ctrl(app, 'a');
        final all = log.selections.single;
        expect(all?.text, contains('ab'));
        final highlighted = _highlightedCells(app.captureFrame());
        expect(highlighted, isNotEmpty);

        key.currentState!.swap();
        app.pumpFrame();
        app.pumpFrame();
        expect(log.selections, [all], reason: 'no selection notification');
        expect(_highlightedCells(app.captureFrame()), highlighted);

        _ctrl(app, 'c');
        expect(log.copies, [all]);
      });
    });
  }

  test(
    'a collapsed CodeView selection left inside a joined emoji paints none',
    () async {
      final log = _SelectionLog();
      final key = GlobalKey<_SwapState>();
      final app = createTuiTestApp(
        _Swap(
          key: key,
          before: _codeView('abcdefgh', log),
          after: _codeView(_family, log),
        ),
        width: 20,
        height: 4,
      );
      addTearDown(app.dispose);
      await _settle(app);

      // A click at the fourth cell collapses the selection at offset 3,
      // which the replacement places between the emoji's code units.
      _mouse(app, MouseEventType.down, 3);
      _mouse(app, MouseEventType.up, 3);
      log.selections.clear();

      key.currentState!.swap();
      app.pumpFrame();
      app.pumpFrame();

      final frame = app.captureFrame();
      expect(frame.getChar(0, 0), _family);
      expect(_highlightedCells(frame), isEmpty);
      expect(log.selections, [isNull]);
    },
  );

  test('a collapsed highlight inside a joined emoji paints no cell', () {
    final capture = BufferCapture(width: 6, height: 1);
    addTearDown(capture.dispose);

    for (var offset = 0; offset <= _family.length; offset++) {
      final frame = capture.capture(
        Text(
          'a${_family}b',
          selection: TextHighlight(
            start: offset + 1,
            end: offset + 1,
            backgroundColor: _selected,
          ),
        ),
      );
      expect(frame.toLines().first, 'a${_family}b', reason: 'offset $offset');
      expect(_highlightedCells(frame), isEmpty, reason: 'offset $offset');
    }
  });
}

final class _Viewport {
  const _Viewport(this.name, this.build);

  final String name;
  final Widget Function(String text, _SelectionLog log, {bool restyled}) build;
}

final _viewports = <_Viewport>[
  _Viewport(
    'CodeView',
    (text, log, {restyled = false}) =>
        _codeView(text, log, color: restyled ? Color.yellow : Color.white),
  ),
  _Viewport(
    'DiffView',
    (text, log, {restyled = false}) => DiffView(
      document: const UnifiedDiffParser().parse(
        '--- a.txt\n+++ a.txt\n@@ -1 +1 @@\n-x\n+$text\n',
      ),
      wrap: !restyled,
      autofocus: true,
      selectionBackgroundColor: _selected,
      onSelectionChanged: log.selections.add,
      onCopy: log.copy,
    ),
  ),
  _Viewport(
    'MarkdownView',
    (text, log, {restyled = false}) => MarkdownView(
      markdown: text,
      theme: restyled
          ? MarkdownThemeData.fromTheme(
              ThemeData.dark.copyWith(text: Color.yellow),
            )
          : MarkdownThemeData.fromTheme(ThemeData.dark),
      autofocus: true,
      selectionBackgroundColor: _selected,
      onSelectionChanged: log.selections.add,
      onCopy: log.copy,
    ),
  ),
  _Viewport(
    'TextTable',
    (text, log, {restyled = false}) => TextTable(
      content: [
        [
          TextSpan(
            text: text,
            style: TextStyle(color: restyled ? Color.yellow : Color.white),
          ),
        ],
      ],
      showBorders: false,
      outerBorder: false,
      autofocus: true,
      selectionBackgroundColor: _selected,
      onSelectionChanged: log.selections.add,
      onCopy: log.copy,
    ),
  ),
];

Widget _codeView(String code, _SelectionLog log, {Color color = Color.white}) =>
    CodeView(
      code: code,
      showLineNumbers: false,
      style: TextStyle(color: color),
      autofocus: true,
      selectionBackgroundColor: _selected,
      onSelectionChanged: log.selections.add,
      onCopy: log.copy,
    );

final class _SelectionLog {
  final List<SelectedText?> selections = <SelectedText?>[];
  final List<SelectedText> copies = <SelectedText>[];

  void copy(SelectedText selection, {required bool success}) {
    copies.add(selection);
  }
}

Future<void> _settle(TuiTestApp app) async {
  app.pumpFrame();
  await Future<void>.delayed(Duration.zero);
  app.pumpFrame();
}

void _mouse(TuiTestApp app, MouseEventType type, int x) {
  app.binding.inputManager.dispatchMouse(
    MouseEvent(type: type, x: x, y: 0, button: MouseButton.left),
  );
  app.pumpFrame();
}

void _ctrl(TuiTestApp app, String letter) {
  app.binding.inputManager.dispatchKey(
    KeyEvent(
      logicalKey: LogicalKeyboardKey.forCharacter(letter),
      keyCode: letter.codeUnitAt(0),
      character: letter,
      modifiers: KeyModifiers.ctrl,
    ),
  );
  app.pumpFrame();
}

List<(int, int)> _highlightedCells(CapturedBuffer frame) => <(int, int)>[
  for (var y = 0; y < frame.height; y++)
    for (var x = 0; x < frame.width; x++)
      if (frame.getBackgroundColor(x, y) == _selected) (x, y),
];

final class _Swap extends StatefulWidget {
  const _Swap({required this.before, required this.after, super.key});

  final Widget before;
  final Widget after;

  @override
  State<_Swap> createState() => _SwapState();
}

final class _SwapState extends State<_Swap> {
  bool _swapped = false;

  void swap() => setState(() => _swapped = true);

  @override
  Widget build(BuildContext context) => _swapped ? widget.after : widget.before;
}
