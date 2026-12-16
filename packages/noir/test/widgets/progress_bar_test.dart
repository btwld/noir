import 'package:noir/noir.dart';
import 'package:test/test.dart';

import '../helpers/buffer_capture.dart';

void main() {
  group('ProgressBar', () {
    late BufferCapture capture;

    setUpAll(() {
      capture = BufferCapture(width: 12, height: 1);
    });

    tearDownAll(() {
      capture.dispose();
    });

    String render(double value, {int width = 8}) => capture
        .capture(ProgressBar(value: value, width: width))
        .toText()
        .trim();

    test('an empty bar is all track', () {
      expect(render(0), '░░░░░░░░');
    });

    test('a full bar is all fill', () {
      expect(render(1), '████████');
    });

    test('a half bar splits at the midpoint', () {
      expect(render(0.5), '████░░░░');
    });

    test('a fractional cell uses an eighth-block glyph', () {
      // 8 cells * 0.5625 = 4.5 cells -> four full plus a half block.
      expect(render(0.5625), '████▌░░░');
    });

    test('values outside 0..1 clamp instead of overflowing', () {
      expect(render(-3), '░░░░░░░░');
      expect(render(9), '████████');
      expect(render(double.nan), '░░░░░░░░');
    });

    test('the rendered width always equals the requested width', () {
      for (var step = 0; step <= 40; step++) {
        expect(render(step / 40).length, 8, reason: 'step $step');
      }
    });

    test('a zero-width bar renders nothing', () {
      expect(render(0.5, width: 0), isEmpty);
    });

    test('a constrained bar fills by the cells it actually gets', () {
      // The default 20 cells squeezed to 10: half of 10 is 5 cells, not the
      // first 10 of 20 (which would read as a full bar).
      final frame = capture.capture(
        const SizedBox(width: 10, child: ProgressBar(value: 0.5)),
      );
      expect(frame.toLines().single, '█████░░░░░');
    });

    test(
      'a constrained bar keeps eighth-cell steps at its effective width',
      () {
        // 8 effective of 20 cells * 0.5625 = 4.5 cells -> four full and a half.
        final frame = capture.capture(
          const SizedBox(width: 8, child: ProgressBar(value: 0.5625)),
        );
        expect(frame.toLines().single, '████▌░░░');
      },
    );

    test('a full constrained bar fills exactly the constrained cells', () {
      final frame = capture.capture(
        const SizedBox(width: 6, child: ProgressBar(value: 1)),
      );
      expect(frame.toLines().single, '██████');
      expect(frame.getChar(6, 0), ' ');
    });

    test('a zero-width constraint renders nothing', () {
      final frame = capture.capture(
        const SizedBox(width: 0, child: ProgressBar(value: 0.5)),
      );
      expect(frame.toLines().single, isEmpty);
    });

    test('a bar narrower than its constraint keeps its configured width', () {
      final frame = capture.capture(
        const SizedBox(width: 12, child: ProgressBar(value: 0.5, width: 4)),
      );
      expect(frame.toLines().single, '██░░');
    });

    test('fill and track take their colors from the theme', () {
      final frame = capture.capture(
        Theme(
          data: ThemeData.dark.copyWith(
            accent: Color.magenta,
            scrollbarTrack: Color.blue,
          ),
          child: const ProgressBar(value: 0.5, width: 4),
        ),
      );
      expect(frame, BufferMatchers.hasColorAt(0, 0, Color.magenta));
      expect(frame, BufferMatchers.hasColorAt(3, 0, Color.blue));
    });
  });
}
