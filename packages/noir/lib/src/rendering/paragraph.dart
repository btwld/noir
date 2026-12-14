import 'dart:math' as math;

import 'package:characters/characters.dart';
import 'package:meta/meta.dart';

import '../core/color.dart';
import '../core/grapheme_metrics.dart';
import '../core/terminal_style.dart';
import '../painting/text_highlight.dart';
import '../painting/text_layout.dart';
import '../painting/text_span.dart';
import '../painting/text_style.dart';
import '../render/geometry.dart';
import 'box.dart';
import 'object.dart';

/// RenderObject that lays out inline spans and records text paint commands.
///
/// With [TextOverflow.ellipsis], every painted line that does not show all of
/// its content ends in an ellipsis of up to three `.` cells (fewer when the
/// box is narrower than three cells):
///
/// * A line wider than the box keeps the longest run of whole graphemes that
///   leaves room for the ellipsis, followed directly by the ellipsis. A wide
///   grapheme that would straddle that cut is dropped whole, leaving a blank
///   cell rather than half a glyph.
/// * When [maxLines] or the box height hides later lines, the last visible
///   line ends with the ellipsis right after its text, cut as above if the
///   text and the ellipsis do not both fit.
///
/// An ellipsized line always shows its start, and the kept text plus the
/// ellipsis is aligned as one line. Lines that fit, above the last visible
/// one, paint exactly as with [TextOverflow.clip]. The ellipsis takes the
/// style of the last grapheme kept before it, or of the first grapheme cut
/// when none is kept, falling back to the root text style on an empty line.
class RenderParagraph extends RenderBox {
  /// Creates a render paragraph.
  RenderParagraph({
    required InlineSpan text,
    TextStyle style = const TextStyle(),
    TextAlign alignment = TextAlign.left,
    int? maxLines,
    bool softWrap = true,
    TextOverflow overflow = TextOverflow.clip,
    TextHighlight? selection,
  }) : _text = snapshotInlineSpan(text),
       _style = style,
       _alignment = alignment,
       _maxLines = _validatedMaxLines(maxLines),
       _softWrap = softWrap,
       _overflow = overflow,
       _selection = _validatedSelection(selection);

  InlineSpan _text;
  TextStyle _style;
  TextAlign _alignment;
  int? _maxLines;
  bool _softWrap;
  TextOverflow _overflow;
  TextHighlight? _selection;
  TextLayout? _layout;
  BoxConstraints? _lastLayoutConstraints;

  /// The inline span tree to render.
  InlineSpan get text => _text;
  set text(InlineSpan value) {
    _text = snapshotInlineSpan(value);
    _markTextLayoutDirty();
  }

  /// Root style used by unstyled spans.
  TextStyle get style => _style;
  set style(TextStyle value) {
    if (identical(_style, value)) {
      return;
    }
    _style = value;
    _markTextLayoutDirty();
  }

  /// How the text should be aligned within its bounds.
  TextAlign get alignment => _alignment;
  set alignment(TextAlign value) {
    if (_alignment == value) {
      return;
    }
    _alignment = value;
    markNeedsPaint();
  }

  /// Maximum laid-out line count, or `null` for no line-count limit.
  ///
  /// Must be null (unlimited) or a positive integer. Zero and negatives are
  /// programmer errors and throw [ArgumentError] before storage.
  int? get maxLines => _maxLines;

  /// Updates the maxLines value.
  set maxLines(int? value) {
    final validated = _validatedMaxLines(value);
    if (_maxLines == validated) {
      return;
    }
    _maxLines = validated;
    markNeedsLayout();
  }

  /// Whether text layout may wrap at the available width.
  bool get softWrap => _softWrap;

  /// Updates the softWrap value.
  set softWrap(bool value) {
    if (_softWrap == value) {
      return;
    }
    _softWrap = value;
    _markTextLayoutDirty();
  }

  /// Paint policy applied when laid-out text exceeds its visible bounds.
  TextOverflow get overflow => _overflow;

  /// Updates the overflow value.
  set overflow(TextOverflow value) {
    if (_overflow == value) {
      return;
    }
    _overflow = value;
    markNeedsPaint();
  }

  /// Optional source-string span highlight recorded with text paint.
  TextHighlight? get selection => _selection;

  /// Updates the selection value.
  ///
  /// A null highlight clears the span. A reversed or negative range throws
  /// [ArgumentError] before the previous highlight is replaced.
  set selection(TextHighlight? value) {
    final validated = _validatedSelection(value);
    if (_selection == validated) {
      return;
    }
    _selection = validated;
    markNeedsPaint();
  }

  /// Last computed text layout.
  @visibleForTesting
  TextLayout? get debugTextLayout => _layout;

  @override
  void performBoxLayout(BoxConstraints constraints) {
    final layout = _ensureTextLayout(constraints);
    final intrinsicWidth = layout.maxLineWidth;
    final intrinsicHeight = math.min(layout.lineCount, _maxLinesLimit(layout));
    size = Size(
      constraints.constrainWidth(intrinsicWidth),
      constraints.constrainHeight(intrinsicHeight),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.width <= 0 || size.height <= 0) return;

    final layout = _layout;
    if (layout == null) return;

    final absoluteX = offset.dx + x;
    final absoluteY = offset.dy + y;
    final availableWidth = size.width;
    final maxLinesLimit = _maxLinesLimit(layout);
    final linesToRender = math.min(size.height, maxLinesLimit);
    if (linesToRender <= 0) {
      return;
    }

    final paintedLines = math.min(linesToRender, layout.lines.length);
    final ellipsize = _overflow == TextOverflow.ellipsis;
    final linesHidden = layout.lines.length > paintedLines;
    for (var lineIndex = 0; lineIndex < paintedLines; lineIndex++) {
      final line = layout.lines[lineIndex];
      final lineY = absoluteY + lineIndex;
      if (ellipsize &&
          (line.width > availableWidth ||
              (linesHidden && lineIndex == paintedLines - 1))) {
        _paintEllipsizedLine(
          context,
          layout,
          lineIndex,
          Offset(absoluteX, lineY),
          availableWidth,
        );
        continue;
      }
      final shift = _lineShift(line.width, availableWidth);
      final textX = math.max(0, shift);
      final sourceLeft = math.max(0, -shift);
      final sourceWidth = math.min(
        line.width - sourceLeft,
        availableWidth - textX,
      );
      if (sourceWidth <= 0) {
        continue;
      }
      context.canvas.drawTextLayout(
        layout,
        Offset(absoluteX + textX, lineY),
        sourceRect: Rect.fromLTWH(sourceLeft, lineIndex, sourceWidth, 1),
        selection: _selection,
      );
    }
  }

  @override
  void detach() {
    _layout = null;
    _lastLayoutConstraints = null;
    super.detach();
  }

  @override
  String toString() =>
      'RenderParagraph(text: "${_plainText()}", style: $_style, '
      'alignment: $_alignment, size: $size)';

  void _markTextLayoutDirty() {
    _layout = null;
    _lastLayoutConstraints = null;
    markNeedsLayout();
  }

  TextLayout _ensureTextLayout(BoxConstraints constraints) {
    final layoutConstraints = _layoutConstraints(constraints);
    final current = _layout;
    if (current != null && _lastLayoutConstraints == layoutConstraints) {
      return current;
    }
    final next = const TextLayoutEngine().layout(
      _text,
      layoutConstraints,
      style: _style,
    );
    _layout = next;
    _lastLayoutConstraints = layoutConstraints;
    return next;
  }

  BoxConstraints _layoutConstraints(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: _softWrap ? constraints.maxWidth : null);

  int _maxLinesLimit(TextLayout layout) => _maxLines ?? layout.lineCount;

  int _lineShift(int lineWidth, int availableWidth) {
    final slack = availableWidth - lineWidth;
    return switch (_alignment) {
      TextAlign.left => 0,
      TextAlign.center => (slack / 2).round(),
      TextAlign.right => slack,
    };
  }

  String _plainText() {
    final buffer = StringBuffer();
    _text.computePlainText(buffer);
    return buffer.toString();
  }

  /// Paints line [lineIndex] as its kept text followed by the ellipsis.
  ///
  /// [lineOrigin] is the box's left edge on this line. The kept text is the
  /// longest prefix of whole graphemes that leaves room for the ellipsis, or
  /// the whole line when the line and the ellipsis both fit.
  void _paintEllipsizedLine(
    PaintingContext context,
    TextLayout layout,
    int lineIndex,
    Offset lineOrigin,
    int availableWidth,
  ) {
    final line = layout.lines[lineIndex];
    final ellipsisCells = math.min(_ellipsisCellCount, availableWidth);
    final budget = line.width + ellipsisCells <= availableWidth
        ? line.width
        : availableWidth - ellipsisCells;

    var keptCells = 0;
    TextStyle? keptStyle;
    TextStyle? cutStyle;
    measure:
    for (final run in line.runs) {
      for (final cluster in run.text.characters) {
        final width = terminalCellWidth(cluster);
        if (keptCells + width > budget) {
          cutStyle = run.style;
          break measure;
        }
        keptCells += width;
        keptStyle = run.style;
      }
    }

    final shift = _lineShift(keptCells + ellipsisCells, availableWidth);
    if (keptCells > 0) {
      context.canvas.drawTextLayout(
        layout,
        Offset(lineOrigin.dx + shift, lineOrigin.dy),
        sourceRect: Rect.fromLTWH(0, lineIndex, keptCells, 1),
        selection: _selection,
      );
    }
    _paintEllipsis(
      context,
      Offset(lineOrigin.dx + shift + keptCells, lineOrigin.dy),
      ellipsisCells,
      keptStyle ?? cutStyle ?? layout.style,
    );
  }

  /// Records [cells] one-cell dots starting at [origin] in [style].
  void _paintEllipsis(
    PaintingContext context,
    Offset origin,
    int cells,
    TextStyle style,
  ) {
    final background = style.backgroundColor ?? Color.transparent;
    final attributes = style.computedAttributes;
    for (var cell = 0; cell < cells; cell++) {
      context.canvas.setCell(
        Offset(origin.dx + cell, origin.dy),
        _ellipsisDot,
        style.color,
        background,
        attributes,
      );
    }
  }
}

/// The ellipsis glyph; each dot occupies exactly one terminal cell.
const String _ellipsisDot = '.';

/// Cells in a full ellipsis; narrower boxes show only as many dots as fit.
const int _ellipsisCellCount = 3;

/// Validates a highlight span for all modes. Null clears the span.
TextHighlight? _validatedSelection(TextHighlight? value) {
  if (value == null || (value.start >= 0 && value.end >= value.start)) {
    return value;
  }
  throw ArgumentError.value(
    value,
    'selection',
    'start must be non-negative and end must be at least start',
  );
}

/// Validates the public positive-or-null [maxLines] contract for all modes.
int? _validatedMaxLines(int? value) {
  if (value != null && value <= 0) {
    throw ArgumentError.value(
      value,
      'maxLines',
      'must be null or greater than zero',
    );
  }
  return value;
}
