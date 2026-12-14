// ignore_for_file: avoid_setters_without_getters
import 'dart:math' as math;

import 'package:characters/characters.dart';

import '../core/color.dart';
import '../core/grapheme_metrics.dart';
import '../core/input.dart';
import '../core/mouse_cursor.dart';
import '../core/terminal_style.dart';
import '../framework/actions.dart';
import '../framework/build_context.dart';
import '../framework/focus_manager.dart';
import '../framework/intents.dart';
import '../framework/shortcuts.dart';
import '../framework/widget.dart';
import '../render/geometry.dart';
import '../rendering/box.dart';
import '../rendering/object.dart';
import 'focus.dart';
import 'focus_node_owner_mixin.dart';
import 'icons.dart';
import 'pointer_listener.dart';
import 'theme.dart';
import 'viewport.dart';

/// A single option in a [Select] list.
class SelectOption<T> {
  /// Stores the rendered [name], optional [description], and callback [value].
  const SelectOption({required this.name, this.description, this.value});

  /// The label rendered for this option.
  final String name;

  /// Optional secondary description rendered after the name.
  final String? description;

  /// The value associated with this option, returned via callbacks.
  final T? value;
}

/// Signature for callbacks invoked when the highlighted option changes.
typedef SelectChanged<T> = void Function(int index, SelectOption<T> option);

/// Signature for callbacks invoked when the user confirms a selection.
typedef SelectConfirmed<T> = void Function(int index, SelectOption<T> option);

/// A scrollable list-of-options selector, parity with OpenTUI-React `<select>`.
///
/// Behavior:
/// - Arrow keys / `j`/`k` move the highlight by one item and fire [onChanged].
/// - PageUp/Down move the highlight by the viewport row count (read from the
///   laid-out [RenderSelect], not a constructor-time constant).
/// - Home/End jump to bounds.
/// - Enter (or single mouse click on a row) confirms and fires [onSelect].
/// - When the list is taller than [height], the visible window auto-scrolls
///   via a shared [ViewportController] to keep the highlight in view.
class Select<T> extends StatefulWidget {
  /// Configures a focusable selector with a non-negative visible [height].
  const Select({
    required this.options,
    super.key,
    this.selectedIndex = 0,
    this.height = 8,
    this.showScrollIndicator = false,
    this.color,
    this.backgroundColor,
    this.selectedBackgroundColor,
    this.selectedTextColor,
    this.descriptionColor,
    this.focusNode,
    this.autofocus = false,
    this.onChanged,
    this.onSelect,
  }) : assert(height >= 0);

  /// Options displayed in the list.
  final List<SelectOption<T>> options;

  /// Index of the initially highlighted option.
  final int selectedIndex;

  /// Maximum number of visible option rows.
  final int height;

  /// Whether to render scroll-direction arrows in the last column when the
  /// list overflows.
  ///
  /// The up arrow sits on the first visible row and the down arrow on the
  /// last. A one-row window shows the down arrow while options follow and
  /// the up arrow otherwise. A one-column list keeps its option text and
  /// paints no arrow.
  final bool showScrollIndicator;

  /// Foreground color of unselected option text. Falls back to
  /// [ThemeData.text].
  final Color? color;

  /// Fill color behind the entire list. Falls back to [ThemeData.surface]
  /// under a [Theme]; with neither, the list paints no fill. Pass
  /// [Color.transparent] for an explicitly unfilled list inside a themed
  /// subtree.
  final Color? backgroundColor;

  /// Fill color behind the highlighted row while the list has focus. Falls
  /// back to [ThemeData.selectedBackground]. An unfocused [Select] mutes its
  /// highlight to [ThemeData.surfaceVariant], so with several selectors on
  /// screen the accent fill marks the one that owns the keyboard. The
  /// highlighted row is also bold, so it reads without color.
  final Color? selectedBackgroundColor;

  /// Foreground color of text on the highlighted row. Falls back to
  /// [ThemeData.selectedForeground].
  final Color? selectedTextColor;

  /// Color of the secondary description text on unhighlighted rows. Falls
  /// back to [ThemeData.textMuted].
  final Color? descriptionColor;

  /// Focus node controlling this widget's focus. One is created if null.
  final FocusNode? focusNode;

  /// Whether this widget requests focus when first mounted.
  final bool autofocus;

  /// Called when the highlighted option changes.
  final SelectChanged<T>? onChanged;

  /// Called when the user confirms the currently highlighted option.
  final SelectConfirmed<T>? onSelect;

  @override
  State<Select<T>> createState() => _SelectState<T>();
}

class _SelectLayoutMetrics {
  int? _lastCompletedRows;
  int? scrollOffset;

  int? get lastCompletedRows => _lastCompletedRows;

  // A verb expresses one-way publication more clearly than a writable API.
  // ignore: use_setters_to_change_properties
  void publish(int rows, int offset) {
    _lastCompletedRows = rows;
    scrollOffset = offset;
  }
}

class _SelectState<T> extends State<Select<T>>
    with FocusNodeOwnerStateMixin<Select<T>> {
  late int _highlighted;
  bool _focused = false;
  late final ViewportController _viewport;
  final _SelectLayoutMetrics _layoutMetrics = _SelectLayoutMetrics();

  @override
  FocusNode? get widgetFocusNode => widget.focusNode;

  @override
  void initState() {
    super.initState();
    _highlighted = widget.selectedIndex.clamp(0, _maxIndex);
    _viewport = ViewportController(
      contentExtent: widget.options.length,
      viewportExtent: widget.height,
    );
    _viewport.ensureVisible(_highlighted, _highlighted + 1);
  }

  @override
  void didUpdateWidget(Select<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    syncFocusNode(oldWidget.focusNode);
    _viewport.contentExtent = widget.options.length;
    // Don't fight ourselves: if the host hasn't laid us out yet, default to
    // the constructor hint. The render object reports the actual viewport
    // size after first paint via _refreshViewportFromLayout().
    if (_viewport.viewportExtent == 0) {
      _viewport.viewportExtent = widget.height;
    }
    if (widget.selectedIndex != oldWidget.selectedIndex) {
      _highlighted = widget.selectedIndex.clamp(0, _maxIndex);
    } else {
      _highlighted = _highlighted.clamp(0, _maxIndex);
    }
    _viewport.ensureVisible(_highlighted, _highlighted + 1);
  }

  int get _maxIndex => widget.options.isEmpty ? 0 : widget.options.length - 1;

  /// Read the painted option row count from the [RenderSelect] after layout.
  /// Tight root constraints may make the render box taller than the logical
  /// option viewport, so cap the page size at [widget.height].
  int _refreshViewportFromLayout() {
    final rows = _paintedViewportRows();
    _viewport.viewportExtent = rows;
    _viewport.jumpTo(_layoutMetrics.scrollOffset ?? _viewport.scrollOffset);
    return rows;
  }

  int _paintedViewportRows() {
    final published = _layoutMetrics.lastCompletedRows;
    if (published != null) {
      return math.max(0, math.min(published, widget.height));
    }
    return math.max(0, widget.height);
  }

  void _move(int delta) {
    _setHighlighted(_highlighted + delta);
  }

  void _setHighlighted(int index) {
    if (widget.options.isEmpty) return;
    final next = index.clamp(0, _maxIndex);
    if (next == _highlighted) return;
    _refreshViewportFromLayout();
    setState(() {
      _highlighted = next;
      _viewport.ensureVisible(_highlighted, _highlighted + 1);
    });
    widget.onChanged?.call(_highlighted, widget.options[_highlighted]);
  }

  void _pageBy(int pages) {
    if (widget.options.isEmpty) return;
    final rows = _refreshViewportFromLayout();
    if (rows == 0) return;
    _setHighlighted(_highlighted + pages * rows);
  }

  void _confirm() {
    if (widget.options.isEmpty) return;
    widget.onSelect?.call(_highlighted, widget.options[_highlighted]);
  }

  void _handleFocusChange(bool hasFocus) {
    if (_focused == hasFocus) return;
    setState(() => _focused = hasFocus);
  }

  Map<Type, Action<Intent>> get _actions => {
    MoveSelectionUpIntent: CallbackAction<MoveSelectionUpIntent>((
      intent,
      context,
    ) {
      _move(-1);
      return KeyEventResult.handled;
    }),
    MoveSelectionDownIntent: CallbackAction<MoveSelectionDownIntent>((
      intent,
      context,
    ) {
      _move(1);
      return KeyEventResult.handled;
    }),
    MoveSelectionPageUpIntent: CallbackAction<MoveSelectionPageUpIntent>((
      intent,
      context,
    ) {
      _pageBy(-1);
      return KeyEventResult.handled;
    }),
    MoveSelectionPageDownIntent: CallbackAction<MoveSelectionPageDownIntent>((
      intent,
      context,
    ) {
      _pageBy(1);
      return KeyEventResult.handled;
    }),
    MoveSelectionFirstIntent: CallbackAction<MoveSelectionFirstIntent>((
      intent,
      context,
    ) {
      _setHighlighted(0);
      return KeyEventResult.handled;
    }),
    MoveSelectionLastIntent: CallbackAction<MoveSelectionLastIntent>((
      intent,
      context,
    ) {
      _setHighlighted(_maxIndex);
      return KeyEventResult.handled;
    }),
    ActivateIntent: CallbackAction<ActivateIntent>((intent, context) {
      _confirm();
      return KeyEventResult.handled;
    }),
  };

  Map<ShortcutActivator, Intent> get _shortcuts => const {
    SingleActivator(LogicalKeyboardKey.arrowUp): MoveSelectionUpIntent(),
    CharacterActivator('k'): MoveSelectionUpIntent(),
    SingleActivator(LogicalKeyboardKey.arrowDown): MoveSelectionDownIntent(),
    CharacterActivator('j'): MoveSelectionDownIntent(),
    SingleActivator(LogicalKeyboardKey.pageUp): MoveSelectionPageUpIntent(),
    SingleActivator(LogicalKeyboardKey.pageDown): MoveSelectionPageDownIntent(),
    SingleActivator(LogicalKeyboardKey.home): MoveSelectionFirstIntent(),
    SingleActivator(LogicalKeyboardKey.end): MoveSelectionLastIntent(),
    SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
  };

  void _handlePointerDown(MouseEvent event) {
    if (event.button != MouseButton.left) return;
    if (!focusNode.hasFocus) {
      focusNode.requestFocus();
    }
    final localY = event.localPosition.dy;
    final rows = _paintedViewportRows();
    if (localY < 0 || localY >= rows) return;
    final index =
        (_layoutMetrics.scrollOffset ?? _viewport.scrollOffset) + localY;
    if (index < 0 || index > _maxIndex) return;
    _setHighlighted(index);
    _confirm();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.maybeOf(context);
    final palette = theme ?? ThemeData.dark;
    return Shortcuts(
      shortcuts: _shortcuts,
      child: Actions(
        actions: _actions,
        child: Focus(
          focusNode: focusNode,
          autofocus: widget.autofocus,
          onFocusChange: _handleFocusChange,
          child: PointerListener(
            onPointerDown: _handlePointerDown,
            child: _SelectLeaf<T>(
              options: widget.options,
              highlighted: _highlighted,
              scrollOffset: _viewport.scrollOffset,
              height: widget.height,
              showScrollIndicator: widget.showScrollIndicator,
              color: widget.color ?? palette.text,
              // `theme?.surface`, not `palette.surface`: with no ancestor
              // Theme the list must keep painting no fill at all, which no
              // color can express.
              backgroundColor: widget.backgroundColor ?? theme?.surface,
              selectedBackgroundColor: _focused
                  ? widget.selectedBackgroundColor ?? palette.selectedBackground
                  : palette.surfaceVariant,
              selectedTextColor:
                  widget.selectedTextColor ?? palette.selectedForeground,
              descriptionColor: widget.descriptionColor ?? palette.textMuted,
              layoutMetrics: _layoutMetrics,
            ),
          ),
        ),
      ),
    );
  }
}

class _SelectLeaf<T> extends RenderObjectWidget {
  const _SelectLeaf({
    required this.options,
    required this.highlighted,
    required this.scrollOffset,
    required this.height,
    required this.showScrollIndicator,
    required this.color,
    required this.backgroundColor,
    required this.selectedBackgroundColor,
    required this.selectedTextColor,
    required this.descriptionColor,
    required this.layoutMetrics,
  });

  final List<SelectOption<T>> options;
  final int highlighted;
  final int scrollOffset;
  final int height;
  final bool showScrollIndicator;
  final Color color;
  final Color? backgroundColor;
  final Color selectedBackgroundColor;
  final Color selectedTextColor;
  final Color descriptionColor;
  final _SelectLayoutMetrics layoutMetrics;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderSelect<T>._forWidget(
        layoutMetrics: layoutMetrics,
        options: options,
        highlighted: highlighted,
        scrollOffset: scrollOffset,
        visibleRows: height,
        showScrollIndicator: showScrollIndicator,
        color: color,
        backgroundColor: backgroundColor,
        selectedBackgroundColor: selectedBackgroundColor,
        selectedTextColor: selectedTextColor,
        descriptionColor: descriptionColor,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderSelect<T> renderObject,
  ) {
    renderObject
      ..options = options
      ..highlighted = highlighted
      ..scrollOffset = scrollOffset
      ..visibleRows = height
      ..showScrollIndicator = showScrollIndicator
      ..color = color
      ..backgroundColor = backgroundColor
      ..selectedBackgroundColor = selectedBackgroundColor
      ..selectedTextColor = selectedTextColor
      ..descriptionColor = descriptionColor;
  }
}

/// RenderBox that paints a [Select] list. Validates visible rows during
/// construction and passively publishes the completed option-row count so
/// widget state can read it after layout; list painting never reads it.
class RenderSelect<T> extends RenderBox
    implements HitTestTarget, MouseCursorTarget {
  /// Validates a non-negative [visibleRows] and snapshots list styling.
  RenderSelect({
    required List<SelectOption<T>> options,
    required int highlighted,
    required int scrollOffset,
    required int visibleRows,
    required bool showScrollIndicator,
    required Color color,
    required Color? backgroundColor,
    required Color selectedBackgroundColor,
    required Color selectedTextColor,
    required Color descriptionColor,
  }) : this._forWidget(
         layoutMetrics: null,
         options: options,
         highlighted: highlighted,
         scrollOffset: scrollOffset,
         visibleRows: visibleRows,
         showScrollIndicator: showScrollIndicator,
         color: color,
         backgroundColor: backgroundColor,
         selectedBackgroundColor: selectedBackgroundColor,
         selectedTextColor: selectedTextColor,
         descriptionColor: descriptionColor,
       );

  RenderSelect._forWidget({
    required _SelectLayoutMetrics? layoutMetrics,
    required List<SelectOption<T>> options,
    required int highlighted,
    required int scrollOffset,
    required int visibleRows,
    required bool showScrollIndicator,
    required Color color,
    required Color? backgroundColor,
    required Color selectedBackgroundColor,
    required Color selectedTextColor,
    required Color descriptionColor,
  }) : _layoutMetrics = layoutMetrics,
       _options = List<SelectOption<T>>.unmodifiable(options),
       _optionsSource = options,
       _highlighted = highlighted,
       _scrollOffset = scrollOffset,
       _visibleRows = visibleRows,
       _showScrollIndicator = showScrollIndicator,
       _color = color,
       _backgroundColor = backgroundColor,
       _selectedBackgroundColor = selectedBackgroundColor,
       _selectedTextColor = selectedTextColor,
       _descriptionColor = descriptionColor {
    requireNonNegativeExtent(_visibleRows, 'visibleRows');
  }

  final _SelectLayoutMetrics? _layoutMetrics;
  List<SelectOption<T>> _options;
  // Identity-only bookkeeping. Layout and paint read the owned snapshot above.
  List<SelectOption<T>> _optionsSource;
  int _highlighted;
  int _scrollOffset;
  int _effectiveScrollOffset = 0;
  bool _hasCompletedLayout = false;
  int _visibleRows;
  bool _showScrollIndicator;
  Color _color;
  Color? _backgroundColor;
  Color _selectedBackgroundColor;
  Color _selectedTextColor;
  Color _descriptionColor;

  set options(List<SelectOption<T>> v) {
    if (identical(_optionsSource, v) && _sameOptionEntries(v)) return;
    final snapshot = List<SelectOption<T>>.unmodifiable(v);
    _optionsSource = v;
    _options = snapshot;
    markNeedsLayout();
  }

  bool _sameOptionEntries(List<SelectOption<T>> options) {
    if (_options.length != options.length) return false;
    for (var index = 0; index < options.length; index++) {
      if (!identical(_options[index], options[index])) return false;
    }
    return true;
  }

  set highlighted(int v) {
    if (_highlighted == v) return;
    _highlighted = v;
    _syncEffectiveViewport();
    markNeedsPaint();
  }

  set scrollOffset(int v) {
    if (_scrollOffset == v) return;
    _scrollOffset = v;
    _syncEffectiveViewport();
    markNeedsPaint();
  }

  set visibleRows(int v) {
    requireNonNegativeExtent(v, 'visibleRows');
    if (_visibleRows == v) return;
    _visibleRows = v;
    markNeedsLayout();
  }

  set showScrollIndicator(bool v) {
    if (_showScrollIndicator == v) return;
    _showScrollIndicator = v;
    markNeedsLayout();
  }

  set color(Color v) {
    if (_color == v) return;
    _color = v;
    markNeedsPaint();
  }

  set backgroundColor(Color? v) {
    if (_backgroundColor == v) return;
    _backgroundColor = v;
    markNeedsPaint();
  }

  set selectedBackgroundColor(Color v) {
    if (_selectedBackgroundColor == v) return;
    _selectedBackgroundColor = v;
    markNeedsPaint();
  }

  set selectedTextColor(Color v) {
    if (_selectedTextColor == v) return;
    _selectedTextColor = v;
    markNeedsPaint();
  }

  set descriptionColor(Color v) {
    if (_descriptionColor == v) return;
    _descriptionColor = v;
    markNeedsPaint();
  }

  @override
  void performBoxLayout(BoxConstraints constraints) {
    var desiredWidth = 0;
    for (final opt in _options) {
      final nameW = terminalStringWidth(opt.name);
      final descW = opt.description != null
          ? terminalStringWidth(opt.description!) + 1
          : 0;
      final segLen = nameW + descW;
      if (segLen > desiredWidth) desiredWidth = segLen;
    }
    final h = constraints.constrainHeight(_visibleRows);
    final paintedRows = math.min(h, _visibleRows);
    if (_showsScrollIndicator(paintedRows)) desiredWidth += 1;
    final w = constraints.constrainWidth(
      desiredWidth == 0 ? constraints.minWidth : desiredWidth,
    );
    size = Size(w, h);
    _hasCompletedLayout = true;
    _syncEffectiveViewport();
  }

  void _syncEffectiveViewport() {
    // Selection and offset remain paint-only changes. Refresh their shared
    // window against the last layout without waiting for another layout pass.
    if (!_hasCompletedLayout) return;
    final paintedRows = math.min(height, _visibleRows);
    var effectiveOffset = _scrollOffset
        .clamp(0, math.max(0, _options.length - paintedRows))
        .toInt();
    if (_layoutMetrics != null &&
        paintedRows > 0 &&
        _highlighted >= 0 &&
        _highlighted < _options.length) {
      if (_highlighted < effectiveOffset) {
        effectiveOffset = _highlighted;
      } else if (_highlighted >= effectiveOffset + paintedRows) {
        effectiveOffset = _highlighted - paintedRows + 1;
      }
    }
    _effectiveScrollOffset = effectiveOffset;
    _layoutMetrics?.publish(paintedRows, effectiveOffset);
  }

  @override
  bool hitTestSelf(Offset position) => _layoutMetrics != null;

  @override
  MouseCursor? mouseCursorAt(Offset position) {
    // Standalone low-level render boxes have no widget activation handler.
    if (_layoutMetrics == null) return null;
    final row = position.dy;
    final index = _effectiveScrollOffset + row;
    return row >= 0 &&
            row < math.min(height, _visibleRows) &&
            index >= 0 &&
            index < _options.length
        ? MouseCursor.pointer
        : MouseCursor.basic;
  }

  @override
  void handleEvent(MouseEvent event, HitTestEntry entry) {
    // Select's ancestor PointerListener owns focus and activation callbacks.
  }

  bool _showsScrollIndicator(int paintedRows) =>
      _showScrollIndicator && paintedRows > 0 && _options.length > paintedRows;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (width <= 0 || height <= 0) {
      return;
    }
    final originX = offset.dx + x;
    final originY = offset.dy + y;
    final canvas = context.canvas;

    final rowBg = _backgroundColor ?? Color.transparent;
    if (_backgroundColor != null) {
      canvas.fillRect(
        Rect.fromLTWH(originX, originY, width, height),
        _backgroundColor!,
      );
    }

    // Rows layout actually granted, which is what `_SelectState` scrolls
    // against: the height hint is an upper bound, and a tight parent can hand
    // back fewer rows. Painting and the arrows must describe the same window,
    // otherwise a constrained list scrolls with no indication that it did.
    final paintedRows = math.min(height, _visibleRows);
    // A one-column box has no cell to spare: the option text is the content
    // and the arrow only annotates it, so the gutter yields.
    final showsScrollIndicator =
        _showsScrollIndicator(paintedRows) && width > 1;
    final usableWidth = showsScrollIndicator ? width - 1 : width;
    for (var row = 0; row < paintedRows; row++) {
      final index = _effectiveScrollOffset + row;
      if (index >= _options.length) break;
      final opt = _options[index];
      final isHighlighted = index == _highlighted;
      final fg = isHighlighted ? _selectedTextColor : _color;
      final bg = isHighlighted ? _selectedBackgroundColor : rowBg;
      // Bold as well as the fill, so the highlight reads without color.
      final attributes = isHighlighted ? Attr.bold : 0;

      if (isHighlighted) {
        canvas.fillRect(
          Rect.fromLTWH(originX, originY + row, usableWidth, 1),
          _selectedBackgroundColor,
        );
      }

      // Advance by grapheme clusters so a wide glyph occupies more than one
      // cell. drawText encodes the whole cluster; setCell keeps only its
      // first scalar, which truncates a ZWJ sequence.
      var col = 0;
      for (final cluster in opt.name.characters) {
        final cw = terminalCellWidth(cluster);
        if (col + cw > usableWidth) break;
        canvas.drawText(
          cluster,
          Offset(originX + col, originY + row),
          fg,
          background: bg,
          attributes: attributes,
        );
        col += cw;
      }

      if (opt.description != null && col < usableWidth) {
        canvas.setCell(
          Offset(originX + col, originY + row),
          ' ',
          fg,
          bg,
          attributes,
        );
        col++;
        final descColor = isHighlighted
            ? _selectedTextColor
            : _descriptionColor;
        for (final cluster in opt.description!.characters) {
          final cw = terminalCellWidth(cluster);
          if (col + cw > usableWidth) break;
          canvas.drawText(
            cluster,
            Offset(originX + col, originY + row),
            descColor,
            background: bg,
            attributes: attributes,
          );
          col += cw;
        }
      }
    }

    // Scroll indicator (always last column when enabled and overflow). A box
    // taller than a zero-row hint paints no options at all, so there is no
    // window for an arrow to describe and no row of ours to put one on.
    //
    // The arrows are ambiguous-width and the blank is narrow, so this gutter
    // mixes Icons width groups. That is deliberate: it costs a cell only under
    // ambiguous-doubling, where every box-drawing border around this Select has
    // already shifted, and DataTable's sort carets must keep matching these
    // (data_table.dart). Narrow carets here would buy alignment inside chrome
    // that is broken anyway, at the price of three widgets changing shape.
    if (showsScrollIndicator) {
      final indCol = originX + width - 1;
      final lastRow = paintedRows - 1;
      final hasAbove = _effectiveScrollOffset > 0;
      final hasBelow = _effectiveScrollOffset + paintedRows < _options.length;
      // Each gutter cell is written once. A one-row window has a single cell
      // for both arrows, and the bottom row wins, as in ListView.
      for (final row in {0, lastRow}) {
        final glyph = row == lastRow && hasBelow
            ? Icons.triangleDown
            : row == 0 && hasAbove
            ? Icons.triangleUp
            : ' ';
        canvas.setCell(Offset(indCol, originY + row), glyph, _color, rowBg, 0);
      }
    }
  }
}
