import 'dart:math' as math;

import 'package:noir/noir.dart';
import 'package:noir/noir_low_level.dart';
import 'package:noir/src/framework/element.dart'
    show Element, RenderObjectElement;
import 'package:test/test.dart';

import '../helpers/buffer_capture.dart';
import '../helpers/test_element_host.dart';

/// Text that sets no style is drawn in the enclosing theme's text color, so
/// it stays readable on that theme's surface. Explicit and inherited span
/// colors win, and text with no theme above it keeps the white default.
///
/// Every expectation reads the foreground and background a capture actually
/// holds for each glyph, not the palette tokens.
void main() {
  final variants = <String, Widget Function()>{
    'Text': () => const Text('Ab'),
    'Text.rich': () => const Text.rich(TextSpan(text: 'Ab')),
    'RichText': () => const RichText(text: TextSpan(text: 'Ab')),
    'Text.rich with an unstyled child span': () =>
        const Text.rich(TextSpan(children: [TextSpan(text: 'Ab')])),
  };

  for (final MapEntry(key: variant, value: build) in variants.entries) {
    group('unstyled $variant', () {
      for (final (name, palette) in const [
        ('dark', ThemeData.dark),
        ('light', ThemeData.light),
        ('custom', _custom),
      ]) {
        test('takes the $name theme text color on its surface', () {
          final cells = _glyphs(
            Theme(
              data: palette,
              child: Container(color: palette.surface, child: build()),
            ),
          );
          for (final (foreground, background) in cells) {
            expect(foreground, _near(palette.text));
            expect(background, _near(palette.surface));
            if (!identical(palette, _custom)) {
              expect(
                _contrast(foreground, background),
                greaterThanOrEqualTo(7),
              );
            }
          }
        });
      }

      test('stays white with no theme above it', () {
        for (final (foreground, _) in _glyphs(build())) {
          expect(foreground, _near(Color.white));
        }
      });
    });
  }

  group('explicit colors win over the theme', () {
    const red = Color(0.8, 0.1, 0.1);
    final cases = <String, Widget>{
      'a Text style': const Text('Ab', style: TextStyle(color: red)),
      'a Text.rich style': const Text.rich(
        TextSpan(text: 'Ab'),
        style: TextStyle(color: red),
      ),
      'a span style its unstyled child inherits': const Text.rich(
        TextSpan(
          text: 'A',
          style: TextStyle(color: red),
          children: [TextSpan(text: 'b')],
        ),
      ),
      'a RichText span style its unstyled child inherits': const RichText(
        text: TextSpan(
          text: 'A',
          style: TextStyle(color: red),
          children: [TextSpan(text: 'b')],
        ),
      ),
      'an explicit white': const Text(
        'Ab',
        // Spelled out on purpose: this case is about a caller's own white.
        // ignore: avoid_redundant_argument_values
        style: TextStyle(color: Color.white),
      ),
    };
    for (final MapEntry(key: name, value: widget) in cases.entries) {
      test(name, () {
        final expected = name == 'an explicit white' ? Color.white : red;
        final cells = _glyphs(
          Theme(
            data: ThemeData.light,
            child: Container(color: ThemeData.light.surface, child: widget),
          ),
        );
        for (final (foreground, background) in cells) {
          expect(foreground, _near(expected));
          expect(background, _near(ThemeData.light.surface));
        }
      });
    }
  });

  test('unstyled text follows a theme change, styled text does not', () {
    final renderer = Renderer.create(4, 1, testing: true);
    addTearDown(renderer.dispose);
    const red = Color(0.8, 0.1, 0.1);
    Widget scene(ThemeData palette, {TextStyle? style}) => Theme(
      data: palette,
      child: Container(
        color: palette.surface,
        child: Text('Ab', style: style),
      ),
    );
    final host = TestElementHost()..mount(scene(ThemeData.dark));
    addTearDown(host.dispose);
    final buffer = renderer.nextBuffer;
    host.pumpFrame(buffer: buffer, constraints: _space);
    expect(_foregrounds(buffer), everyElement(_near(ThemeData.dark.text)));

    host
      ..update(scene(ThemeData.light))
      ..pumpFrame(buffer: buffer, constraints: _space);
    expect(_foregrounds(buffer), everyElement(_near(ThemeData.light.text)));

    host
      ..update(scene(ThemeData.light, style: const TextStyle(color: red)))
      ..pumpFrame(buffer: buffer, constraints: _space);
    expect(_foregrounds(buffer), everyElement(_near(red)));

    host
      ..update(scene(ThemeData.dark, style: const TextStyle(color: red)))
      ..pumpFrame(buffer: buffer, constraints: _space);
    expect(_foregrounds(buffer), everyElement(_near(red)));

    host
      ..update(scene(_custom))
      ..pumpFrame(buffer: buffer, constraints: _space);
    expect(_foregrounds(buffer), everyElement(_near(_custom.text)));
  });

  test('an update under the same theme keeps the same root style', () {
    Widget scene() => Theme(
      data: ThemeData.light,
      child: Text('Ab', key: const ValueKey('text')),
    );
    final host = TestElementHost()..mount(scene());
    addTearDown(host.dispose);
    host.pumpFrame(constraints: _space);
    final paragraph = _paragraph(host);
    final style = paragraph.style;
    expect(style.color, ThemeData.light.text);

    host.update(scene());
    expect(paragraph.style, same(style));
  });
}

const _space = BoxConstraints.tight(width: 4, height: 1);

RenderParagraph _paragraph(TestElementHost host) {
  RenderParagraph? found;
  void visit(Element element) {
    if (element case RenderObjectElement(
      renderObject: final RenderParagraph paragraph,
    )) {
      found = paragraph;
    }
    element.visitChildren(visit);
  }

  visit(host.root!);
  return found!;
}

const _custom = ThemeData(
  surface: Color(0.1, 0.05, 0.2),
  text: Color(0.95, 0.85, 0.4),
);

/// The foreground and background of the two glyphs `A` and `b`.
List<(Color, Color)> _glyphs(Widget scene) {
  final capture = BufferCapture(width: 4, height: 1);
  try {
    final frame = capture.capture(scene);
    expect(frame.toLines().first, startsWith('Ab'));
    return [
      for (var x = 0; x < 2; x++)
        (frame.getForegroundColor(x, 0), frame.getBackgroundColor(x, 0)),
    ];
  } finally {
    capture.dispose();
  }
}

List<Color> _foregrounds(Buffer buffer) {
  final frame = CapturedBuffer.fromBuffer(buffer);
  expect(frame.toLines().first, startsWith('Ab'));
  return [for (var x = 0; x < 2; x++) frame.getForegroundColor(x, 0)];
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
