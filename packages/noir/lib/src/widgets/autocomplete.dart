// The option builder keeps `highlighted` positional beside the option it
// describes, matching ListViewItemBuilder.
// ignore_for_file: avoid_positional_boolean_parameters

import 'dart:async';
import 'dart:math' as math;

import '../core/color.dart';
import '../core/input.dart';
import '../foundation/listenable.dart';
import '../foundation/text_editing_controller.dart';
import '../framework/actions.dart';
import '../framework/build_context.dart';
import '../framework/focus_manager.dart';
import '../framework/intents.dart';
import '../framework/shortcuts.dart';
import '../framework/widget.dart';
import '../render/geometry.dart';
import '../rendering/flex.dart';
import 'container.dart';
import 'focus_node_owner_mixin.dart';
import 'layout_builder.dart';
import 'list_view.dart';
import 'overlay.dart' show WidgetBuilder;
import 'row_column.dart';
import 'sized_box.dart';
import 'text.dart';
import 'text_input.dart';
import 'theme.dart';

/// Presentation supplied to a controlled [Autocomplete].
enum AutocompleteStatus {
  /// Only the text field is visible.
  idle,

  /// An attached loading surface is visible.
  loading,

  /// The supplied non-empty option list is visible and selectable.
  ready,

  /// An attached empty-result surface is visible.
  empty,

  /// An attached failure surface is visible.
  error,
}

/// Builds one option in an [Autocomplete] suggestion list.
///
/// [highlighted] reports the active row. Long content should use a bounded
/// widget such as `Text(maxLines: 1, overflow: TextOverflow.ellipsis)`.
typedef AutocompleteOptionBuilder<T> =
    Widget Function(BuildContext context, T option, bool highlighted);

/// A controlled text field with an attached suggestion presentation.
///
/// The caller owns [controller], [options], and [status]. This widget owns only
/// terminal interaction and presentation: it never fetches, filters,
/// debounces, or suppresses stale asynchronous results.
///
/// Tab follows ordinary focus traversal from the field into a ready option
/// list. List navigation moves the highlight; Enter in either the field or
/// list and a primary click select through [onSelected]. Escape invokes
/// [onDismiss] only while a presentation is visible. Selection and dismissal
/// restore field focus when that node remains live and requestable.
///
/// Omitted focus nodes are created and disposed by this widget. Supplied nodes
/// and the required text controller are borrowed and never disposed.
class Autocomplete<T> extends StatefulWidget {
  /// Creates a controlled autocomplete field and attached presentation.
  const Autocomplete({
    required this.controller,
    required this.options,
    required this.status,
    required this.optionBuilder,
    required this.onChanged,
    required this.onSelected,
    required this.onDismiss,
    super.key,
    this.focusNode,
    this.optionsFocusNode,
    this.placeholder,
    this.autofocus = false,
    this.maxOptionsHeight = 5,
    this.showScrollIndicator = false,
    this.loadingBuilder,
    this.emptyBuilder,
    this.errorBuilder,
    this.inputBackgroundColor,
    this.optionsBackgroundColor,
    this.selectedBackgroundColor,
  }) : assert(maxOptionsHeight >= 1),
       assert(
         focusNode == null ||
             optionsFocusNode == null ||
             !identical(focusNode, optionsFocusNode),
         'Autocomplete field and options must use different FocusNodes.',
       );

  /// Borrowed owner of the field's text and selection.
  final TextEditingController controller;

  /// Controlled options displayed when [status] is [AutocompleteStatus.ready].
  final List<T> options;

  /// Controlled presentation shown below the field.
  final AutocompleteStatus status;

  /// Builds one visible option row.
  final AutocompleteOptionBuilder<T> optionBuilder;

  /// Receives every edit made by the internal text field.
  final ValueChanged<String> onChanged;

  /// Receives the option chosen by Enter or a primary click.
  final ValueChanged<T> onSelected;

  /// Must update controlled state to hide the presentation after Escape.
  final VoidCallback onDismiss;

  /// Borrowed field focus node, or null for an internally owned node.
  ///
  /// When both focus nodes are supplied, this must differ from
  /// [optionsFocusNode].
  final FocusNode? focusNode;

  /// Borrowed suggestion-list focus node, or null for an internally owned node.
  ///
  /// When both focus nodes are supplied, this must differ from [focusNode].
  final FocusNode? optionsFocusNode;

  /// Hint painted by the text field while its value is empty.
  final String? placeholder;

  /// Whether the field requests focus when first mounted.
  final bool autofocus;

  /// Maximum number of ready option rows painted at once. Must be at least 1.
  ///
  /// A parent that bounds the height, such as a `SizedBox` or `Expanded`,
  /// and is too short for this many rows under the field shrinks the list to
  /// the rows that remain. A plain `Column` child is unbounded. A parent that
  /// leaves no row under the field shows no option: Tab does not reach the
  /// list, Enter in the field selects nothing, focus the list held returns to
  /// the field, and the field keeps editing.
  final int maxOptionsHeight;

  /// Whether the ready list reserves a scroll-indicator gutter.
  final bool showScrollIndicator;

  /// Replaces the default one-row `Loading…` presentation.
  final WidgetBuilder? loadingBuilder;

  /// Replaces the default one-row `No options.` presentation.
  final WidgetBuilder? emptyBuilder;

  /// Replaces the default one-row `Options unavailable.` presentation.
  final WidgetBuilder? errorBuilder;

  /// Fill passed to the internal text field.
  final Color? inputBackgroundColor;

  /// Fill behind every attached status or option surface.
  ///
  /// Falls back to [ThemeData.surfaceVariant], including the dark fallback
  /// when no [Theme] ancestor exists.
  final Color? optionsBackgroundColor;

  /// Fill behind the highlighted option while its list has focus.
  ///
  /// Falls back through [ListView] to [ThemeData.selectedBackground].
  final Color? selectedBackgroundColor;

  @override
  State<Autocomplete<T>> createState() => _AutocompleteState<T>();
}

class _AutocompleteState<T> extends State<Autocomplete<T>>
    with FocusNodeOwnerStateMixin<Autocomplete<T>> {
  late FocusNode _optionsFocusNode;
  late bool _ownsOptionsFocusNode;
  var _highlightedIndex = 0;

  /// Whether the last layout left a row for the options under the field.
  ///
  /// The list is built only then, so its focus node is attached, and so Tab
  /// can reach it, only while an option is on screen. Selection from the
  /// field checks this too, so nothing selects an option nobody can see.
  var _optionsVisible = false;

  @override
  FocusNode? get widgetFocusNode => widget.focusNode;

  @override
  FocusNode createDefaultFocusNode() =>
      FocusNode(debugLabel: 'Autocomplete Field');

  bool get _isReady => widget.status == AutocompleteStatus.ready;

  bool get _hasPresentation => widget.status != AutocompleteStatus.idle;

  @override
  void initState() {
    super.initState();
    final supplied = widget.optionsFocusNode;
    _optionsFocusNode =
        supplied ?? FocusNode(debugLabel: 'Autocomplete Options');
    _ownsOptionsFocusNode = supplied == null;
    // Initialize every owned field before validation so failed mounts can
    // dispose both nodes during framework rollback.
    _validateConfiguration();
  }

  @override
  void didUpdateWidget(Autocomplete<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _validateConfiguration();
    // Reject an options node before adopting either node: a rejected update
    // keeps the previous widget, and its nodes with it.
    final options = widget.optionsFocusNode;
    if (options != null && !identical(options, _optionsFocusNode)) {
      validateFocusNodeReplacementTarget(options, _optionsFocusNode, context);
    }
    final optionsHadFocus = _optionsFocusNode.hasFocus;
    syncFocusNode();
    _syncOptionsFocusNode();

    if (_isReady) {
      _highlightedIndex = oldWidget.status == AutocompleteStatus.ready
          ? _highlightedIndex.clamp(0, widget.options.length - 1)
          : 0;
    } else {
      _highlightedIndex = 0;
    }

    if (optionsHadFocus) {
      if (_isReady) {
        _scheduleOptionsFocus();
      } else {
        _scheduleFieldFocus();
      }
    }
  }

  void _validateConfiguration() {
    if (widget.maxOptionsHeight < 1) {
      throw ArgumentError.value(
        widget.maxOptionsHeight,
        'maxOptionsHeight',
        'must be at least 1',
      );
    }
    if (widget.status == AutocompleteStatus.ready && widget.options.isEmpty) {
      throw StateError(
        'AutocompleteStatus.ready requires at least one option.',
      );
    }
    if (widget.focusNode != null &&
        identical(widget.focusNode, widget.optionsFocusNode)) {
      throw StateError(
        'Autocomplete field and options must use different FocusNodes.',
      );
    }
  }

  // Compares with the node this state holds, as syncFocusNode does.
  void _syncOptionsFocusNode() {
    final supplied = widget.optionsFocusNode;
    if (supplied == null
        ? _ownsOptionsFocusNode
        : identical(supplied, _optionsFocusNode)) {
      return;
    }
    final old = _optionsFocusNode;
    final oldOwned = _ownsOptionsFocusNode;
    if (supplied != null) {
      validateFocusNodeReplacementTarget(supplied, old, context);
    }
    _optionsFocusNode =
        supplied ?? FocusNode(debugLabel: 'Autocomplete Options');
    _ownsOptionsFocusNode = supplied == null;
    if (oldOwned) {
      old.dispose();
    }
  }

  void _scheduleFieldFocus() {
    scheduleMicrotask(() {
      if (mounted) _requestFocus(focusNode);
    });
  }

  void _scheduleOptionsFocus() {
    scheduleMicrotask(() {
      if (!mounted) return;
      if (_isReady && _optionsFocusNode.isAttached) {
        _requestFocus(_optionsFocusNode);
      } else {
        _requestFocus(focusNode);
      }
    });
  }

  void _requestFocus(FocusNode node) {
    if (node.isAttached && node.canRequestFocus) {
      node.requestFocus();
    }
  }

  void _setHighlighted(int index) {
    final next = index.clamp(0, widget.options.length - 1);
    if (next == _highlightedIndex) return;
    setState(() => _highlightedIndex = next);
  }

  KeyEventResult _select(int index) {
    if (!_isReady ||
        !_optionsVisible ||
        index < 0 ||
        index >= widget.options.length) {
      return KeyEventResult.ignored;
    }
    widget.onSelected(widget.options[index]);
    if (mounted) _requestFocus(focusNode);
    return KeyEventResult.handled;
  }

  KeyEventResult _dismiss() {
    if (!_hasPresentation) return KeyEventResult.ignored;
    widget.onDismiss();
    if (mounted) _requestFocus(focusNode);
    return KeyEventResult.handled;
  }

  Widget _buildStatus(
    BuildContext context,
    WidgetBuilder? builder,
    String fallback,
  ) => SizedBox(
    height: 1,
    child: Container(
      padding: const EdgeInsets.only(left: 1, right: 1),
      child: builder?.call(context) ?? Text(fallback),
    ),
  );

  /// Option rows that fit under the field's row: [Autocomplete.maxOptionsHeight]
  /// at most, fewer when the parent offers less.
  int _optionRows(BoxConstraints constraints) {
    final available = constraints.maxHeight;
    if (available == null) return widget.maxOptionsHeight;
    return math.max(0, math.min(widget.maxOptionsHeight, available - 1));
  }

  Widget _buildPresentation(BuildContext context, int optionRows) =>
      switch (widget.status) {
        AutocompleteStatus.idle => const SizedBox.shrink(),
        AutocompleteStatus.loading => _buildStatus(
          context,
          widget.loadingBuilder,
          'Loading…',
        ),
        AutocompleteStatus.empty => _buildStatus(
          context,
          widget.emptyBuilder,
          'No options.',
        ),
        AutocompleteStatus.error => _buildStatus(
          context,
          widget.errorBuilder,
          'Options unavailable.',
        ),
        AutocompleteStatus.ready => _buildOptions(optionRows),
      };

  Widget _buildOptions(int optionRows) {
    _optionsVisible = optionRows > 0;
    if (!_optionsVisible) {
      // No row is left under the field. A list with nothing on screen
      // would still take focus and select, so there is none, and focus it
      // held goes back to the field, which keeps editing.
      if (_optionsFocusNode.hasFocus) _scheduleFieldFocus();
      return const SizedBox.shrink();
    }
    // The list can rebuild from its own state before the enclosing
    // LayoutBuilder runs again during layout, still holding the count taken
    // here. Its rows read this list, never a newer one from the caller, and
    // a row the caller has since removed from it in place builds nothing.
    final options = widget.options;
    final optionBuilder = widget.optionBuilder;
    return ListView(
      itemCount: options.length,
      height: math.min(optionRows, options.length),
      selectedIndex: _highlightedIndex,
      showScrollIndicator: widget.showScrollIndicator,
      backgroundColor: Color.transparent,
      selectedBackgroundColor: widget.selectedBackgroundColor,
      focusNode: _optionsFocusNode,
      onChanged: _setHighlighted,
      onSelect: _select,
      itemBuilder: (context, index, selected) => index < options.length
          ? optionBuilder(context, options[index], selected)
          : const SizedBox.shrink(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = Theme.maybeOf(context) ?? ThemeData.dark;
    return Shortcuts(
      shortcuts: <ShortcutActivator, Intent>{
        if (_hasPresentation)
          const SingleActivator(LogicalKeyboardKey.escape):
              const _DismissAutocompleteIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _DismissAutocompleteIntent:
              CallbackAction<_DismissAutocompleteIntent>(
                (intent, context) => _dismiss(),
              ),
        },
        // The field keeps its row. A parent too short for
        // [Autocomplete.maxOptionsHeight] rows under it bounds the option
        // list to the rows that remain, so the highlight scrolls within
        // rows that are actually shown.
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Set again by the option list, when it is built with a row.
            _optionsVisible = false;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextInput(
                  controller: widget.controller,
                  placeholder: widget.placeholder,
                  backgroundColor: widget.inputBackgroundColor,
                  focusNode: focusNode,
                  autofocus: widget.autofocus,
                  onChanged: widget.onChanged,
                  onSubmit: () => _select(_highlightedIndex),
                ),
                if (_hasPresentation)
                  Container(
                    color:
                        widget.optionsBackgroundColor ?? palette.surfaceVariant,
                    child: _buildPresentation(
                      context,
                      _optionRows(constraints),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    if (_ownsOptionsFocusNode) {
      _optionsFocusNode.dispose();
    }
    super.dispose();
  }
}

class _DismissAutocompleteIntent extends Intent {
  const _DismissAutocompleteIntent();
}
