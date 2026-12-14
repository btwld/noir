import 'package:noir/noir.dart';
import 'package:test/test.dart';

import '../helpers/buffer_capture.dart';
import '../helpers/key_driver.dart';
import '../helpers/tui_test_app.dart';

void main() {
  test('Slider keyboard emits stepped, page, and boundary values', () async {
    final values = <double>[];
    final driver = KeyDriver(
      Slider(
        value: 5,
        max: 10,
        step: 2,
        viewportSize: 4,
        autofocus: true,
        onChanged: values.add,
      ),
    );
    await driver.ready();

    await driver.sendLogicalKey(LogicalKeyboardKey.arrowRight);
    await driver.sendLogicalKey(LogicalKeyboardKey.pageDown);
    await driver.sendLogicalKey(LogicalKeyboardKey.home);
    await driver.sendLogicalKey(LogicalKeyboardKey.end);

    expect(values, <double>[7, 9, 0, 10]);
    driver.dispose();
  });

  test('Slider pointer maps the local track position to its range', () async {
    final values = <double>[];
    final driver = KeyDriver(
      SizedBox(
        width: 11,
        height: 1,
        child: Slider(value: 0, onChanged: values.add),
      ),
      paintFrames: true,
    );
    await driver.ready();

    await driver.sendMouse(
      MouseEvent(
        type: MouseEventType.down,
        button: MouseButton.left,
        x: 5,
        y: 0,
      ),
    );

    expect(values.single, closeTo(50, 0.001));
    driver.dispose();
  });

  test(
    'Slider pointer maps the first cell to min and the last to max',
    () async {
      for (final axis in Axis.values) {
        final values = <double>[];
        final horizontal = axis == Axis.horizontal;
        final driver = KeyDriver(
          SizedBox(
            width: horizontal ? 10 : 1,
            height: horizontal ? 1 : 10,
            child: Slider(
              value: 50,
              min: -20,
              max: 80,
              axis: axis,
              onChanged: values.add,
            ),
          ),
          paintFrames: true,
        );
        await driver.ready();

        for (final cell in [9, 0]) {
          await driver.sendMouse(
            MouseEvent(
              type: MouseEventType.down,
              button: MouseButton.left,
              x: horizontal ? cell : 0,
              y: horizontal ? 0 : cell,
            ),
          );
          await driver.sendMouse(
            MouseEvent(
              type: MouseEventType.up,
              button: MouseButton.left,
              x: horizontal ? cell : 0,
              y: horizontal ? 0 : cell,
            ),
          );
        }

        expect(values, <double>[80, 80, -20, -20], reason: '$axis');
        driver.dispose();
      }
    },
  );

  test('Slider arrows move only the focused slider', () async {
    final first = <double>[];
    final second = <double>[];
    final secondNode = FocusNode();
    final driver = KeyDriver(
      Column(
        children: [
          SizedBox(width: 10, child: Slider(value: 50, onChanged: first.add)),
          SizedBox(
            width: 10,
            child: Slider(
              value: 50,
              focusNode: secondNode,
              autofocus: true,
              onChanged: second.add,
            ),
          ),
        ],
      ),
    );
    await driver.ready();
    expect(secondNode.hasFocus, isTrue);

    await driver.sendLogicalKey(LogicalKeyboardKey.arrowRight);
    await driver.sendLogicalKey(LogicalKeyboardKey.home);

    expect(first, isEmpty);
    expect(second, <double>[51, 0]);
    driver.dispose();
    secondNode.dispose();
  });

  test('a focused Slider paints its thumb in the accent, an unfocused one '
      'mutes it', () async {
    const theme = ThemeData(
      accent: Color.magenta,
      scrollbarThumb: Color.yellow,
      scrollbarTrack: Color.blue,
    );
    final app = createTuiTestApp(
      Theme(
        data: theme,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 10, child: Slider(value: 0, onChanged: (_) {})),
            SizedBox(
              width: 10,
              child: Slider(value: 0, autofocus: true, onChanged: (_) {}),
            ),
          ],
        ),
      ),
      width: 10,
      height: 2,
    );
    try {
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      app.pumpFrame();
      final frame = app.captureFrame();
      expect(frame, BufferMatchers.hasBackgroundAt(0, 0, Color.yellow));
      expect(frame, BufferMatchers.hasBackgroundAt(1, 0, Color.blue));
      expect(frame, BufferMatchers.hasBackgroundAt(0, 1, Color.magenta));
      expect(frame, BufferMatchers.hasBackgroundAt(1, 1, Color.blue));
    } finally {
      app.dispose();
    }
  });

  test('vertical Slider handles drag movement on its local axis', () async {
    final values = <double>[];
    final driver = KeyDriver(
      SizedBox(
        width: 1,
        height: 11,
        child: Slider(value: 0, axis: Axis.vertical, onChanged: values.add),
      ),
      paintFrames: true,
    );
    await driver.ready();

    await driver.sendMouse(
      MouseEvent(
        type: MouseEventType.down,
        button: MouseButton.left,
        x: 0,
        y: 2,
      ),
    );
    await driver.sendMouse(
      MouseEvent(
        type: MouseEventType.move,
        button: MouseButton.left,
        x: 0,
        y: 8,
      ),
    );
    await driver.sendMouse(
      MouseEvent(type: MouseEventType.up, button: MouseButton.left, x: 0, y: 8),
    );

    expect(values.first, closeTo(20, 0.001));
    expect(values.last, closeTo(80, 0.001));
    driver.dispose();
  });

  test('disabled Slider ignores keyboard and pointer input', () async {
    var bubbledRight = 0;
    final driver = KeyDriver(
      Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            bubbledRight++;
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: const SizedBox(width: 10, child: Slider(value: 25)),
      ),
      paintFrames: true,
    );
    await driver.ready();

    await driver.sendLogicalKey(LogicalKeyboardKey.arrowRight);
    await driver.sendMouse(
      MouseEvent(
        type: MouseEventType.down,
        button: MouseButton.left,
        x: 8,
        y: 0,
      ),
    );

    expect(bubbledRight, 1);
    driver.dispose();
  });

  test('zero-range Slider is disabled and paints a full thumb', () async {
    final values = <double>[];
    final driver = KeyDriver(
      SizedBox(
        width: 5,
        child: Slider(
          value: 5,
          min: 5,
          max: 5,
          autofocus: true,
          onChanged: values.add,
        ),
      ),
      paintFrames: true,
    );
    addTearDown(driver.dispose);
    await driver.ready();

    await driver.sendLogicalKey(LogicalKeyboardKey.arrowRight);
    await driver.sendMouse(
      MouseEvent(
        type: MouseEventType.down,
        button: MouseButton.left,
        x: 4,
        y: 0,
      ),
    );

    expect(values, isEmpty);

    final capture = BufferCapture(width: 5, height: 1);
    try {
      final frame = capture.capture(Slider(value: 5, min: 5, max: 5));
      for (var x = 0; x < 5; x++) {
        expect(
          frame,
          BufferMatchers.hasBackgroundAt(x, 0, ThemeData.dark.textMuted),
        );
      }
    } finally {
      capture.dispose();
    }
  });

  test('Slider paints a viewport-sized thumb and disabled theme', () {
    final capture = BufferCapture(width: 10, height: 1);
    try {
      final frame = capture.capture(const Slider(value: 50, viewportSize: 20));

      expect(
        frame,
        BufferMatchers.hasBackgroundAt(4, 0, ThemeData.dark.textMuted),
      );
      expect(
        frame,
        BufferMatchers.hasBackgroundAt(0, 0, ThemeData.dark.scrollbarTrack),
      );
    } finally {
      capture.dispose();
    }
  });

  test('thumb ratio includes the viewport in total content size', () {
    final capture = BufferCapture(width: 10, height: 1);
    try {
      final frame = capture.capture(const Slider(value: 0, viewportSize: 100));

      expect(
        frame,
        BufferMatchers.hasBackgroundAt(4, 0, ThemeData.dark.textMuted),
      );
      expect(
        frame,
        BufferMatchers.hasBackgroundAt(5, 0, ThemeData.dark.scrollbarTrack),
      );
    } finally {
      capture.dispose();
    }
  });
}
