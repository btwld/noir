import 'package:meta/meta.dart';

import '../core/color.dart';
import '../framework/build_context.dart';
import '../framework/widget.dart';

/// The color tokens Noir's built-in widgets resolve against.
///
/// The token set is deliberately flat: one class of named colors, no
/// per-component sub-themes. Every built-in widget resolves a color as
/// `explicitParameter ?? Theme.of(context).token`, and [Theme.of] falls back
/// to [dark] when no [Theme] encloses the context. So [dark] is not merely a
/// suggested palette — it *is* the unthemed appearance of every built-in
/// widget, and wrapping a tree in `Theme(data: ThemeData.dark)` changes
/// nothing. Keeping one copy of those colors is what stops a widget's
/// hard-coded default from drifting away from the token it stands for.
///
/// The one deliberate exception is a nullable `backgroundColor`: no color can
/// express "paint no fill at all", so those parameters resolve through
/// [Theme.maybeOf] and stay unfilled when there is no ancestor [Theme]. Pass
/// [Color.transparent] to opt out of a fill inside a themed subtree.
@immutable
class ThemeData {
  /// Stores one color per token, defaulting to the [dark] palette values.
  const ThemeData({
    this.surface = const Color(0.035, 0.038, 0.044),
    this.surfaceVariant = const Color(0.06, 0.064, 0.075),
    this.text = Color.white,
    this.textMuted = const Color(0.6, 0.6, 0.6),
    this.border = const Color(0.18, 0.22, 0.28),
    this.accent = const Color(0.4, 0.85, 1),
    this.accentForeground = const Color(0.02, 0.1, 0.16),
    this.selectedBackground = const Color(0.2, 0.4, 0.8),
    this.selectedForeground = Color.white,
    this.cursor = Color.white,
    this.scrollbarThumb = const Color(0.7, 0.7, 0.7),
    this.scrollbarTrack = const Color(0.2, 0.2, 0.2),
    this.success = Color.success,
    this.warning = Color.warning,
    this.danger = const Color(0.95, 0.3, 0.3),
    this.info = Color.info,
  });

  /// Palette for a terminal with a dark background, and the appearance of
  /// every built-in widget with no [Theme] above it.
  ///
  /// Every text token keeps at least a 4.5:1 contrast ratio against both
  /// surfaces, and a badge label against every status fill.
  static const ThemeData dark = ThemeData();

  /// Palette for a terminal with a light background: dark text on a near
  /// white surface, with the accent, status, and selection colors darkened
  /// to stay as readable there as [dark]'s are on black.
  ///
  /// Every text token keeps at least a 4.5:1 contrast ratio against both
  /// surfaces, as [dark]'s do. A terminal does not report its background
  /// color, so choosing this palette is the application's decision: offer
  /// a setting, or follow a convention such as the `COLORFGBG` variable some
  /// terminals set.
  static const ThemeData light = ThemeData(
    surface: Color(0.98, 0.98, 0.97),
    surfaceVariant: Color(0.93, 0.93, 0.92),
    text: Color(0.11, 0.11, 0.13),
    textMuted: Color(0.4, 0.4, 0.44),
    border: Color(0.74, 0.76, 0.8),
    accent: Color(0, 0.4, 0.65),
    accentForeground: Color.white,
    selectedBackground: Color(0.8, 0.87, 1),
    selectedForeground: Color(0.05, 0.1, 0.2),
    cursor: Color(0.11, 0.11, 0.13),
    scrollbarThumb: Color(0.45, 0.45, 0.48),
    scrollbarTrack: Color(0.88, 0.88, 0.88),
    success: Color(0.08, 0.45, 0.18),
    warning: Color(0.6, 0.35, 0),
    danger: Color(0.75, 0.1, 0.1),
    info: Color(0.1, 0.35, 0.75),
  );

  /// Fill painted behind a themed widget's own box.
  final Color surface;

  /// Fill that separates a nested region — a panel, gutter, or header row —
  /// from the surrounding [surface].
  final Color surfaceVariant;

  /// Foreground of ordinary body text.
  final Color text;

  /// Foreground of secondary text such as descriptions, hints, and the labels
  /// of disabled controls.
  final Color textMuted;

  /// Foreground of box borders and rules.
  final Color border;

  /// Fill or foreground that marks the primary action and other emphasized
  /// chrome.
  final Color accent;

  /// Foreground legible against an [accent] fill.
  final Color accentForeground;

  /// Fill painted behind the highlighted row of a list or table.
  final Color selectedBackground;

  /// Foreground of text on a [selectedBackground] row.
  final Color selectedForeground;

  /// Foreground of the text-editing caret.
  final Color cursor;

  /// Fill of the movable part of a scrollbar.
  final Color scrollbarThumb;

  /// Fill of the scrollbar gutter behind the [scrollbarThumb].
  final Color scrollbarTrack;

  /// Foreground or fill that reports a completed or passing state.
  final Color success;

  /// Foreground or fill that reports a state needing attention.
  final Color warning;

  /// Foreground or fill that reports a failed or destructive state.
  final Color danger;

  /// Foreground or fill that reports neutral information.
  final Color info;

  /// Returns a copy of this palette with every supplied token replaced.
  ThemeData copyWith({
    Color? surface,
    Color? surfaceVariant,
    Color? text,
    Color? textMuted,
    Color? border,
    Color? accent,
    Color? accentForeground,
    Color? selectedBackground,
    Color? selectedForeground,
    Color? cursor,
    Color? scrollbarThumb,
    Color? scrollbarTrack,
    Color? success,
    Color? warning,
    Color? danger,
    Color? info,
  }) => ThemeData(
    surface: surface ?? this.surface,
    surfaceVariant: surfaceVariant ?? this.surfaceVariant,
    text: text ?? this.text,
    textMuted: textMuted ?? this.textMuted,
    border: border ?? this.border,
    accent: accent ?? this.accent,
    accentForeground: accentForeground ?? this.accentForeground,
    selectedBackground: selectedBackground ?? this.selectedBackground,
    selectedForeground: selectedForeground ?? this.selectedForeground,
    cursor: cursor ?? this.cursor,
    scrollbarThumb: scrollbarThumb ?? this.scrollbarThumb,
    scrollbarTrack: scrollbarTrack ?? this.scrollbarTrack,
    success: success ?? this.success,
    warning: warning ?? this.warning,
    danger: danger ?? this.danger,
    info: info ?? this.info,
  );

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ThemeData &&
        other.surface == surface &&
        other.surfaceVariant == surfaceVariant &&
        other.text == text &&
        other.textMuted == textMuted &&
        other.border == border &&
        other.accent == accent &&
        other.accentForeground == accentForeground &&
        other.selectedBackground == selectedBackground &&
        other.selectedForeground == selectedForeground &&
        other.cursor == cursor &&
        other.scrollbarThumb == scrollbarThumb &&
        other.scrollbarTrack == scrollbarTrack &&
        other.success == success &&
        other.warning == warning &&
        other.danger == danger &&
        other.info == info;
  }

  @override
  int get hashCode => Object.hash(
    surface,
    surfaceVariant,
    text,
    textMuted,
    border,
    accent,
    accentForeground,
    selectedBackground,
    selectedForeground,
    cursor,
    scrollbarThumb,
    scrollbarTrack,
    success,
    warning,
    danger,
    info,
  );
}

/// Publishes a [ThemeData] palette to every widget below it.
///
/// Built-in widgets read the palette through [maybeOf], so wrapping part of a
/// tree re-colors only that subtree. Nesting is supported: the nearest
/// enclosing `Theme` wins.
///
/// ```dart
/// Theme(
///   data: ThemeData.dark.copyWith(accent: Color.magenta),
///   child: const Button(label: 'Run'),
/// )
/// ```
class Theme extends InheritedWidget {
  /// Publishes [data] to the dependents inside [child].
  const Theme({required this.data, required super.child, super.key});

  /// Palette that dependents below this widget resolve against.
  final ThemeData data;

  /// Returns the nearest enclosing palette, or [ThemeData.dark] when the
  /// context has no [Theme] ancestor.
  ///
  /// Use this when a widget always needs a concrete color. Use [maybeOf] when
  /// "no theme" and "themed" must render differently — the built-in widgets
  /// use [maybeOf] so an unthemed app keeps its original appearance.
  static ThemeData of(BuildContext context) =>
      maybeOf(context) ?? ThemeData.dark;

  /// Returns the nearest enclosing palette, or null when the context has no
  /// [Theme] ancestor.
  static ThemeData? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Theme>()?.data;

  @override
  bool updateShouldNotify(covariant Theme oldWidget) => oldWidget.data != data;
}
