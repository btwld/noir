import 'package:characters/characters.dart';

import '../animation/animation.dart';
import '../animation/animation_controller.dart';
import '../animation/ticker.dart';
import '../core/color.dart';
import '../core/grapheme_metrics.dart';
import '../framework/build_context.dart';
import '../framework/widget.dart';
import '../painting/text_style.dart';
import 'text.dart';
import 'theme.dart';

/// Ready-made frame sequences for [Spinner].
class SpinnerFrames {
  const SpinnerFrames._();

  /// Braille dot pattern, the densest single-cell animation available. Needs a
  /// font with Braille Patterns (U+2800) coverage; most modern terminal fonts
  /// have it.
  static const List<String> dots = [
    '⠋',
    '⠙',
    '⠹',
    '⠸',
    '⠼',
    '⠴',
    '⠦',
    '⠧',
    '⠇',
    '⠏',
  ];

  /// Pure ASCII fallback for terminals or fonts without Braille coverage.
  static const List<String> line = ['|', '/', '-', r'\'];
}

/// An animation that cycles through frames to report ongoing work.
///
/// The spinner drives an [AnimationController] over the frame index range and
/// restarts it from the beginning on completion, because the controller has no
/// repeat mode. It advances one frame every [interval].
///
/// A spinner animates for as long as it is mounted. Remove it from the tree
/// when the work finishes rather than trying to stop it in place.
///
/// Every frame must be exactly one terminal cell: a single grapheme cluster
/// one cell wide. An empty frame list, a frame of any other width, or a
/// non-positive [interval] throws an [ArgumentError] when the spinner mounts
/// or updates, in every build mode. A rejected update leaves the running
/// spinner on its last valid configuration.
///
/// ```dart
/// if (_loading) const Spinner()
/// ```
class Spinner extends StatefulWidget {
  /// Configures a spinner cycling [frames] once every [interval] per frame.
  const Spinner({
    super.key,
    this.color,
    this.frames = SpinnerFrames.dots,
    this.interval = const Duration(milliseconds: 80),
  });

  /// Color of the glyph. Falls back to [ThemeData.accent].
  final Color? color;

  /// Glyphs cycled in order, each rendered for [interval].
  ///
  /// Each glyph is one grapheme cluster exactly one terminal cell wide. The
  /// spinner copies the list when it mounts or updates, so changing the list
  /// afterwards has no effect until a new widget is supplied.
  final List<String> frames;

  /// Time each frame stays on screen.
  final Duration interval;

  @override
  State<Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<Spinner>
    with SingleTickerProviderStateMixin<Spinner> {
  // One controller for this state's whole life. It runs over a fixed 0..1
  // range and the frame index is derived from it, so neither a new `interval`
  // nor a different frame count can ever require a second controller — and
  // therefore a second ticker, which `SingleTickerProviderStateMixin` forbids.
  // Null only when initState rejected the configuration before creating it.
  AnimationController? _controller;

  /// Validated snapshot of the frames being shown. Build reads this rather
  /// than `widget.frames`, so neither a caller mutating its list nor a
  /// rejected update can change what the running spinner paints.
  late List<String> _frames;

  /// Validated interval of the running configuration.
  late Duration _interval;

  @override
  void initState() {
    super.initState();
    _frames = _validatedFrames(widget.frames);
    _interval = _validatedInterval(widget.interval);
    final controller = AnimationController(vsync: this, duration: _runDuration)
      ..addListener(_handleTick)
      ..addStatusListener(_handleStatus);
    _controller = controller;
    controller.forward(from: 0);
  }

  /// One full pass through every frame.
  Duration get _runDuration => _interval * _frames.length;

  void _handleTick() {
    if (mounted) setState(() {});
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      _controller?.forward(from: 0);
    }
  }

  /// Validates the new configuration completely before touching the running
  /// one, then retimes the current pass from its current position when the
  /// length of a pass changed, so each frame keeps lasting one [interval].
  @override
  void didUpdateWidget(Spinner oldWidget) {
    super.didUpdateWidget(oldWidget);
    final frames = _validatedFrames(widget.frames);
    final interval = _validatedInterval(widget.interval);
    final previousRun = _runDuration;
    _frames = frames;
    _interval = interval;
    final controller = _controller!;
    final run = _runDuration;
    if (run == previousRun) {
      return;
    }
    controller.duration = run;
    if (controller.isAnimating) {
      controller.forward(from: controller.value);
    }
  }

  @override
  void dispose() {
    final controller = _controller;
    _controller = null;
    controller
      ?..removeListener(_handleTick)
      ..removeStatusListener(_handleStatus)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = _controller?.value ?? 0;
    final index = (value * _frames.length).floor().clamp(0, _frames.length - 1);
    return Text(
      _frames[index],
      style: TextStyle(color: widget.color ?? Theme.of(context).accent),
    );
  }
}

/// Checked when the state mounts or updates rather than in a constructor
/// assert: list contents are not const-evaluable, `const Spinner()` has to
/// stay legal, and release builds must reject the configuration too.
List<String> _validatedFrames(List<String> frames) {
  if (frames.isEmpty) {
    throw ArgumentError.value(
      frames,
      'frames',
      'must contain at least one glyph',
    );
  }
  final snapshot = List<String>.unmodifiable(frames);
  for (final frame in snapshot) {
    if (frame.characters.length != 1 || terminalCellWidth(frame) != 1) {
      throw ArgumentError.value(
        frame,
        'frames',
        'each frame must be one grapheme exactly one terminal cell wide',
      );
    }
  }
  return snapshot;
}

Duration _validatedInterval(Duration interval) {
  if (interval <= Duration.zero) {
    throw ArgumentError.value(interval, 'interval', 'must be positive');
  }
  return interval;
}
