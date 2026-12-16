import 'dart:io';

import 'package:test/test.dart';

// test/rendering/paragraph_max_lines_test.dart holds how RenderParagraph
// treats maxLines: null is unlimited, a non-positive value is rejected by the
// constructor and the setter before anything is stored, and an equal valid
// value is a no-op.
void main() {
  final text = File('lib/src/widgets/text.dart').readAsStringSync();
  final rich = File('lib/src/widgets/rich_text.dart').readAsStringSync();

  test('widgets assert positive-or-null maxLines', () {
    expect(text, contains('maxLines == null || maxLines > 0'));
    expect(rich, contains('maxLines == null || maxLines > 0'));
  });

  test('widget updates validate maxLines before other render props', () {
    for (final source in [text, rich]) {
      final updateStart = source.indexOf('void updateRenderObject');
      expect(updateStart, greaterThan(0));
      final body = source.substring(updateStart);
      final maxLinesAssign = body.indexOf('maxLines = maxLines');
      final textAssign = body.indexOf('text =');
      expect(maxLinesAssign, greaterThan(0));
      expect(textAssign, greaterThan(maxLinesAssign));
    }
  });
}
