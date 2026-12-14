import 'dart:async';

import '../foundation/first_error.dart';
import '../foundation/owned_callback.dart';
import 'animation.dart';
import 'ticker.dart';

void _validateBoundsAndValue(double lower, double upper, double value) {
  if (!lower.isFinite) {
    throw ArgumentError.value(lower, 'lowerBound', 'must be finite');
  }
  if (!upper.isFinite) {
    throw ArgumentError.value(upper, 'upperBound', 'must be finite');
  }
  if (upper < lower) {
    throw ArgumentError.value(
      upper,
      'upperBound',
      'must be greater than or equal to lowerBound',
    );
  }
  _validateAnimationValue(value, lower, upper);
}

void _validateAnimationValue(double value, double lower, double upper) {
  if (!value.isFinite || value < lower || value > upper) {
    throw ArgumentError.value(
      value,
      'value',
      'must be finite and between lowerBound and upperBound',
    );
  }
}

void _validateDuration(Duration? value, String name) {
  if (value?.isNegative ?? false) {
    throw ArgumentError.value(value, name, 'must not be negative');
  }
}

/// Drives a value between [lowerBound] and [upperBound] on ticks from
/// [vsync].
class AnimationController extends Animation<double> {
  /// Validates bounds and initial value, with a 300 ms forward duration by default.
  AnimationController({
    required this.vsync,
    Duration duration = const Duration(milliseconds: 300),
    Duration? reverseDuration,
    this.lowerBound = 0.0,
    this.upperBound = 1.0,
    double value = 0.0,
    this.debugLabel,
  }) : _duration = duration,
       _reverseDuration = reverseDuration,
       _value = value,
       _status = (value <= lowerBound)
           ? AnimationStatus.dismissed
           : (value >= upperBound
                 ? AnimationStatus.completed
                 : AnimationStatus.forward) {
    _validateDuration(duration, 'duration');
    _validateDuration(reverseDuration, 'reverseDuration');
    _validateBoundsAndValue(lowerBound, upperBound, value);
  }

  /// Provider used to create the frame-driven ticker for this controller.
  final TickerProvider vsync;

  /// Minimum value, reverse target, and dismissed endpoint.
  final double lowerBound;

  /// Maximum value, forward target, and completed endpoint.
  final double upperBound;

  /// Optional diagnostic label forwarded to the controller's ticker.
  final String? debugLabel;

  Duration _duration;

  /// Full-range forward duration; partial-distance runs scale proportionally.
  Duration get duration => _duration;

  set duration(Duration value) {
    _validateDuration(value, 'duration');
    _duration = value;
  }

  Duration? _reverseDuration;

  /// Full-range reverse duration, or `null` to use [duration].
  Duration? get reverseDuration => _reverseDuration;

  set reverseDuration(Duration? value) {
    _validateDuration(value, 'reverseDuration');
    _reverseDuration = value;
  }

  late final Ticker _ticker = vsync.createTicker(_tick, debugLabel: debugLabel);
  final List<OwnedCallback<AnimationStatusListener>> _statusListeners =
      <OwnedCallback<AnimationStatusListener>>[];

  double _value;
  AnimationStatus _status;
  bool _isAnimatingForward = true;
  double _beginValue = 0;
  double _endValue = 0;

  // The wall-clock length of the run currently in flight, frozen at
  // forward()/reverse() start. It is `duration`/`reverseDuration` scaled by
  // how much of [lowerBound, upperBound] this run actually travels, so a
  // partial-distance run (e.g. forward(from: 0.5)) takes proportionally
  // less time than a full-range run. See _scaledDuration.
  Duration _runDuration = Duration.zero;
  Completer<void>? _completer;
  int _commandGeneration = 0;
  int _valueRevision = 0;
  int _notifiedValueRevision = 0;
  bool _disposed = false;

  static const double _completionTolerance = 1e-6;

  @override
  double get value => _value;

  set value(double newValue) {
    if (!newValue.isFinite) {
      throw ArgumentError.value(newValue, 'value', 'must be finite');
    }
    final clamped = newValue.clamp(lowerBound, upperBound);
    if ((clamped - _value).abs() < _completionTolerance) {
      return;
    }
    _value = clamped;
    _valueRevision++;

    if (_ticker.isTicking) {
      if ((_isAnimatingForward && _value >= _endValue - _completionTolerance) ||
          (!_isAnimatingForward &&
              _value <= _endValue + _completionTolerance)) {
        _finishAnimation();
      }
    } else {
      _updateStatusForValue();
    }

    _notifyValueListeners();
  }

  @override
  AnimationStatus get status => _status;

  /// Whether this controller's ticker is currently active.
  bool get isAnimating => _ticker.isTicking;

  /// Starts the animation running towards [upperBound].
  ///
  /// Returns a [Future] that completes when *this* run ends: it reached
  /// [upperBound] naturally, was superseded by a later [forward] or
  /// [reverse] call, was stopped via [stop] or [reset], or the controller
  /// was [dispose]d. The Future reports only that the run ended; it carries
  /// no cancellation or outcome signal. After it completes, [status] is the
  /// controller's current state and may already describe a replacement run.
  ///
  /// The run's wall-clock length is [duration] scaled by the fraction of
  /// `[lowerBound, upperBound]` actually traveled, so `forward(from: 0.5)`
  /// over the default `[0.0, 1.0]` range takes half of [duration].
  Future<void> forward({double? from}) => _startRun(forward: true, from: from);

  /// Starts the animation running towards [lowerBound].
  ///
  /// Returns a [Future] that completes when *this* run ends: it reached
  /// [lowerBound] naturally, was superseded by a later [forward] or
  /// [reverse] call, was stopped via [stop] or [reset], or the controller
  /// was [dispose]d. The Future reports only that the run ended; it carries
  /// no cancellation or outcome signal. After it completes, [status] is the
  /// controller's current state and may already describe a replacement run.
  ///
  /// The run's wall-clock length is `reverseDuration ?? duration` scaled by
  /// the fraction of `[lowerBound, upperBound]` actually traveled, so
  /// `reverse(from: 0.5)` over the default `[0.0, 1.0]` range takes half of
  /// that duration.
  Future<void> reverse({double? from}) => _startRun(forward: false, from: from);

  Future<void> _startRun({required bool forward, double? from}) {
    if (_disposed) {
      throw StateError('AnimationController has been disposed');
    }
    if (from != null && !from.isFinite) {
      throw ArgumentError.value(from, 'from', 'must be finite');
    }

    _commandGeneration++;
    _ticker.stop();
    _takeCompleter()?.complete();
    final run = Completer<void>();
    _completer = run;
    final previousValue = _value;
    _isAnimatingForward = forward;
    _value = from?.clamp(lowerBound, upperBound) ?? _value;
    _beginValue = _value;
    _endValue = forward ? upperBound : lowerBound;
    final totalDuration = forward ? duration : reverseDuration ?? duration;
    _runDuration = _scaledDuration(totalDuration);

    final completesImmediately =
        (_beginValue - _endValue).abs() <= _completionTolerance ||
        _runDuration == Duration.zero;
    if (completesImmediately) {
      _value = _endValue;
    }
    if ((_value - previousValue).abs() >= _completionTolerance) {
      _valueRevision++;
    }

    if (completesImmediately) {
      _finishAnimation();
    } else {
      // The run and ticker are authoritative before any status/from-value
      // listener can stop, replace or dispose them. Keep this invocation's
      // Future even if a callback installs a newer run before we return.
      _ticker.start();
      if (identical(_completer, run)) {
        _setStatus(forward ? AnimationStatus.forward : AnimationStatus.reverse);
      }
    }

    _notifyValueListeners();
    return run.future;
  }

  void _notifyValueListeners() {
    if (_disposed || _notifiedValueRevision == _valueRevision) return;
    // A status callback may replace the run without changing its value. Let
    // that replacement deliver the still-pending value notification once;
    // the older invocation must neither lose it nor deliver it twice.
    _notifiedValueRevision = _valueRevision;
    notifyListeners();
  }

  /// Stops the running animation in place, without changing [value].
  ///
  /// If a run is in progress, completes that run's pending [Future] (the
  /// one returned by the [forward] or [reverse] call that started it) and
  /// updates [status] to reflect the current [value] (`dismissed`,
  /// `completed`, `forward`, or `reverse`).
  ///
  /// The completed Future reports only that the run ended; it carries no
  /// cancellation or outcome signal. When that Future is observed
  /// asynchronously, [status] is the controller's current state and may
  /// already describe a replacement run. Register an [addStatusListener]
  /// before starting a run when its status transitions matter.
  void stop() {
    if (!isAnimating && _completer == null) {
      return;
    }
    _commandGeneration++;
    _ticker.stop();
    final old = _takeCompleter();
    try {
      _updateStatusForValue();
    } finally {
      old?.complete();
    }
  }

  /// Stops the current run, restores [lowerBound], and publishes dismissed status.
  void reset() {
    final generation = ++_commandGeneration;
    _ticker.stop();
    _takeCompleter()?.complete();
    value = lowerBound;
    if (_commandGeneration == generation) {
      _setStatus(AnimationStatus.dismissed);
    }
  }

  @override
  void addStatusListener(AnimationStatusListener listener) {
    if (_disposed) {
      throw StateError('Cannot add a status listener after dispose().');
    }
    _statusListeners.add(OwnedCallback<AnimationStatusListener>(listener));
  }

  @override
  void removeStatusListener(AnimationStatusListener listener) {
    removeFirstOwnedCallback(_statusListeners, listener);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _commandGeneration++;
    final old = _takeCompleter();
    final failures = FirstErrorRecorder();
    failures.attempt(() => _ticker.dispose());
    if (old != null) failures.attempt(old.complete);
    _statusListeners.clear();
    failures
      ..attempt(super.dispose)
      ..rethrowFirst();
  }

  Completer<void>? _takeCompleter() {
    final old = _completer;
    _completer = null;
    return old;
  }

  void _tick(Duration elapsed) {
    final runIdentity = _completer;
    if (_runDuration <= Duration.zero) {
      value = _endValue;
      if (identical(_completer, runIdentity)) {
        _finishAnimation();
      }
      return;
    }
    final fraction = (elapsed.inMicroseconds / _runDuration.inMicroseconds)
        .clamp(0.0, 1.0);
    final isComplete = (1.0 - fraction) <= _completionTolerance;
    final delta = _endValue - _beginValue;
    value = isComplete ? _endValue : _beginValue + delta * fraction;
    if (!identical(_completer, runIdentity)) {
      return;
    }
    if (isComplete) {
      _finishAnimation();
    }
  }

  // Scales `full` (duration or reverseDuration) by the fraction of
  // [lowerBound, upperBound] that this run's [_beginValue] -> [_endValue]
  // travel actually covers, so a partial-distance run takes proportionally
  // less wall-clock time than a full-range run. This matches Flutter's
  // AnimationController._animateToInternal remainingFraction scaling.
  Duration _scaledDuration(Duration full) {
    final range = upperBound - lowerBound;
    if (range <= 0) {
      return full;
    }
    final fraction = (_endValue - _beginValue).abs() / range;
    return full * fraction;
  }

  void _finishAnimation() {
    _ticker.stop();
    final old = _takeCompleter();
    try {
      _setStatus(
        _isAnimatingForward
            ? AnimationStatus.completed
            : AnimationStatus.dismissed,
      );
    } finally {
      old?.complete();
    }
  }

  void _setStatus(AnimationStatus newStatus) {
    if (_status == newStatus) {
      return;
    }
    _status = newStatus;
    // Each listener runs, and reports a failure, in the zone it was added in.
    final snapshot = List<OwnedCallback<AnimationStatusListener>>.of(
      _statusListeners,
    );
    for (final registration in snapshot) {
      if (!_statusListeners.contains(registration)) {
        continue;
      }
      registration.zone.runUnaryGuarded(registration.callback, newStatus);
    }
  }

  void _updateStatusForValue() {
    if (_value <= lowerBound + _completionTolerance) {
      _setStatus(AnimationStatus.dismissed);
    } else if (_value >= upperBound - _completionTolerance) {
      _setStatus(AnimationStatus.completed);
    } else {
      _setStatus(
        _isAnimatingForward ? AnimationStatus.forward : AnimationStatus.reverse,
      );
    }
  }
}
