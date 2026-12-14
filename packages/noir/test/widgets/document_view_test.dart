import 'package:noir/noir.dart';
import 'package:noir/src/widgets/document_view.dart';
import 'package:test/test.dart';

import '../helpers/buffer_capture.dart';

const _fill = Color(0.5, 0.1, 0.1);

void main() {
  test('row backgrounds map a blank line that follows a wrapped line', () {
    final capture = BufferCapture(width: 5, height: 4);
    addTearDown(capture.dispose);
    const text = 'aaaa bbbb\n\ncc';

    final frame = capture.capture(
      const DocumentView(
        text: TextSpan(text: text),
        plainText: text,
        rowBackgrounds: <DocumentRowBackground>[
          // The blank source line, which lays out with no runs.
          DocumentRowBackground(start: 10, color: _fill),
          // The first glyph of the last line only.
          DocumentRowBackground(start: 11, end: 12, color: _fill),
        ],
      ),
    );

    final surface = ThemeData.dark.surface.toHex();
    expect(frame.toLines().take(4), <String>['aaaa', 'bbbb', '', 'cc']);
    expect(frame.getBackgroundColor(4, 0).toHex(), surface);
    expect(frame.getBackgroundColor(4, 1).toHex(), surface);
    expect(frame.getBackgroundColor(0, 2).toHex(), _fill.toHex());
    expect(frame.getBackgroundColor(4, 2).toHex(), _fill.toHex());
    expect(frame.getBackgroundColor(0, 3).toHex(), _fill.toHex());
    expect(frame.getBackgroundColor(1, 3).toHex(), surface);
  });

  test('row backgrounds start after the line-number gutter', () {
    final capture = BufferCapture(width: 8, height: 2);
    addTearDown(capture.dispose);
    const text = 'ab\ncd';

    final frame = capture.capture(
      const DocumentView(
        text: TextSpan(text: text),
        plainText: text,
        showLineNumbers: true,
        rowBackgrounds: <DocumentRowBackground>[
          DocumentRowBackground(start: 3, color: _fill),
        ],
      ),
    );

    final surface = ThemeData.dark.surface.toHex();
    expect(frame.toLines().take(2), <String>[' 1 ab', ' 2 cd']);
    expect(frame.getBackgroundColor(7, 0).toHex(), surface);
    expect(frame.getBackgroundColor(0, 1).toHex(), surface);
    expect(frame.getBackgroundColor(2, 1).toHex(), surface);
    expect(frame.getBackgroundColor(3, 1).toHex(), _fill.toHex());
    expect(frame.getBackgroundColor(7, 1).toHex(), _fill.toHex());
  });
  test('line-number gutters stay inside zero and narrow viewports', () {
    final capture = BufferCapture(width: 8, height: 3);
    addTearDown(capture.dispose);
    final diff = const UnifiedDiffParser().parse(
      '--- a.txt\n+++ a.txt\n@@ -1,2 +1,2 @@\n-old\n+new\n same\n',
    );
    final views = <String, Widget>{
      'code': const CodeView(code: 'a\nb\nc'),
      'long code': const CodeView(code: 'abcdef\nb'),
      'wrapped code': const CodeView(code: 'abcdef\nb', wrap: true),
      'document': const DocumentView(
        text: TextSpan(text: 'ab\ncd'),
        plainText: 'ab\ncd',
        showLineNumbers: true,
        rowBackgrounds: <DocumentRowBackground>[
          DocumentRowBackground(start: 3, color: _fill),
        ],
      ),
      'diff': DiffView(document: diff),
      'split diff': DiffView(document: diff, mode: DiffViewMode.split),
    };

    // The three-cell gutter (' 1 ') is wider than every viewport but the
    // last, so each narrower viewport must clip its labels.
    for (final (width, height) in [(0, 0), (0, 2), (1, 2), (2, 2), (5, 0)]) {
      for (final MapEntry(key: name, value: view) in views.entries) {
        final frame = capture.capture(
          Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, height: height, child: view),
          ),
        );
        for (var y = 0; y < frame.height; y++) {
          for (var x = 0; x < frame.width; x++) {
            if (x < width && y < height) continue;
            final reason = '$name ${width}x$height painted at ($x, $y)';
            expect(frame.getChar(x, y), ' ', reason: reason);
            expect(frame.getBackgroundColor(x, y), Color.black, reason: reason);
          }
        }
      }
    }

    final fitting = capture.capture(
      const Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: 3, height: 2, child: CodeView(code: 'a\nb')),
      ),
    );
    expect(fitting.toLines(), <String>[' 1', ' 2', '']);
  });
}
