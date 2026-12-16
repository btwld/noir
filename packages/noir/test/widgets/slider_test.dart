import 'dart:math' as math;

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

  group('Slider focus cue', () {
    const theme = ThemeData(
      accent: Color.magenta,
      accentForeground: Color.black,
      scrollbarThumb: Color.yellow,
      scrollbarTrack: Color.blue,
      textMuted: Color.cyan,
    );

    // Two sliders, the first focused, each one row of [width] cells.
    Future<(TuiTestApp, FocusNode, FocusNode)> pumpPair({
      Color? trackColor,
      Color? thumbColor,
      double? viewportSize,
      Axis axis = Axis.horizontal,
      bool enabled = true,
      int width = 10,
    }) async {
      final first = FocusNode();
      final second = FocusNode();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      Widget slider(FocusNode node, {bool autofocus = false}) => SizedBox(
        width: axis == Axis.horizontal ? width : 1,
        height: axis == Axis.horizontal ? 1 : width,
        child: Slider(
          value: 0,
          axis: axis,
          viewportSize: viewportSize,
          trackColor: trackColor,
          thumbColor: thumbColor,
          focusNode: node,
          autofocus: autofocus,
          onChanged: enabled ? (_) {} : null,
        ),
      );
      final app = createTuiTestApp(
        Theme(
          data: theme,
          child: (axis == Axis.horizontal ? Column.new : Row.new)(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [slider(first, autofocus: true), slider(second)],
          ),
        ),
        width: axis == Axis.horizontal ? width : 2,
        height: axis == Axis.horizontal ? 2 : width,
      );
      addTearDown(app.dispose);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      app.pumpFrame();
      return (app, first, second);
    }

    Future<void> settle(TuiTestApp app) async {
      await Future<void>.delayed(Duration.zero);
      app.pumpFrame();
    }

    test('an explicit thumbColor paints in both focus states', () async {
      // The track is the theme's scrollbar thumb color: muting the thumb to
      // that token would hide it.
      final (app, first, second) = await pumpPair(
        trackColor: theme.scrollbarThumb,
        thumbColor: Color.green,
      );
      expect(first.hasFocus, isTrue);
      var frame = app.captureFrame();
      expect(frame, BufferMatchers.hasBackgroundAt(0, 0, Color.green));
      expect(frame, BufferMatchers.hasBackgroundAt(1, 0, Color.yellow));
      expect(frame, BufferMatchers.hasBackgroundAt(0, 1, Color.green));
      expect(frame, BufferMatchers.hasBackgroundAt(1, 1, Color.yellow));

      second.requestFocus();
      await settle(app);
      frame = app.captureFrame();
      expect(frame, BufferMatchers.hasBackgroundAt(0, 0, Color.green));
      expect(frame, BufferMatchers.hasBackgroundAt(0, 1, Color.green));

      first.requestFocus();
      await settle(app);
      frame = app.captureFrame();
      expect(frame, BufferMatchers.hasBackgroundAt(0, 0, Color.green));
      expect(frame, BufferMatchers.hasBackgroundAt(0, 1, Color.green));
    });

    test('with an explicit thumbColor the grip alone marks focus', () async {
      final (app, first, second) = await pumpPair(
        trackColor: theme.scrollbarThumb,
        thumbColor: Color.green,
      );
      var frame = app.captureFrame();
      expect(frame, BufferMatchers.hasCharAt(0, 0, '\u2503'));
      expect(frame, BufferMatchers.hasCharAt(0, 1, ' '));

      second.requestFocus();
      await settle(app);
      frame = app.captureFrame();
      expect(frame, BufferMatchers.hasCharAt(0, 0, ' '));
      expect(frame, BufferMatchers.hasCharAt(0, 1, '\u2503'));

      first.requestFocus();
      await settle(app);
      frame = app.captureFrame();
      expect(frame, BufferMatchers.hasCharAt(0, 0, '\u2503'));
      expect(frame, BufferMatchers.hasCharAt(0, 1, ' '));
    });

    test('the default thumb takes the accent and the grip while focused and '
        'mutes when focus leaves', () async {
      final (app, first, second) = await pumpPair();
      var frame = app.captureFrame();
      expect(frame, BufferMatchers.hasBackgroundAt(0, 0, Color.magenta));
      expect(frame, BufferMatchers.hasCharAt(0, 0, '\u2503'));
      expect(frame, BufferMatchers.hasColorAt(0, 0, Color.black));
      expect(frame, BufferMatchers.hasBackgroundAt(1, 0, Color.blue));
      expect(frame, BufferMatchers.hasBackgroundAt(0, 1, Color.yellow));
      expect(frame, BufferMatchers.hasCharAt(0, 1, ' '));

      second.requestFocus();
      await settle(app);
      frame = app.captureFrame();
      expect(frame, BufferMatchers.hasBackgroundAt(0, 0, Color.yellow));
      expect(frame, BufferMatchers.hasCharAt(0, 0, ' '));
      expect(frame, BufferMatchers.hasBackgroundAt(0, 1, Color.magenta));
      expect(frame, BufferMatchers.hasCharAt(0, 1, '\u2503'));
      expect(first.hasFocus, isFalse);
    });

    test('a disabled slider paints the muted thumb without a grip, even with '
        'an explicit thumbColor', () async {
      final (app, first, _) = await pumpPair(
        thumbColor: Color.green,
        enabled: false,
      );
      expect(first.hasFocus, isFalse);
      final frame = app.captureFrame();
      for (final y in [0, 1]) {
        expect(frame, BufferMatchers.hasBackgroundAt(0, y, Color.cyan));
        expect(frame, BufferMatchers.hasCharAt(0, y, ' '));
      }
    });

    test(
      'the grip sits in the middle of a wide thumb on either axis',
      () async {
        final (horizontal, _, _) = await pumpPair(viewportSize: 100);
        var frame = horizontal.captureFrame();
        // Half the track: five cells starting at the first, grip in the third.
        for (var x = 0; x < 5; x++) {
          expect(frame, BufferMatchers.hasBackgroundAt(x, 0, Color.magenta));
          expect(
            frame,
            BufferMatchers.hasCharAt(x, 0, x == 2 ? '\u2503' : ' '),
          );
        }
        expect(frame, BufferMatchers.hasBackgroundAt(5, 0, Color.blue));

        final (vertical, _, second) = await pumpPair(
          viewportSize: 100,
          axis: Axis.vertical,
        );
        frame = vertical.captureFrame();
        for (var y = 0; y < 5; y++) {
          expect(frame, BufferMatchers.hasBackgroundAt(0, y, Color.magenta));
          expect(
            frame,
            BufferMatchers.hasCharAt(0, y, y == 2 ? '\u2501' : ' '),
          );
          expect(frame, BufferMatchers.hasBackgroundAt(1, y, Color.yellow));
        }
        second.requestFocus();
        await settle(vertical);
        frame = vertical.captureFrame();
        expect(frame, BufferMatchers.hasCharAt(0, 2, ' '));
        expect(frame, BufferMatchers.hasCharAt(1, 2, '\u2501'));
      },
    );

    test('the grip keeps the fill of a translucent thumb', () async {
      final (app, _, _) = await pumpPair(
        viewportSize: 100,
        trackColor: Color.blue,
        thumbColor: const Color(1, 0, 0, 0.5),
      );
      final row = app.captureFrame().cells[0];
      expect(row[2].char, '\u2503');
      // Drawn once over the track, not a second time under the grip.
      for (final x in [0, 1, 3, 4]) {
        expect(row[2].background, row[x].background, reason: 'cell $x');
      }
      expect(row[2].background, isNot(row[5].background));
    });

    // The grip is legible against the fill the cell shows: a translucent
    // thumb blended over the track, not the thumb's own color.
    for (final (name, track, thumb, grip) in [
      (
        'a dark translucent thumb on a light track',
        Color.white,
        const Color(0, 0, 0, 0.25),
        Color.black,
      ),
      (
        'a light translucent thumb on a dark track',
        Color.black,
        const Color(1, 1, 1, 0.25),
        Color.white,
      ),
    ]) {
      test('the grip stays legible on $name', () async {
        final (app, _, _) = await pumpPair(
          viewportSize: 100,
          trackColor: track,
          thumbColor: thumb,
        );
        final row = app.captureFrame().cells[0];
        final fill = Color.lerp(
          track,
          Color(thumb.r, thumb.g, thumb.b),
          thumb.a,
        );
        expect(row[2].char, '\u2503');
        expect(row[2].foreground.toHex(), grip.toHex());
        // The thumb is blended once, the same under the grip as beside it.
        for (final x in [0, 1, 2, 3, 4]) {
          expect(row[x].background.toHex(), fill.toHex(), reason: 'cell $x');
        }
        expect(row[5].background.toHex(), track.toHex());
        expect(
          _contrast(row[2].foreground, row[2].background),
          greaterThanOrEqualTo(4.5),
        );
      });
    }

    for (final (name, thumb, grip) in [
      ('light', Color.white, Color.black),
      ('dark', Color.blue, Color.white),
    ]) {
      test('the grip stays legible on a $name explicit thumb', () async {
        final (app, _, _) = await pumpPair(thumbColor: thumb);
        final frame = app.captureFrame();
        expect(frame, BufferMatchers.hasBackgroundAt(0, 0, thumb));
        expect(frame, BufferMatchers.hasCharAt(0, 0, '\u2503'));
        expect(frame, BufferMatchers.hasColorAt(0, 0, grip));
      });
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

/// The WCAG contrast ratio between two opaque colors.
double _contrast(Color a, Color b) {
  double luminance(Color color) {
    double linear(double channel) => channel <= 0.04045
        ? channel / 12.92
        : math.pow((channel + 0.055) / 1.055, 2.4).toDouble();
    return 0.2126 * linear(color.r) +
        0.7152 * linear(color.g) +
        0.0722 * linear(color.b);
  }

  final la = luminance(a);
  final lb = luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}
