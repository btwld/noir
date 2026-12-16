import 'package:noir/noir.dart';
import 'package:noir/noir_low_level.dart' show RenderTextArea;
import 'package:test/test.dart';

import '../helpers/buffer_capture.dart';
import '../helpers/tui_test_app.dart';
import '../helpers/widget_tester.dart';

void main() {
  test('an empty TextArea keeps its exact or bounded configured rows', () {
    final tester = WidgetTester(maxWidth: 20, maxHeight: 10);
    addTearDown(tester.dispose);

    Size sizeOf(TextArea area) {
      tester.pumpWidget(Align(alignment: Alignment.topLeft, child: area));
      return tester.renderObject<RenderTextArea>(RenderTextArea)!.size;
    }

    expect(sizeOf(const TextArea(width: 10, height: 3)), const Size(10, 3));
    expect(
      sizeOf(const TextArea(width: 10, height: 3, placeholder: 'hint')),
      const Size(10, 3),
    );
    expect(
      sizeOf(const TextArea(width: 10, height: 2, maxHeight: 4)),
      const Size(10, 2),
    );
    expect(
      sizeOf(
        const TextArea(value: 'a\nb\nc', width: 10, height: 2, maxHeight: 4),
      ),
      const Size(10, 3),
    );
    expect(
      sizeOf(
        const TextArea(
          value: 'a\nb\nc\nd\ne',
          width: 10,
          height: 2,
          maxHeight: 4,
        ),
      ),
      const Size(10, 4),
    );
    expect(
      sizeOf(const TextArea(value: '', width: 10, height: 2, maxHeight: 4)),
      const Size(10, 2),
    );
  });

  test('a focused empty TextArea puts the cursor on its first cell', () async {
    for (final area in const [
      TextArea(autofocus: true, width: 5, height: 2),
      TextArea(autofocus: true, width: 5, height: 2, maxHeight: 4),
      TextArea(autofocus: true, width: 5, height: 2, placeholder: '密码'),
      TextArea(autofocus: true, width: 5, height: 2, softWrap: true),
    ]) {
      final app = createTuiTestApp(
        Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 2, top: 1),
            child: area,
          ),
        ),
        width: 10,
        height: 6,
      );
      try {
        app.pumpFrame();
        await Future<void>.delayed(Duration.zero);
        app.pumpFrame();
        final frame = app.captureFrame();
        expect(frame.cursor.visible, isTrue);
        expect(frame.cursor.x, 2);
        expect(frame.cursor.y, 1);
      } finally {
        app.dispose();
      }
    }
  });

  test('a zero-extent TextArea paints nothing outside its bounds', () {
    final capture = BufferCapture(width: 12, height: 3);
    addTearDown(capture.dispose);

    const areas = [
      TextArea(width: 10, height: 0, placeholder: 'hint'),
      TextArea(width: 0, height: 2, placeholder: 'hint'),
      TextArea(
        width: 10,
        height: 0,
        placeholder: 'hint',
        backgroundColor: Color.red,
      ),
      TextArea(width: 10, height: 0, value: 'text'),
      SizedBox(width: 10, height: 0, child: TextArea(placeholder: 'hint')),
    ];
    for (final (index, area) in areas.indexed) {
      final frame = capture.capture(
        Align(alignment: Alignment.topLeft, child: area),
      );
      expect(frame.toLines(), ['', '', ''], reason: 'case $index');
      expect(frame.cursor.visible, isFalse, reason: 'case $index');
    }
  });

  test('a focused zero-extent TextArea keeps its cursor hidden', () async {
    const areas = [
      SizedBox(width: 0, height: 0, child: TextArea(autofocus: true)),
      SizedBox(width: 5, height: 0, child: TextArea(autofocus: true)),
      SizedBox(width: 0, height: 3, child: TextArea(autofocus: true)),
      SizedBox(
        width: 0,
        height: 0,
        child: TextArea(autofocus: true, softWrap: true, maxHeight: 9),
      ),
      TextArea(autofocus: true, width: 4, height: 0, placeholder: 'hint'),
    ];
    for (final (index, area) in areas.indexed) {
      final app = createTuiTestApp(
        Align(alignment: Alignment.topLeft, child: area),
        width: 8,
        height: 3,
      );
      try {
        app.pumpFrame();
        await Future<void>.delayed(Duration.zero);
        app.pumpFrame();
        final frame = app.captureFrame();
        expect(frame.cursor.visible, isFalse, reason: 'case $index');
        expect(frame.toLines(), ['', '', ''], reason: 'case $index');
      } finally {
        app.dispose();
      }
    }
  });
}
