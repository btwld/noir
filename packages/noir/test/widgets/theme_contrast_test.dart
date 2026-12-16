import 'dart:math' as math;

import 'package:noir/noir.dart';
import 'package:test/test.dart';

import '../helpers/buffer_capture.dart';

/// Both built-in palettes keep every token readable against what it is
/// drawn on, by the WCAG contrast ratio: 4.5:1 for text, 3:1 for the parts
/// of a control that are not text.
void main() {
  for (final (name, palette) in const [
    ('dark', ThemeData.dark),
    ('light', ThemeData.light),
  ]) {
    group('$name palette', () {
      test('body text is comfortably readable', () {
        expect(_contrast(palette.text, palette.surface), greaterThan(7));
        expect(_contrast(palette.text, palette.surfaceVariant), greaterThan(7));
        expect(_contrast(palette.cursor, palette.surface), greaterThan(7));
      });

      test('muted, accent, and status text is readable on both surfaces', () {
        for (final background in [palette.surface, palette.surfaceVariant]) {
          for (final (token, color) in [
            ('textMuted', palette.textMuted),
            ('accent', palette.accent),
            ('success', palette.success),
            ('warning', palette.warning),
            ('danger', palette.danger),
            ('info', palette.info),
          ]) {
            expect(
              _contrast(color, background),
              greaterThanOrEqualTo(4.5),
              reason: token,
            );
          }
        }
      });

      test('filled selections and accents keep their text readable', () {
        expect(
          _contrast(palette.selectedForeground, palette.selectedBackground),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(palette.accentForeground, palette.accent),
          greaterThanOrEqualTo(4.5),
        );
      });

      test('a badge label is readable on every status fill', () {
        for (final (token, fill) in [
          ('textMuted', palette.textMuted),
          ('success', palette.success),
          ('warning', palette.warning),
          ('danger', palette.danger),
          ('info', palette.info),
        ]) {
          expect(
            _contrast(palette.accentForeground, fill),
            greaterThanOrEqualTo(4.5),
            reason: token,
          );
        }
      });

      test('a scrollbar thumb stands out from its track', () {
        expect(
          _contrast(palette.scrollbarThumb, palette.scrollbarTrack),
          greaterThanOrEqualTo(3),
        );
      });

      test('a diff tints its changed rows and keeps them readable', () {
        final capture = BufferCapture(width: 24, height: 6);
        addTearDown(capture.dispose);
        final frame = capture.capture(
          Theme(
            data: palette,
            child: DiffView(
              document: const UnifiedDiffParser().parse(
                '--- a.txt\n+++ a.txt\n@@ -1 +1 @@\n-old line\n+new line\n',
              ),
            ),
          ),
        );
        for (final (row, status) in [
          ('-old line', palette.danger),
          ('+new line', palette.success),
        ]) {
          final at = frame.findText(row).single;
          final foreground = frame.getForegroundColor(at.x, at.y);
          final tint = frame.getBackgroundColor(at.x, at.y);
          expect(foreground, _near(status), reason: row);
          expect(
            _contrast(foreground, tint),
            greaterThanOrEqualTo(4.5),
            reason: '$row text on its tint',
          );
          expect(
            _contrast(tint, palette.surface),
            greaterThan(1.1),
            reason: '$row is tinted',
          );
        }
      });

      test('borders separate regions without competing with text', () {
        final ratio = _contrast(palette.border, palette.surface);
        expect(ratio, greaterThan(1.4));
        expect(ratio, lessThan(_contrast(palette.textMuted, palette.surface)));
      });
    });
  }

  test('the light palette is light and the dark palette is dark', () {
    expect(_luminance(ThemeData.light.surface), greaterThan(0.8));
    expect(_luminance(ThemeData.light.text), lessThan(0.05));
    expect(_luminance(ThemeData.dark.surface), lessThan(0.05));
  });
}

/// [color] as a buffer stores it, in 8-bit channels.
Matcher _near(Color color) => isA<Color>()
    .having((c) => c.r, 'r', closeTo(color.r, 1 / 255))
    .having((c) => c.g, 'g', closeTo(color.g, 1 / 255))
    .having((c) => c.b, 'b', closeTo(color.b, 1 / 255));

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

double _luminance(Color color) {
  double channel(double c) =>
      c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(color.r) +
      0.7152 * channel(color.g) +
      0.0722 * channel(color.b);
}
