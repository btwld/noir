import 'dart:async';

import 'package:meta/meta.dart';

import '../core/color.dart';
import '../foundation/selected_text.dart';
import '../framework/build_context.dart';
import '../framework/focus_manager.dart';
import '../framework/widget.dart';
import '../painting/text_span.dart';
import '../painting/text_style.dart';
import 'document_view.dart';
import 'theme.dart';

/// One non-overlapping UTF-16 style range returned by a [CodeHighlighter].
@immutable
final class StyledTextRange {
  /// Creates a style range over `[start, end)`.
  const StyledTextRange({
    required this.start,
    required this.end,
    required this.style,
  });

  /// Inclusive UTF-16 start offset.
  final int start;

  /// Exclusive UTF-16 end offset.
  final int end;

  /// Style applied within this range.
  final TextStyle style;
}

/// Converts source code to non-overlapping UTF-16 style ranges.
abstract interface class CodeHighlighter {
  /// Highlights [source], optionally using a language identifier.
  FutureOr<List<StyledTextRange>> highlight(String source, {String? language});
}

/// Highlighter that intentionally leaves source text unstyled.
final class PlainTextCodeHighlighter implements CodeHighlighter {
  /// Creates the dependency-free fallback highlighter.
  const PlainTextCodeHighlighter();

  @override
  List<StyledTextRange> highlight(String source, {String? language}) =>
      const <StyledTextRange>[];
}

/// Called when a synchronous or asynchronous highlighting attempt fails.
typedef HighlightErrorCallback =
    void Function(Object error, StackTrace stackTrace);

/// Scrollable, selectable source-code viewer with async-safe highlighting.
class CodeView extends StatefulWidget {
  /// Configures source rendering, highlighting, gutter, and selection.
  const CodeView({
    required this.code,
    super.key,
    this.language,
    this.highlighter = const PlainTextCodeHighlighter(),
    this.style,
    this.wrap = false,
    this.selectable = true,
    this.showLineNumbers = true,
    this.lineNumberStyle,
    this.selectionForegroundColor,
    this.selectionBackgroundColor,
    this.focusNode,
    this.autofocus = false,
    this.onSelectionChanged,
    this.onCopy,
    this.onHighlightError,
    this.onVisibleLineChanged,
  });

  /// Source code rendered verbatim.
  final String code;

  /// Optional language identifier passed to [highlighter].
  final String? language;

  /// Range producer; concrete grammar engines live outside Noir core.
  final CodeHighlighter highlighter;

  /// Base source style.
  final TextStyle? style;

  /// Whether long source lines soft-wrap.
  final bool wrap;

  /// Whether text can be selected and explicitly copied.
  ///
  /// Turning it off ends a current selection and any drag extending it, and
  /// reports the change through `onSelectionChanged`.
  final bool selectable;

  /// Whether source line numbers are shown.
  final bool showLineNumbers;

  /// Source-line gutter style.
  final TextStyle? lineNumberStyle;

  /// Selected text foreground override.
  final Color? selectionForegroundColor;

  /// Selected text background override.
  final Color? selectionBackgroundColor;

  /// Caller-owned focus node, or null for widget ownership.
  final FocusNode? focusNode;

  /// Whether the view requests focus after mounting.
  final bool autofocus;

  /// Receives null when no non-empty selection remains.
  final void Function(SelectedText? selection)? onSelectionChanged;

  /// Receives each explicit Ctrl+C result.
  final SelectionCopyCallback? onCopy;

  /// Receives validation, synchronous, and asynchronous highlight failures.
  ///
  /// Throwing on a synchronous failure during an update rejects the update
  /// and keeps the previous code and highlighting.
  final HighlightErrorCallback? onHighlightError;

  /// Receives the first visible visual line after vertical scrolling.
  final void Function(int line)? onVisibleLineChanged;

  @override
  State<CodeView> createState() => _CodeViewState();
}

final class _CodeViewState extends State<CodeView>
    with HighlightedTextStateMixin<CodeView> {
  @override
  HighlightErrorCallback? get onHighlightError => widget.onHighlightError;

  @override
  void initState() {
    super.initState();
    refreshHighlights(widget.code, widget.highlighter, widget.language);
  }

  @override
  void didUpdateWidget(CodeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.code != oldWidget.code ||
        widget.language != oldWidget.language ||
        !identical(widget.highlighter, oldWidget.highlighter)) {
      replaceHighlights(widget.code, widget.highlighter, widget.language);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final baseStyle = widget.style ?? TextStyle(color: theme.text);
    return DocumentView(
      text: _spanFor(widget.code, baseStyle, highlightRanges),
      plainText: widget.code,
      wrap: widget.wrap,
      selectable: widget.selectable,
      showLineNumbers: widget.showLineNumbers,
      lineNumberStyle:
          widget.lineNumberStyle ?? TextStyle(color: theme.textMuted),
      selectionForegroundColor:
          widget.selectionForegroundColor ?? theme.selectedForeground,
      selectionBackgroundColor:
          widget.selectionBackgroundColor ?? theme.selectedBackground,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onSelectionChanged: widget.onSelectionChanged,
      onCopy: widget.onCopy,
      onVisibleLineChanged: widget.onVisibleLineChanged,
    );
  }
}

/// Runs a [CodeHighlighter] over a view's text and keeps the newest valid
/// result, for the views that show highlighted code.
///
/// Each [refreshHighlights] starts a new request and shows the text plain
/// until it answers. Only the newest request may change [highlightRanges]
/// or report a failure, so a slow answer for text that has since been
/// replaced, or one that arrives after the view is gone, is dropped. A
/// failure, whether the highlighter throws, its future fails, or its ranges
/// do not fit the text, leaves the text plain and is passed to
/// [onHighlightError] once. If the handler throws during [replaceHighlights],
/// the previous highlighting is restored.
@internal
mixin HighlightedTextStateMixin<T extends StatefulWidget> on State<T> {
  List<StyledTextRange> _highlightRanges = const <StyledTextRange>[];
  int _highlightGeneration = 0;

  /// The validated ranges of the newest answered request, or none.
  List<StyledTextRange> get highlightRanges => _highlightRanges;

  /// The callback the widget currently names for a failed highlight.
  HighlightErrorCallback? get onHighlightError;

  /// Asks [highlighter] for the ranges of [text] in [language].
  void refreshHighlights(
    String text,
    CodeHighlighter highlighter,
    String? language,
  ) {
    final generation = ++_highlightGeneration;
    _highlightRanges = const <StyledTextRange>[];
    FutureOr<List<StyledTextRange>> result;
    try {
      result = highlighter.highlight(text, language: language);
    } on Object catch (error, stackTrace) {
      _highlightFailed(generation, error, stackTrace);
      return;
    }
    if (result is Future<List<StyledTextRange>>) {
      result.then(
        (ranges) => _acceptHighlights(generation, text, ranges),
        onError: (Object error, StackTrace stackTrace) =>
            _highlightFailed(generation, error, stackTrace),
      );
    } else {
      _acceptHighlights(generation, text, result);
    }
  }

  /// Refreshes highlights, restoring the previous ranges and request only if
  /// [onHighlightError] throws during the refresh. If it returns, the text
  /// stays plain.
  ///
  /// A rejected request leaves no pending future, so its generation can be
  /// reused.
  void replaceHighlights(
    String text,
    CodeHighlighter highlighter,
    String? language,
  ) {
    final previousRanges = _highlightRanges;
    final previousGeneration = _highlightGeneration;
    try {
      refreshHighlights(text, highlighter, language);
    } on Object {
      _highlightRanges = previousRanges;
      _highlightGeneration = previousGeneration;
      rethrow;
    }
  }

  void _acceptHighlights(
    int generation,
    String text,
    List<StyledTextRange> ranges,
  ) {
    if (!mounted || generation != _highlightGeneration) return;
    try {
      final validated = validateStyledTextRanges(text, ranges);
      setState(() => _highlightRanges = validated);
    } on Object catch (error, stackTrace) {
      _highlightFailed(generation, error, stackTrace);
    }
  }

  void _highlightFailed(int generation, Object error, StackTrace stackTrace) {
    if (!mounted || generation != _highlightGeneration) return;
    setState(() => _highlightRanges = const <StyledTextRange>[]);
    onHighlightError?.call(error, stackTrace);
  }
}

/// Validates and snapshots highlighter output for document components.
@internal
List<StyledTextRange> validateStyledTextRanges(
  String source,
  List<StyledTextRange> ranges,
) {
  final snapshot = List<StyledTextRange>.of(ranges)
    ..sort((a, b) => a.start.compareTo(b.start));
  var previousEnd = 0;
  for (final range in snapshot) {
    if (range.start < 0 ||
        range.end <= range.start ||
        range.end > source.length ||
        range.start < previousEnd) {
      throw FormatException(
        'Invalid or overlapping highlight range '
        '[${range.start}, ${range.end}) for ${source.length} UTF-16 units.',
      );
    }
    previousEnd = range.end;
  }
  return List<StyledTextRange>.unmodifiable(snapshot);
}

InlineSpan _spanFor(
  String source,
  TextStyle baseStyle,
  List<StyledTextRange> ranges,
) {
  if (ranges.isEmpty) return TextSpan(text: source, style: baseStyle);
  final children = <InlineSpan>[];
  var cursor = 0;
  for (final range in ranges) {
    if (cursor < range.start) {
      children.add(
        TextSpan(text: source.substring(cursor, range.start), style: baseStyle),
      );
    }
    children.add(
      TextSpan(
        text: source.substring(range.start, range.end),
        style: range.style,
      ),
    );
    cursor = range.end;
  }
  if (cursor < source.length) {
    children.add(TextSpan(text: source.substring(cursor), style: baseStyle));
  }
  return TextSpan(style: baseStyle, children: children);
}
