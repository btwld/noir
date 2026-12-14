import 'package:noir/noir.dart';
import 'package:test/test.dart';

import '../../example/components_demo.dart';
import '../../example/data_table_demo.dart';
import '../../example/listview_demo.dart';
import '../../example/parity_components_demo.dart';
import '../../example/theme_demo.dart';
import '../helpers/tui_test_app.dart';

/// Behavior coverage for catalog demos added with the tree-scoped exit and
/// component-parity work.
void main() {
  test('components demo toggles a control and ends through the tree', () async {
    final app = createTuiTestApp(
      const ComponentsDemoApp(),
      width: 62,
      height: 16,
    );
    try {
      await _settle(app);
      expect(_render(app), contains('■ soft wrap'));

      // Autofocus lands on the first checkbox; Space toggles it.
      app.mockInput.typeText(' ');
      await _settle(app);
      expect(_render(app), contains('□ soft wrap'));

      app.mockInput.pressCtrl('q');
      await _settle(app);
      expect(app.exitRequests, [0]);
    } finally {
      app.dispose();
    }
  });

  test('components demo steps and resets its progress', () async {
    final app = createTuiTestApp(
      const ComponentsDemoApp(),
      width: 62,
      height: 16,
    );
    try {
      await _settle(app);
      expect(_render(app), contains('3/10'));

      // Tab past the two toggles (the disabled one is skipped) to Step.
      app.mockInput
        ..pressTab()
        ..pressTab()
        ..typeText(' ');
      await _settle(app);
      expect(_render(app), contains('4/10'));
    } finally {
      app.dispose();
    }
  });

  test(
    'components demo switches category and recolors the same sheet',
    () async {
      final app = createTuiTestApp(
        const ComponentsDemoApp(),
        width: 64,
        height: 18,
      );
      try {
        await _settle(app);
        final dark = app.captureFrame();
        final darkTitle = dark.findText('Components demo').single;
        expect(dark.toText(), contains('soft wrap'));

        app.mockInput
          ..pressShiftTab()
          ..pressArrow(ArrowDirection.right);
        await _settle(app);

        final foundation = app.captureFrame();
        expect(foundation.toText(), contains('Panel states'));
        expect(foundation.toText(), contains('Accent border + marker'));
        expect(foundation.toText(), isNot(contains('soft wrap')));

        app.mockInput.pressCtrl('t');
        await _settle(app);
        final alternate = app.captureFrame();
        final alternateTitle = alternate.findText('Components demo').single;
        expect(
          alternate.getForegroundColor(alternateTitle.x, alternateTitle.y),
          isNot(dark.getForegroundColor(darkTitle.x, darkTitle.y)),
          reason: 'the palette switch recolors the complete specimen tree',
        );
        expect(alternate.toText(), contains('Panel states'));
      } finally {
        app.dispose();
      }
    },
  );

  test(
    'components demo exercises modal focus, palette, and pointer blocking',
    () async {
      final app = createTuiTestApp(
        const ComponentsDemoApp(),
        width: 64,
        height: 18,
      );
      try {
        await _settle(app);

        // Move from the first control to the category tabs, then select the
        // third specimen without depending on private widget state.
        app.mockInput
          ..pressShiftTab()
          ..pressArrow(ArrowDirection.right)
          ..pressArrow(ArrowDirection.right);
        await _settle(app);

        var frame = app.captureFrame();
        expect(frame.toText(), contains('Modal behavior'));
        expect(frame.toText(), contains('Background presses: 0'));
        final background = frame.findText('Background action').single;

        // Tab from the category selector to the launcher and open by key.
        app.mockInput
          ..pressTab()
          ..pressEnter();
        await _settle(app);

        frame = app.captureFrame();
        expect(frame.toText(), contains('Review changes'));
        expect(frame.toText(), contains('Tab and Shift+Tab stay inside.'));
        final darkTitle = frame.findText('Review changes').single;
        final darkTitleColor = frame.getForegroundColor(
          darkTitle.x,
          darkTitle.y,
        );

        // The overlay inherits the live palette while it remains mounted.
        app.mockInput.pressCtrl('t');
        await _settle(app);
        frame = app.captureFrame();
        final emberTitle = frame.findText('Review changes').single;
        expect(
          frame.getForegroundColor(emberTitle.x, emberTitle.y),
          isNot(darkTitleColor),
        );

        // The old background location is still covered by the modal barrier.
        app.mockMouse.click(
          background.x + 'Background action'.length - 1,
          background.y,
        );
        await _settle(app);
        frame = app.captureFrame();
        expect(frame.toText(), contains('Review changes'));

        // Initial focus is Cancel. Two forward steps wrap back to it.
        app.mockInput
          ..pressTab()
          ..pressTab()
          ..pressEnter();
        await _settle(app);
        frame = app.captureFrame();
        expect(frame.toText(), isNot(contains('Review changes')));
        expect(frame.toText(), contains('Result: cancelled'));
        expect(frame.toText(), contains('Transitions: 1 open / 1 close'));
        expect(frame.toText(), contains('Background presses: 0'));

        // Reopen from the restored launcher and exercise the confirm action.
        app.mockInput.pressEnter();
        await _settle(app);
        final confirm = app.captureFrame().findText('Confirm').single;
        app.mockMouse.click(confirm.x, confirm.y);
        await _settle(app);
        frame = app.captureFrame();
        expect(frame.toText(), contains('Result: approved'));
        expect(frame.toText(), contains('Transitions: 2 open / 2 close'));
      } finally {
        app.dispose();
      }
    },
  );

  test(
    'components demo shows data states under both palettes at 64x18',
    () async {
      final app = createTuiTestApp(
        const ComponentsDemoApp(),
        width: 64,
        height: 18,
      );
      try {
        await _settle(app);
        app.mockInput
          ..pressShiftTab()
          ..pressArrow(ArrowDirection.right)
          ..pressArrow(ArrowDirection.right)
          ..pressArrow(ArrowDirection.right);
        await _settle(app);

        final dark = app.captureFrame();
        for (final text in const [
          'Loading…',
          'No options.',
          'Options unavailable.',
          'noir_cli',
          'src / expanded',
          'noir.dart / selected',
          'archive / collapsed',
        ]) {
          expect(dark.toText(), contains(text), reason: text);
        }
        final darkLoading = dark.findText('Loading…').single;

        app.mockInput.pressCtrl('t');
        await _settle(app);
        final alternate = app.captureFrame();
        final alternateLoading = alternate.findText('Loading…').single;
        expect(
          alternate.getBackgroundColor(alternateLoading.x, alternateLoading.y),
          isNot(dark.getBackgroundColor(darkLoading.x, darkLoading.y)),
        );
        expect(alternate.toText(), contains('archive / collapsed'));
      } finally {
        app.dispose();
      }
    },
  );

  test(
    'components demo keeps data queries editable around its palette shortcut',
    () async {
      final app = createTuiTestApp(
        const ComponentsDemoApp(),
        width: 64,
        height: 18,
      );
      try {
        await _settle(app);
        app.mockInput
          ..pressShiftTab()
          ..pressArrow(ArrowDirection.right)
          ..pressArrow(ArrowDirection.right)
          ..pressArrow(ArrowDirection.right);
        await _settle(app);

        app.mockInput.pressTab();
        await _settle(app);

        app.mockInput.typeText('t');
        await _settle(app);

        var frame = app.captureFrame();
        expect(frame.toText(), contains('readyt'));
        expect(frame.toText(), contains('DARK'));

        app.mockInput
          ..pressBackspace()
          ..pressCtrl('t');
        await _settle(app);

        frame = app.captureFrame();
        expect(frame.toText(), contains('EMBER'));
        expect(frame.toText(), contains('ready'));
        expect(frame.toText(), isNot(contains('readyt')));
      } finally {
        app.dispose();
      }
    },
  );

  test('data table demo sorts by a clicked header and opens a row', () async {
    final app = createTuiTestApp(
      const DataTableDemoApp(),
      width: 50,
      height: 20,
    );
    try {
      await _settle(app);
      // The window shows the head of the list, so the first body row is the
      // only order fact visible without scrolling.
      expect(_firstBodyRow(app), 'noir');

      final header = app.captureFrame().findText('package').single;
      app.mockMouse.click(header.x, header.y);
      await _settle(app);

      expect(_render(app), contains('package▲'));
      expect(
        _firstBodyRow(app),
        'analyzer',
        reason: 'the demo owns row order and reordered its own list',
      );

      app.mockInput.pressEnter();
      await _settle(app);
      expect(_render(app), contains('Opened analyzer.'));
    } finally {
      app.dispose();
    }
  });

  test('data table demo cycles sortable columns from the keyboard', () async {
    final app = createTuiTestApp(
      const DataTableDemoApp(),
      width: 50,
      height: 20,
    );
    try {
      await _settle(app);

      app.mockInput.typeText('s');
      await _settle(app);
      expect(_render(app), contains('package▲'));
      expect(_firstBodyRow(app), 'analyzer');

      app.mockInput.typeText('s');
      await _settle(app);
      expect(_render(app), contains('package▼'));
      expect(_firstBodyRow(app), 'yaml');

      app.mockInput.typeText('s');
      await _settle(app);
      expect(_render(app), contains('state▲'));
      expect(_firstBodyRow(app), 'test');
    } finally {
      app.dispose();
    }
  });

  test('listview demo moves its highlight and confirms a row', () async {
    final app = createTuiTestApp(
      const ListViewDemoApp(),
      width: 60,
      height: 18,
    );
    try {
      await _settle(app);
      expect(_render(app), contains('Enter or click a row'));

      app.mockInput
        ..pressArrow(ArrowDirection.down)
        ..pressArrow(ArrowDirection.down)
        ..pressEnter();
      await _settle(app);

      expect(_render(app), contains('Confirmed item 2 of 500.'));
    } finally {
      app.dispose();
    }
  });

  test('theme demo cycles dark, light, and a custom palette', () async {
    final app = createTuiTestApp(const ThemeDemoApp(), width: 60, height: 14);
    try {
      await _settle(app);
      Color titleColor() {
        final frame = app.captureFrame();
        final title = frame.findText('Theme demo').single;
        return frame.getForegroundColor(title.x, title.y);
      }

      // The buffer keeps 8-bit channels.
      Matcher near(Color color) => isA<Color>()
          .having((c) => c.r, 'r', closeTo(color.r, 1 / 255))
          .having((c) => c.g, 'g', closeTo(color.g, 1 / 255))
          .having((c) => c.b, 'b', closeTo(color.b, 1 / 255));
      Color surfaceColor() => app.captureFrame().getBackgroundColor(0, 0);

      expect(_render(app), contains('dark'));
      expect(titleColor(), near(ThemeData.dark.text));
      expect(surfaceColor(), near(ThemeData.dark.surface));

      app.mockInput.typeText('t');
      await _settle(app);
      expect(_render(app), contains('light'));
      expect(
        titleColor(),
        near(ThemeData.light.text),
        reason: 'the scaffold title reads the swapped text token',
      );
      expect(surfaceColor(), near(ThemeData.light.surface));

      app.mockInput.typeText('t');
      await _settle(app);
      expect(_render(app), contains('sunset'));
      expect(titleColor(), isNot(ThemeData.dark.text));

      app.mockInput.typeText('t');
      await _settle(app);
      expect(_render(app), contains('dark'));
    } finally {
      app.dispose();
    }
  });

  test('parity components demo renders its document viewport', () async {
    final app = createTuiTestApp(const ParityComponentsDemoApp());
    try {
      await _settle(app);
      final rendered = app.captureFrame().toText();
      expect(rendered, contains('ASCII'));
      expect(rendered, contains('void main'));
    } finally {
      app.dispose();
    }
  });

  test('components demo lands on a fresh frame after each resize', () async {
    // A resize must leave no stale cells and no layout from the old size:
    // the frame after a transition equals a fresh start at the new size.
    const sizes = [(80, 24), (100, 30), (120, 40), (80, 24)];
    Future<List<String>> freshFrame(int width, int height) async {
      final app = createTuiTestApp(
        const ComponentsDemoApp(),
        width: width,
        height: height,
      );
      try {
        await _settle(app);
        app.mockInput.pressCtrl('s'); // Hold the spinner on one frame.
        await _settle(app);
        return _cellRows(app);
      } finally {
        app.dispose();
      }
    }

    final (startWidth, startHeight) = sizes.first;
    final app = createTuiTestApp(
      const ComponentsDemoApp(),
      width: startWidth,
      height: startHeight,
    );
    try {
      await _settle(app);
      app.mockInput.pressCtrl('s');
      await _settle(app);
      for (final (width, height) in sizes.skip(1)) {
        app.resize(width, height);
        await _settle(app);
        final resized = _cellRows(app);
        expect(resized, hasLength(height));
        expect(
          resized,
          await freshFrame(width, height),
          reason: 'after resizing to ${width}x$height',
        );
      }
    } finally {
      app.dispose();
    }
  });
}

/// The package name in the table's first body row, immediately under the
/// header. A titled Panel may put a box-drawing cell in column 0.
String _firstBodyRow(TuiTestApp app) {
  final frame = app.captureFrame();
  final header = frame.findText('package').single;
  return frame
      .getRegion(0, header.y + 1, frame.width, 1)
      .replaceAll(RegExp('[┌┐└┘─│]'), '')
      .trim()
      .split(RegExp(r'\s+'))
      .first;
}

String _render(TuiTestApp app) {
  app.pumpFrame();
  return app.captureFrame().toText();
}

Future<void> _settle(TuiTestApp app) async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
  app.pumpFrame();
}

/// Each row of the frame as its characters, colors, and attributes.
List<String> _cellRows(TuiTestApp app) {
  final frame = app.captureFrame();
  return [
    for (var y = 0; y < frame.height; y++)
      [
        for (var x = 0; x < frame.width; x++)
          () {
            final cell = frame.getCell(x, y);
            return '${cell.char}|${cell.foreground}|${cell.background}|'
                '${cell.attributes}';
          }(),
      ].join(' '),
  ];
}
