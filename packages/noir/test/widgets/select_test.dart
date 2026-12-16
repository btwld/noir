import 'package:noir/noir.dart';
import 'package:test/test.dart';

import '../helpers/buffer_capture.dart';
import '../helpers/key_driver.dart';
import '../helpers/tui_test_app.dart';

const _optionA = SelectOption<String>(name: 'A', value: 'a');
const _optionB = SelectOption<String>(name: 'B', value: 'b');
const _optionC = SelectOption<String>(name: 'C', value: 'c');
const _abcOptions = <SelectOption<String>>[_optionA, _optionB, _optionC];

void main() {
  group('Select', () {
    test(
      'ArrowDown advances highlight and fires onChanged but not onSelect',
      () async {
        final focusNode = FocusNode();
        final changes = <int>[];
        final selects = <int>[];
        final driver = KeyDriver(
          Select<String>(
            focusNode: focusNode,
            autofocus: true,
            height: 3,
            options: _abcOptions,
            onChanged: (i, _) => changes.add(i),
            onSelect: (i, _) => selects.add(i),
          ),
        );
        await driver.ready();
        expect(focusNode.hasFocus, isTrue);

        await driver.sendLogicalKey(LogicalKeyboardKey.arrowDown);
        expect(changes, equals([1]));
        expect(selects, isEmpty);
        driver.dispose();
      },
    );

    test('Enter fires onSelect with current highlight', () async {
      final focusNode = FocusNode();
      final selects = <int>[];
      final driver = KeyDriver(
        Select<String>(
          focusNode: focusNode,
          autofocus: true,
          selectedIndex: 1,
          height: 3,
          options: _abcOptions,
          onSelect: (i, _) => selects.add(i),
        ),
      );
      await driver.ready();
      await driver.sendLogicalKey(LogicalKeyboardKey.enter, code: 13);
      expect(selects, equals([1]));
      driver.dispose();
    });

    test('left click moves highlight and fires onSelect', () async {
      final changes = <int>[];
      final selects = <int>[];
      final driver = KeyDriver(
        Select<String>(
          height: 3,
          options: _abcOptions,
          onChanged: (i, _) => changes.add(i),
          onSelect: (i, _) => selects.add(i),
        ),
        paintFrames: true,
      );
      await driver.ready();

      await driver.sendMouse(
        MouseEvent(
          type: MouseEventType.down,
          button: MouseButton.left,
          x: 0,
          y: 1,
        ),
      );

      expect(changes, equals([1]));
      expect(selects, equals([1]));
      driver.dispose();
    });

    test('left click confirms already highlighted option', () async {
      final selects = <int>[];
      final driver = KeyDriver(
        Select<String>(
          selectedIndex: 1,
          height: 3,
          options: _abcOptions,
          onSelect: (i, _) => selects.add(i),
        ),
        paintFrames: true,
      );
      await driver.ready();

      await driver.sendMouse(
        MouseEvent(
          type: MouseEventType.down,
          button: MouseButton.left,
          x: 0,
          y: 1,
        ),
      );

      expect(selects, equals([1]));
      driver.dispose();
    });

    test('Home and End jump to bounds', () async {
      final changes = <int>[];
      final driver = KeyDriver(
        Select<int>(
          autofocus: true,
          height: 2,
          options: const [
            SelectOption(name: '1', value: 1),
            SelectOption(name: '2', value: 2),
            SelectOption(name: '3', value: 3),
            SelectOption(name: '4', value: 4),
          ],
          onChanged: (i, _) => changes.add(i),
        ),
      );
      await driver.ready();
      await driver.sendLogicalKey(LogicalKeyboardKey.end);
      await driver.sendLogicalKey(LogicalKeyboardKey.home);
      expect(changes, equals([3, 0]));
      driver.dispose();
    });

    test('PageDown clamps at end of list', () async {
      final changes = <int>[];
      final driver = KeyDriver(
        Select<int>(
          autofocus: true,
          height: 2,
          options: const [
            SelectOption(name: '1', value: 1),
            SelectOption(name: '2', value: 2),
            SelectOption(name: '3', value: 3),
          ],
          onChanged: (i, _) => changes.add(i),
        ),
      );
      await driver.ready();
      await driver.sendLogicalKey(LogicalKeyboardKey.pageDown);
      await driver.sendLogicalKey(LogicalKeyboardKey.pageDown);
      expect(changes, equals([2]));
      driver.dispose();
    });

    test('renders Unicode option text by terminal cells', () {
      final capture = BufferCapture(width: 8, height: 1);
      try {
        final captured = capture.capture(
          Select<int>(
            height: 1,
            options: const [
              SelectOption(name: '中', description: '😀', value: 1),
            ],
          ),
        );

        // A wide cluster fills its continuation cell. The separator follows it.
        expect(captured.getChar(0, 0), '中');
        expect(captured.getChar(1, 0), '');
        expect(captured.getChar(2, 0), ' ');
        expect(captured.getChar(3, 0), '😀');
        expect(captured.getChar(4, 0), '');
      } finally {
        capture.dispose();
      }
    });

    test('paints a wide ZWJ grapheme in the name and description', () {
      const cluster = '\u{1F468}\u200D\u{1F469}\u200D\u{1F467}';
      final capture = BufferCapture(width: 12, height: 1);
      try {
        final frame = capture.capture(
          const Select<String>(
            height: 1,
            options: [
              SelectOption(
                name: cluster,
                description: cluster,
                value: 'family',
              ),
            ],
          ),
        );

        expect(frame.toLines().single.trimRight(), '$cluster $cluster');
      } finally {
        capture.dispose();
      }
    });

    test('the highlighted option is bold, so it reads without color', () {
      final capture = BufferCapture(width: 10, height: 2);
      try {
        final captured = capture.capture(
          Select<int>(
            height: 2,
            selectedIndex: 1,
            options: const [
              SelectOption(name: 'One', value: 1, description: 'a'),
              SelectOption(name: 'Two', value: 2, description: 'b'),
            ],
          ),
        );

        for (var x = 0; x < 5; x++) {
          expect(captured.getCell(x, 0).isBold, isFalse, reason: 'row 0, $x');
          expect(captured.getCell(x, 1).isBold, isTrue, reason: 'row 1, $x');
        }
      } finally {
        capture.dispose();
      }
    });

    test('scroll indicator follows the laid-out rows, not the height '
        'hint', () {
      // The host grants fewer rows than `height` asks for, so the list
      // overflows its painted window even though `options.length` is below
      // the hint. The arrows have to describe what was painted.
      final capture = BufferCapture(width: 10, height: 4);
      try {
        final captured = capture.capture(
          SizedBox(
            width: 10,
            height: 4,
            child: Select<int>(
              height: 13,
              showScrollIndicator: true,
              options: List<SelectOption<int>>.generate(
                10,
                (i) => SelectOption(name: 'Item ${i + 1}', value: i),
              ),
            ),
          ),
        );

        expect(captured.getChar(9, 0), ' ', reason: 'top of list, no up arrow');
        expect(captured.getChar(9, 3), '▼', reason: 'six rows remain below');
      } finally {
        capture.dispose();
      }
    });

    test('a one-row window shows one arrow: down while more follow, '
        'otherwise up', () {
      // One row cannot hold both arrows. The bottom row wins, as in
      // ListView, and a filled row must not blank the up arrow on the last
      // option.
      final capture = BufferCapture(width: 8, height: 1);
      try {
        String indicatorAt(int selected) {
          final frame = capture.capture(
            Select<int>(
              height: 1,
              selectedIndex: selected,
              showScrollIndicator: true,
              backgroundColor: Color.blue,
              options: List<SelectOption<int>>.generate(
                3,
                (i) => SelectOption(name: 'Item $i', value: i),
              ),
            ),
          );
          expect(
            frame.toLines().single,
            startsWith('Item $selected'),
            reason: 'the selected option keeps the row',
          );
          return frame.getChar(6, 0);
        }

        expect(indicatorAt(0), '▼', reason: 'only options below');
        expect(indicatorAt(1), '▼', reason: 'both ways: the bottom row wins');
        expect(indicatorAt(2), '▲', reason: 'only options above');
      } finally {
        capture.dispose();
      }
    });

    test('a one-column Select keeps its option instead of an arrow', () {
      final capture = BufferCapture(width: 4, height: 2);
      try {
        final frame = capture.capture(
          SizedBox(
            width: 1,
            height: 2,
            child: Select<String>(
              height: 2,
              selectedIndex: 3,
              showScrollIndicator: true,
              options: [
                for (final name in ['A', 'B', 'C', 'D'])
                  SelectOption(name: name, value: name),
              ],
            ),
          ),
        );
        expect(frame.getChar(0, 0), 'C');
        expect(frame.getChar(0, 1), 'D');
      } finally {
        capture.dispose();
      }
    });

    test('scroll indicator leaves no gutter when every option fits', () {
      final capture = BufferCapture(width: 6, height: 2);
      try {
        final frame = capture.capture(
          const Theme(
            data: ThemeData(surfaceVariant: Color.red),
            child: SizedBox(
              width: 6,
              height: 2,
              child: Select<String>(
                height: 2,
                showScrollIndicator: true,
                backgroundColor: Color.blue,
                options: [
                  SelectOption(name: 'A', value: 'a'),
                  SelectOption(name: 'B', value: 'b'),
                ],
              ),
            ),
          ),
        );

        expect(
          frame.getBackgroundColor(5, 0),
          Color.red,
          reason:
              'the highlighted row owns the final cell when no '
              'indicator is visible',
        );
      } finally {
        capture.dispose();
      }
    });

    test('a zero-row Select paints no indicator outside its box', () {
      // `height: 0` is a legal hint, and a parent can still force the box
      // taller. Nothing is painted, so there is no window for an arrow to
      // describe — and the row above belongs to a sibling.
      final capture = BufferCapture(width: 10, height: 4);
      try {
        final captured = capture.capture(
          Column(
            children: [
              const Text('sentinel'),
              SizedBox(
                width: 10,
                height: 3,
                child: Select<int>(
                  height: 0,
                  showScrollIndicator: true,
                  options: List<SelectOption<int>>.generate(
                    5,
                    (i) => SelectOption(name: 'Item ${i + 1}', value: i),
                  ),
                ),
              ),
            ],
          ),
        );

        expect(
          captured.getChar(9, 0),
          ' ',
          reason: 'sentinel row is untouched',
        );
      } finally {
        capture.dispose();
      }
    });

    test('PageDown is a no-op when layout published zero rows', () async {
      final changes = <int>[];
      final driver = KeyDriver(
        SizedBox(
          width: 12,
          height: 0,
          child: Select<int>(
            autofocus: true,
            height: 5,
            options: List<SelectOption<int>>.generate(
              8,
              (i) => SelectOption(name: 'Item $i', value: i),
            ),
            onChanged: (i, _) => changes.add(i),
          ),
        ),
        paintFrames: true,
      );
      await driver.ready();
      await driver.sendLogicalKey(LogicalKeyboardKey.pageDown);
      expect(changes, isEmpty);
      driver.dispose();
    });
  });

  group('Select theming', () {
    test('an unthemed, unfocused list mutes its highlight', () {
      // BufferCapture never runs the autofocus microtask, so this is the
      // unfocused appearance: the highlight is surfaceVariant chrome, not
      // the selection accent.
      final capture = BufferCapture(width: 6, height: 2);
      try {
        final frame = capture.capture(
          const Select<String>(height: 2, options: _abcOptions),
        );
        expect(frame, BufferMatchers.hasColorAt(0, 1, Color.white));
        expect(
          frame,
          BufferMatchers.hasBackgroundAt(
            0,
            0,
            // 8-bit rounding of ThemeData.dark.surfaceVariant.
            Color.fromHex('#0f1013'),
          ),
        );
        expect(
          frame,
          BufferMatchers.hasBackgroundAt(0, 1, Color.black),
          reason: 'no ancestor Theme still means no list fill',
        );
      } finally {
        capture.dispose();
      }
    });

    test('a focused list keeps the original accent highlight', () async {
      final app = createTuiTestApp(
        const Select<String>(autofocus: true, height: 2, options: _abcOptions),
        width: 6,
        height: 2,
      );
      try {
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        app.pumpFrame();
        final frame = app.captureFrame();
        expect(
          frame,
          BufferMatchers.hasBackgroundAt(0, 0, const Color(0.2, 0.4, 0.8)),
        );
      } finally {
        app.dispose();
      }
    });

    test('an ancestor Theme supplies every unset color', () async {
      final theme = ThemeData.dark.copyWith(
        text: Color.yellow,
        surface: Color.blue,
        surfaceVariant: Color.red,
        selectedBackground: Color.magenta,
        selectedForeground: Color.cyan,
      );

      // Unfocused: the highlight uses the muted surfaceVariant token.
      final capture = BufferCapture(width: 8, height: 2);
      try {
        final frame = capture.capture(
          Theme(
            data: theme,
            child: const Select<String>(height: 2, options: _abcOptions),
          ),
        );
        expect(frame, BufferMatchers.hasColorAt(0, 0, Color.cyan));
        expect(frame, BufferMatchers.hasBackgroundAt(0, 0, Color.red));
        expect(frame, BufferMatchers.hasColorAt(0, 1, Color.yellow));
        expect(frame, BufferMatchers.hasBackgroundAt(0, 1, Color.blue));
      } finally {
        capture.dispose();
      }

      // Focused: the highlight uses the selection accent.
      final app = createTuiTestApp(
        Theme(
          data: theme,
          child: const Select<String>(
            autofocus: true,
            height: 2,
            options: _abcOptions,
          ),
        ),
        width: 8,
        height: 2,
      );
      try {
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        app.pumpFrame();
        final frame = app.captureFrame();
        expect(frame, BufferMatchers.hasBackgroundAt(0, 0, Color.magenta));
      } finally {
        app.dispose();
      }
    });

    test('an explicit color wins over the theme', () {
      final capture = BufferCapture(width: 8, height: 2);
      try {
        final frame = capture.capture(
          Theme(
            data: ThemeData.dark.copyWith(text: Color.yellow),
            child: const Select<String>(
              height: 2,
              color: Color.red,
              options: _abcOptions,
            ),
          ),
        );
        expect(frame, BufferMatchers.hasColorAt(0, 1, Color.red));
      } finally {
        capture.dispose();
      }
    });

    test('Color.transparent opts a themed list back out of a fill', () {
      final capture = BufferCapture(width: 8, height: 2);
      try {
        final frame = capture.capture(
          Theme(
            data: ThemeData.dark.copyWith(surface: Color.blue),
            child: const Select<String>(
              height: 2,
              backgroundColor: Color.transparent,
              options: _abcOptions,
            ),
          ),
        );
        expect(frame, isNot(BufferMatchers.hasBackgroundAt(0, 1, Color.blue)));
      } finally {
        capture.dispose();
      }
    });
  });
}
