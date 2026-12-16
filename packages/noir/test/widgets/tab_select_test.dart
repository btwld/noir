import 'package:noir/noir.dart';
import 'package:test/test.dart';

import '../helpers/buffer_capture.dart';
import '../helpers/key_driver.dart';

const _tabs = <SelectOption<String>>[
  SelectOption(name: 'One', description: 'first', value: 'one'),
  SelectOption(name: 'Two', description: 'second', value: 'two'),
  SelectOption(name: 'Three', description: 'third', value: 'three'),
];

void main() {
  test('TabSelect supports arrows, brackets, wrapping, and Enter', () async {
    final changes = <int>[];
    final selections = <int>[];
    final driver = KeyDriver(
      TabSelect<String>(
        options: _tabs,
        selectedIndex: 2,
        wrapSelection: true,
        autofocus: true,
        onChanged: (index, _) => changes.add(index),
        onSelect: (index, _) => selections.add(index),
      ),
    );
    await driver.ready();

    await driver.sendLogicalKey(LogicalKeyboardKey.arrowRight);
    await driver.sendCharacter('[');
    await driver.sendLogicalKey(LogicalKeyboardKey.enter, code: 13);

    expect(changes, <int>[0, 2]);
    expect(selections, <int>[2]);
    driver.dispose();
  });

  test('TabSelect paints fixed-width tabs, underline, and description', () {
    final capture = BufferCapture(width: 12, height: 3);
    try {
      final frame = capture.capture(
        const TabSelect<String>(options: _tabs, tabWidth: 6, selectedIndex: 1),
      );

      expect(frame.getChar(7, 0), 'T');
      expect(frame.getChar(6, 1), '▬');
      expect(frame.getChar(1, 2), 's');
    } finally {
      capture.dispose();
    }
  });

  test('TabSelect paints content-sized tabs from terminal cell widths', () {
    const contentTabs = <SelectOption<String>>[
      SelectOption(name: '表', value: 'wide'),
      SelectOption(name: 'Two', value: 'two'),
    ];
    final capture = BufferCapture(width: 9, height: 1);
    try {
      final frame = capture.capture(
        const TabSelect<String>(
          options: contentTabs,
          tabWidth: null,
          selectedIndex: 1,
          showScrollArrows: false,
          showDescription: false,
          showUnderline: false,
        ),
      );

      expect(frame.getChar(1, 0), '表');
      expect(frame.getChar(5, 0), 'T');
      expect(frame.getChar(7, 0), 'o');
    } finally {
      capture.dispose();
    }
  });

  test('TabSelect applies terminal attributes to the selected label', () {
    final capture = BufferCapture(width: 10, height: 1);
    try {
      final frame = capture.capture(
        const TabSelect<String>(
          options: _tabs,
          tabWidth: 5,
          selectedTextAttributes: Attr.bold,
          showDescription: false,
          showUnderline: false,
        ),
      );

      expect(frame.getCell(1, 0).isBold, isTrue);
      expect(frame.getCell(6, 0).isBold, isFalse);
    } finally {
      capture.dispose();
    }
  });

  test('TabSelect pointer selects a visible cell-width tab', () async {
    final changes = <int>[];
    final selections = <int>[];
    final driver = KeyDriver(
      TabSelect<String>(
        options: _tabs,
        tabWidth: 5,
        onChanged: (index, _) => changes.add(index),
        onSelect: (index, _) => selections.add(index),
      ),
      paintFrames: true,
    );
    await driver.ready();

    await driver.sendMouse(
      MouseEvent(
        type: MouseEventType.down,
        button: MouseButton.left,
        x: 6,
        y: 0,
      ),
    );

    expect(changes, <int>[1]);
    expect(selections, <int>[1]);
    driver.dispose();
  });

  test('TabSelect pointer maps content-sized tab boundaries', () async {
    final changes = <int>[];
    final selections = <int>[];
    final driver = KeyDriver(
      TabSelect<String>(
        options: _tabs,
        tabWidth: null,
        showDescription: false,
        showUnderline: false,
        onChanged: (index, _) => changes.add(index),
        onSelect: (index, _) => selections.add(index),
      ),
      paintFrames: true,
    );
    await driver.ready();

    await driver.sendMouse(
      MouseEvent(
        type: MouseEventType.down,
        button: MouseButton.left,
        x: 10,
        y: 0,
      ),
    );

    expect(changes, <int>[2]);
    expect(selections, <int>[2]);
    driver.dispose();
  });

  test('TabSelect paints nothing outside a narrow or empty box', () {
    for (final tabWidth in <int?>[4, null]) {
      for (final (width, height) in [(5, 0), (0, 3), (1, 3), (2, 3), (3, 3)]) {
        expect(
          _spillOutside(width: width, height: height, tabWidth: tabWidth),
          isEmpty,
          reason: '$width x $height box, tabWidth $tabWidth',
        );
      }
    }
  });

  test('TabSelect keeps tab row, underline, and description in its box', () {
    for (final tabWidth in <int?>[4, null]) {
      for (final height in [1, 2]) {
        expect(
          _spillOutside(width: 9, height: height, tabWidth: tabWidth),
          isEmpty,
          reason: 'height $height, tabWidth $tabWidth',
        );
      }
    }
  });

  test('TabSelect can preserve existing focus on pointer selection', () async {
    final focusNode = FocusNode();
    final selections = <int>[];
    final driver = KeyDriver(
      TabSelect<String>(
        options: _tabs,
        tabWidth: 5,
        focusNode: focusNode,
        requestFocusOnPointer: false,
        onSelect: (index, _) => selections.add(index),
      ),
      paintFrames: true,
    );
    await driver.ready();

    await driver.sendMouse(
      MouseEvent(
        type: MouseEventType.down,
        button: MouseButton.left,
        x: 6,
        y: 0,
      ),
    );

    expect(selections, <int>[1]);
    expect(focusNode.hasFocus, isFalse);
    driver.dispose();
    focusNode.dispose();
  });
}

/// Paints a [TabSelect] into a [width] x [height] box at (2, 1) over a field
/// of `#` and returns every cell outside that box that is no longer `#`.
List<String> _spillOutside({
  required int width,
  required int height,
  required int? tabWidth,
  int selectedIndex = 2,
}) {
  const fieldWidth = 14;
  const fieldHeight = 6;
  final capture = BufferCapture(width: fieldWidth, height: fieldHeight);
  try {
    final frame = capture.capture(
      SizedBox(
        width: fieldWidth,
        height: fieldHeight,
        child: Stack(
          children: [
            Column(
              children: [
                for (var row = 0; row < fieldHeight; row++)
                  const Text('##############'),
              ],
            ),
            Positioned(
              left: 2,
              top: 1,
              width: width,
              height: height,
              child: TabSelect<String>(
                options: const [
                  SelectOption(name: 'Alpha', description: 'first tab'),
                  SelectOption(name: 'Beta', description: 'second tab'),
                  SelectOption(name: 'Gamma', description: 'third tab'),
                  SelectOption(name: 'Delta', description: 'fourth tab'),
                ],
                selectedIndex: selectedIndex,
                tabWidth: tabWidth,
              ),
            ),
          ],
        ),
      ),
    );
    return [
      for (var y = 0; y < fieldHeight; y++)
        for (var x = 0; x < fieldWidth; x++)
          if ((x < 2 || x >= 2 + width || y < 1 || y >= 1 + height) &&
              frame.getChar(x, y) != '#')
            '($x,$y)=${frame.getChar(x, y)}',
    ];
  } finally {
    capture.dispose();
  }
}
