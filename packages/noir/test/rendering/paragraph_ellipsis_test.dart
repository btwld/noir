import 'package:characters/characters.dart';
import 'package:noir/noir.dart';
import 'package:test/test.dart';

import '../helpers/buffer_capture.dart';

void main() {
  group('TextOverflow.ellipsis', () {
    late BufferCapture capture;

    setUp(() {
      capture = BufferCapture(width: 12, height: 4);
    });

    tearDown(() {
      capture.dispose();
    });

    /// Paints [child] in a box [width] cells wide and returns its region.
    CapturedBuffer paint(Widget child, {required int width, int? height}) =>
        capture.capture(SizedBox(width: width, height: height, child: child));

    String region(CapturedBuffer frame, int width, int height) =>
        frame.getRegion(0, 0, width, height);

    group('horizontal cuts', () {
      test('every cut line ends with the ellipsis; fitting lines do not', () {
        final frame = paint(
          const Text(
            'abcdefghij\nklmnopqrst\nuv',
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
          width: 6,
        );
        expect(region(frame, 6, 3), 'abc...\nklm...\nuv    ');
      });

      test('Text.rich cuts each line the same way', () {
        final frame = paint(
          const Text.rich(
            TextSpan(
              children: [
                TextSpan(text: 'abcdefghij\n'),
                TextSpan(text: 'kl'),
              ],
            ),
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
          width: 6,
        );
        expect(region(frame, 6, 2), 'abc...\nkl    ');
      });

      test('RichText cuts each line the same way', () {
        final frame = paint(
          const RichText(
            text: TextSpan(text: 'abcdefghij\nklmnopqrst'),
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
          width: 6,
        );
        expect(region(frame, 6, 2), 'abc...\nklm...');
      });

      test('a wide grapheme at the cut leaves a blank cell, never a half', () {
        for (final text in ['中文中文', '😀😀😀😀']) {
          final frame = paint(
            Text(
              text,
              softWrap: false,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            width: 6,
          );
          final first = text.characters.first;
          expect(region(frame, 6, 1), '$first... ', reason: text);
          expect(frame.getChar(2, 0), '.', reason: text);
          expect(frame.getChar(4, 0), '.', reason: text);
          expect(frame.getChar(5, 0), ' ', reason: text);
        }
      });

      test('wide graphemes that fit before the ellipsis are kept whole', () {
        final frame = paint(
          const Text(
            '中文中文',
            softWrap: false,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          width: 7,
        );
        expect(region(frame, 7, 1), '中文...');
      });

      test('a cut line shows its start under every alignment', () {
        for (final align in TextAlign.values) {
          final frame = paint(
            Text(
              'abcdefghij\nxy',
              softWrap: false,
              textAlign: align,
              overflow: TextOverflow.ellipsis,
            ),
            width: 6,
          );
          final fitting = switch (align) {
            TextAlign.left => 'xy    ',
            TextAlign.center => '  xy  ',
            TextAlign.right => '    xy',
          };
          expect(region(frame, 6, 2), 'abc...\n$fitting', reason: '$align');
        }
      });

      test('a leftover cell from a wide cut follows the alignment', () {
        final expected = {
          TextAlign.left: '中... ',
          TextAlign.center: ' 中...',
          TextAlign.right: ' 中...',
        };
        for (final MapEntry(key: align, value: line) in expected.entries) {
          final frame = paint(
            Text(
              '中文中文',
              softWrap: false,
              maxLines: 1,
              textAlign: align,
              overflow: TextOverflow.ellipsis,
            ),
            width: 6,
          );
          expect(region(frame, 6, 1), line, reason: '$align');
        }
      });
    });

    group('vertical cuts', () {
      test('maxLines puts the ellipsis right after the last kept text', () {
        final frame = paint(
          const Text(
            'one\ntwo\nthree',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          width: 10,
        );
        expect(region(frame, 10, 2), 'one       \ntwo...    ');
      });

      test('a height limit cuts lines like maxLines', () {
        final frame = paint(
          const Text('one\ntwo\nthree', overflow: TextOverflow.ellipsis),
          width: 10,
          height: 2,
        );
        expect(region(frame, 10, 3), 'one       \ntwo...    \n          ');
      });

      test('RichText ellipsizes its last visible line', () {
        final frame = paint(
          const RichText(
            text: TextSpan(text: 'one\ntwo\nthree'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          width: 10,
        );
        expect(region(frame, 10, 1), 'one...    ');
      });

      test('a last line without room for the ellipsis is cut for it', () {
        final frame = paint(
          const Text(
            'abcdefgh\nij',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          width: 8,
        );
        expect(region(frame, 8, 1), 'abcde...');
      });

      test('a wide last line is cut on a grapheme boundary', () {
        final frame = paint(
          const Text('中文中\nx', maxLines: 1, overflow: TextOverflow.ellipsis),
          width: 6,
        );
        expect(region(frame, 6, 1), '中... ');
      });

      test('the ellipsized last line is aligned as a whole', () {
        final expected = {
          TextAlign.left: 'ab...   ',
          TextAlign.center: '  ab... ',
          TextAlign.right: '   ab...',
        };
        for (final MapEntry(key: align, value: line) in expected.entries) {
          final frame = paint(
            Text(
              'ab\ncd',
              maxLines: 1,
              textAlign: align,
              overflow: TextOverflow.ellipsis,
            ),
            width: 8,
          );
          expect(region(frame, 8, 1), line, reason: '$align');
        }
      });

      test('an empty last visible line still shows the ellipsis', () {
        final frame = paint(
          const Text('a\n\nb', maxLines: 2, overflow: TextOverflow.ellipsis),
          width: 5,
        );
        expect(region(frame, 5, 2), 'a    \n...  ');
      });
    });

    group('narrow boxes', () {
      test('one to three cells show only as many dots as fit', () {
        for (var width = 1; width <= 3; width++) {
          for (final text in ['abcdef', '中文中文', 'a\nb']) {
            final frame = paint(
              Text(
                text,
                softWrap: false,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              width: width,
            );
            expect(
              region(frame, width + 1, 1),
              '${'.' * width} ',
              reason: '$text in $width cells',
            );
          }
        }
      });

      test('four cells keep one narrow grapheme before the ellipsis', () {
        final frame = paint(
          const Text(
            'abcdef',
            softWrap: false,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          width: 4,
        );
        expect(region(frame, 4, 1), 'a...');
      });
    });

    group('style', () {
      test('the ellipsis takes the style of the text kept at the cut', () {
        const text = Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: 'abc',
                style: TextStyle(color: Color.red),
              ),
              TextSpan(
                text: 'defgh',
                style: TextStyle(color: Color.blue),
              ),
            ],
          ),
          softWrap: false,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );

        final inBlue = paint(text, width: 7);
        expect(region(inBlue, 7, 1), 'abcd...');
        for (var x = 4; x < 7; x++) {
          expect(inBlue, BufferMatchers.hasColorAt(x, 0, Color.blue));
        }

        final inRed = paint(text, width: 6);
        expect(region(inRed, 6, 1), 'abc...');
        for (var x = 3; x < 6; x++) {
          expect(inRed, BufferMatchers.hasColorAt(x, 0, Color.red));
        }
      });

      test('an ellipsis with no kept text uses the style being cut', () {
        final frame = paint(
          const RichText(
            text: TextSpan(
              text: 'abcdef',
              style: TextStyle(color: Color.magenta),
            ),
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
          width: 3,
        );
        expect(region(frame, 3, 1), '...');
        expect(frame, BufferMatchers.hasColorAt(0, 0, Color.magenta));
      });

      test('an empty line falls back to the root style', () {
        final text = paint(
          const Text(
            'a\n\nb',
            style: TextStyle(color: Color.green),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          width: 5,
        );
        expect(text, BufferMatchers.hasColorAt(0, 1, Color.green));

        final rich = paint(
          const RichText(
            text: TextSpan(
              text: 'a\n\nb',
              style: TextStyle(color: Color.cyan),
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          width: 5,
        );
        expect(rich, BufferMatchers.hasColorAt(0, 1, Color.cyan));
      });
    });

    test('clip overflow is unchanged', () {
      final frame = paint(
        const Text('abcdefghij\nuv', softWrap: false, maxLines: 1),
        width: 6,
      );
      expect(region(frame, 7, 1), 'abcdef ');
    });
  });
}
