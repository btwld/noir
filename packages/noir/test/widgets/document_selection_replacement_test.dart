import 'package:noir/noir.dart';
import 'package:noir/src/widgets/document_view.dart'
    show selectionSurvivesReplacement;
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

      test('disabling selection ends the selection and its drag', () async {
        final log = _SelectionLog();
        final key = GlobalKey<_SwapState>();
        final app = createTuiTestApp(
          _Swap(
            key: key,
            before: viewport.build('abc', log),
            after: viewport.build('abc', log, selectable: false),
          ),
          width: 20,
          height: 8,
        );
        addTearDown(app.dispose);
        await _settle(app);

        _mouse(app, MouseEventType.down, 0);
        _mouse(app, MouseEventType.move, 2);
        expect(log.selections.last, isNotNull);
        expect(_highlightedCells(app.captureFrame()), isNotEmpty);
        log.selections.clear();

        key.currentState!.swap();
        app.pumpFrame();
        app.pumpFrame();
        expect(log.selections, [isNull]);
        expect(_highlightedCells(app.captureFrame()), isEmpty);

        // The held button no longer selects, and the keys have nothing to
        // select or copy.
        _mouse(app, MouseEventType.move, 3);
        _mouse(app, MouseEventType.up, 3);
        _ctrl(app, 'a');
        _ctrl(app, 'c');
        expect(log.selections, [isNull]);
        expect(log.copies, isEmpty);
        expect(_highlightedCells(app.captureFrame()), isEmpty);
      });

      if (viewport.keepsOnAppend) {
        test('appended text keeps the selection and its drag', () async {
          final log = _SelectionLog();
          final key = GlobalKey<_SwapState>();
          final app = createTuiTestApp(
            _Swap(
              key: key,
              before: viewport.build('ab', log),
              after: viewport.build('abcdef', log),
            ),
            width: 20,
            height: 8,
          );
          addTearDown(app.dispose);
          await _settle(app);

          _mouse(app, MouseEventType.down, 0);
          _mouse(app, MouseEventType.move, 2);
          final before = log.selections.last;
          expect(before, isNotNull);
          final highlighted = _highlightedCells(app.captureFrame());
          log.selections.clear();

          key.currentState!.swap();
          app.pumpFrame();
          app.pumpFrame();
          expect(log.selections, isEmpty, reason: 'nothing changed for it');
          expect(_highlightedCells(app.captureFrame()), highlighted);

          // The held button still extends it over the appended text.
          _mouse(app, MouseEventType.move, 4);
          _mouse(app, MouseEventType.up, 4);
          final after = log.selections.last;
          expect(after?.selection.start, before!.selection.start);
          expect(after!.text.length, greaterThan(before.text.length));
        });

        test('appended indicators that pair with the last one end it, and '
            'copy has nothing left to copy', () async {
          final log = _SelectionLog();
          final key = GlobalKey<_SwapState>();
          final app = createTuiTestApp(
            _Swap(
              key: key,
              before: viewport.build('x\u{1F1E6}', log),
              // The selected lone indicator pairs with the first appended
              // one: the old end, UTF-16 offset 3, falls inside that flag.
              after: viewport.build('x\u{1F1E6}\u{1F1E7}\u{1F1E8}', log),
            ),
            width: 20,
            height: 8,
          );
          addTearDown(app.dispose);
          await _settle(app);

          _ctrl(app, 'a');
          expect(log.selections.single?.text, contains('\u{1F1E6}'));
          log.selections.clear();

          key.currentState!.swap();
          app.pumpFrame();
          app.pumpFrame();
          expect(log.selections, [isNull]);
          expect(_highlightedCells(app.captureFrame()), isEmpty);
          _ctrl(app, 'c');
          expect(log.copies, isEmpty);
        });

        for (final (description, before, after) in [
          ('ordinary text', 'ab', 'abcdef'),
          (
            'a flag after a whole flag',
            'x\u{1F1FA}\u{1F1F8}',
            'x\u{1F1FA}\u{1F1F8}\u{1F1E6}\u{1F1E7}',
          ),
        ]) {
          test('appended $description keeps the selection and copies the '
              'same text', () async {
            final log = _SelectionLog();
            final key = GlobalKey<_SwapState>();
            final app = createTuiTestApp(
              _Swap(
                key: key,
                before: viewport.build(before, log),
                after: viewport.build(after, log),
              ),
              width: 20,
              height: 8,
            );
            addTearDown(app.dispose);
            await _settle(app);

            _ctrl(app, 'a');
            final all = log.selections.single;
            expect(all?.text, contains(before));
            final highlighted = _highlightedCells(app.captureFrame());
            log.selections.clear();

            key.currentState!.swap();
            app.pumpFrame();
            app.pumpFrame();
            expect(log.selections, isEmpty);
            expect(_highlightedCells(app.captureFrame()), highlighted);
            _ctrl(app, 'c');
            expect(log.copies, [all]);
          });
        }

        test('appended text that joins the last character ends it', () async {
          final log = _SelectionLog();
          final key = GlobalKey<_SwapState>();
          final app = createTuiTestApp(
            _Swap(
              key: key,
              before: viewport.build('ab', log),
              // A combining accent joins the b: the old end splits it.
              after: viewport.build('ab\u0301c', log),
            ),
            width: 20,
            height: 8,
          );
          addTearDown(app.dispose);
          await _settle(app);

          _ctrl(app, 'a');
          expect(log.selections.single, isNotNull);
          log.selections.clear();

          key.currentState!.swap();
          app.pumpFrame();
          app.pumpFrame();
          expect(log.selections, [isNull]);
          expect(_highlightedCells(app.captureFrame()), isEmpty);
        });
      }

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

  group('selectionSurvivesReplacement', () {
    const flagUs = '\u{1F1FA}\u{1F1F8}';
    const regionalF = '\u{1F1EB}';
    const regionalR = '\u{1F1F7}';
    const regionalA = '\u{1F1E6}';
    const regionalB = '\u{1F1E7}';
    const regionalC = '\u{1F1E8}';
    for (final (previous, next, survives, why) in const [
      ('ab', 'ab', true, 'unchanged'),
      ('', 'ab', true, 'grown from nothing'),
      ('ab', 'ab\ncd', true, 'a line appended'),
      ('ab', 'abc', true, 'a character appended'),
      ('ab', 'xab', false, 'prepended'),
      ('ab', 'a', false, 'shortened'),
      ('ab', 'ac', false, 'replaced'),
      ('ab', 'ab\u0301', false, 'an accent joins the last character'),
      ('\u{1F468}\u200D', '\u{1F468}\u200D\u{1F469}', false, 'a ZWJ joins'),
      (
        '$flagUs$regionalF',
        '$flagUs$regionalF$regionalR',
        false,
        'a flag pairs',
      ),
      (flagUs, '$flagUs$regionalF', true, 'a new flag starts'),
      (
        regionalA,
        '$regionalA$regionalB$regionalC',
        false,
        'a lone indicator pairs with the first of two appended',
      ),
      (
        '$flagUs$regionalF',
        '$flagUs$regionalF$regionalR$regionalA',
        false,
        'the last indicator pairs and leaves one over',
      ),
      (
        flagUs,
        '$flagUs$regionalA$regionalB',
        true,
        'a whole flag appended after a flag',
      ),
      ('ab', 'ab$flagUs', true, 'a flag appended after text'),
    ]) {
      test(why, () {
        expect(selectionSurvivesReplacement(previous, next), survives);
      });
    }
  });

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
  const _Viewport(this.name, this.build, {this.keepsOnAppend = true});

  final String name;
  final Widget Function(
    String text,
    _SelectionLog log, {
    bool restyled,
    bool selectable,
  })
  build;

  /// Whether text appended after the selection leaves it in place. Markdown
  /// does not: appended source can restyle the blocks before it, as an
  /// underline turns the paragraph above it into a heading.
  final bool keepsOnAppend;
}

final _viewports = <_Viewport>[
  _Viewport(
    'CodeView',
    (text, log, {restyled = false, selectable = true}) => _codeView(
      text,
      log,
      color: restyled ? Color.yellow : Color.white,
      selectable: selectable,
    ),
  ),
  _Viewport(
    'DiffView',
    (text, log, {restyled = false, selectable = true}) => DiffView(
      document: const UnifiedDiffParser().parse(
        '--- a.txt\n+++ a.txt\n@@ -1 +1 @@\n-x\n+$text\n',
      ),
      wrap: !restyled,
      selectable: selectable,
      autofocus: true,
      selectionBackgroundColor: _selected,
      onSelectionChanged: log.selections.add,
      onCopy: log.copy,
    ),
  ),
  _Viewport(
    'MarkdownView',
    keepsOnAppend: false,
    (text, log, {restyled = false, selectable = true}) => MarkdownView(
      markdown: text,
      theme: restyled
          ? MarkdownThemeData.fromTheme(
              ThemeData.dark.copyWith(text: Color.yellow),
            )
          : MarkdownThemeData.fromTheme(ThemeData.dark),
      selectable: selectable,
      autofocus: true,
      selectionBackgroundColor: _selected,
      onSelectionChanged: log.selections.add,
      onCopy: log.copy,
    ),
  ),
  _Viewport(
    'TextTable',
    (text, log, {restyled = false, selectable = true}) => TextTable(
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
      selectable: selectable,
      autofocus: true,
      selectionBackgroundColor: _selected,
      onSelectionChanged: log.selections.add,
      onCopy: log.copy,
    ),
  ),
];

Widget _codeView(
  String code,
  _SelectionLog log, {
  Color color = Color.white,
  bool selectable = true,
}) => CodeView(
  code: code,
  showLineNumbers: false,
  selectable: selectable,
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
