import 'package:meta/meta.dart';

import '../core/terminal_style.dart';
import '../framework/build_context.dart';
import '../framework/widget.dart';
import '../painting/text_highlight.dart';
import '../painting/text_layout.dart';
import '../painting/text_span.dart';
import '../painting/text_style.dart';
import '../rendering/object.dart';
import '../rendering/paragraph.dart';
import 'theme.dart';

/// A run of text with a single style, rendered through the terminal text
/// pipeline.
///
/// Supported styling is the terminal-representable subset of [TextStyle]:
/// foreground/background `Color`, [FontWeight] normal/bold/dim, [FontStyle]
/// italic, underline and line-through [TextDecoration], and the
/// terminal-specific blink/reverse [TextEffect]s. [TextAlign] supports left,
/// center, and right.
///
/// Flutter compatibility note: fontSize, fontFamily, letterSpacing,
/// wordSpacing, height, `FontWeight.w100`-`w900`, `TextAlign.justify`, and
/// `TextDecoration.overline` are removed — the fixed character grid and
/// terminal-controlled font cannot express them.
class Text extends RenderObjectWidget {
  /// Creates a Text widget.
  ///
  /// The [data] argument is required and specifies the text content.
  /// The [style] parameter controls the appearance of the text.
  /// If [style] is null, the text takes the enclosing [Theme]'s
  /// [ThemeData.text] color, or white with no [Theme] above it.
  const Text(
    this.data, {
    this.style,
    this.textAlign = TextAlign.left,
    this.maxLines,
    this.softWrap = true,
    this.overflow = TextOverflow.clip,
    this.selection,
    super.key,
  }) : assert(
         maxLines == null || maxLines > 0,
         'maxLines must be null or greater than zero',
       ),
       textSpan = null;

  /// Creates text from an inline span tree.
  const Text.rich(
    TextSpan this.textSpan, {
    this.style,
    this.textAlign = TextAlign.left,
    this.maxLines,
    this.softWrap = true,
    this.overflow = TextOverflow.clip,
    this.selection,
    super.key,
  }) : assert(
         maxLines == null || maxLines > 0,
         'maxLines must be null or greater than zero',
       ),
       data = null;

  /// The text to display.
  final String? data;

  /// Rich text span to display.
  final TextSpan? textSpan;

  /// The style to use for this text, and for the spans of [textSpan] that
  /// set none.
  ///
  /// If null, the text takes the enclosing [Theme]'s [ThemeData.text]
  /// color, so it stays readable on that theme's surface, or white with no
  /// [Theme] above it. A [TextStyle] sets its own color, white unless given
  /// one, and a span's style replaces its parent's.
  final TextStyle? style;

  /// How the text should be aligned horizontally within its bounds.
  ///
  /// Defaults to [TextAlign.left].
  final TextAlign textAlign;

  /// The maximum number of lines to display.
  ///
  /// Must be null (unlimited) or greater than zero.
  final int? maxLines;

  /// Whether to break lines softly at word boundaries.
  final bool softWrap;

  /// How to handle visual overflow.
  final TextOverflow overflow;

  /// Optional text selection highlight configuration.
  final TextHighlight? selection;

  @override
  @internal
  RenderObject createRenderObject(BuildContext context) => RenderParagraph(
    text: _span(),
    style: style ?? unstyledTextStyle(context),
    alignment: textAlign,
    maxLines: maxLines,
    softWrap: softWrap,
    overflow: overflow,
    selection: selection,
  );

  @override
  @internal
  void updateRenderObject(BuildContext context, RenderParagraph renderObject) {
    // Validate maxLines first so an assertion-disabled invalid update cannot
    // mutate text/style/alignment before the render boundary rejects it.
    renderObject
      ..maxLines = maxLines
      ..text = _span()
      ..style = style ?? unstyledTextStyle(context)
      ..alignment = textAlign
      ..softWrap = softWrap
      ..overflow = overflow
      ..selection = selection;
  }

  TextSpan _span() => textSpan ?? TextSpan(text: data, style: style);
}

/// The style of text that sets none: the enclosing [Theme]'s
/// [ThemeData.text] color, or white with no [Theme] above [context].
///
/// One palette always yields the same style instance, so an update that
/// keeps the theme leaves the paragraph's layout alone.
@internal
TextStyle unstyledTextStyle(BuildContext context) {
  final theme = Theme.maybeOf(context);
  if (theme == null || theme.text == const TextStyle().color) {
    return const TextStyle();
  }
  return _unstyledTextStyles[theme] ??= TextStyle(color: theme.text);
}

final Expando<TextStyle> _unstyledTextStyles = Expando<TextStyle>(
  'unstyled text style',
);
