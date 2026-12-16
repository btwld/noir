// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:async';

import 'package:meta/meta.dart';

import '../core/buffer.dart';
import '../core/color.dart';
import '../core/input.dart';
import '../core/renderer.dart';
import '../foundation/first_error.dart';
import '../framework/diagnostics.dart';
import '../framework/element.dart';
import '../framework/owner.dart';
import '../framework/widget.dart';
import '../painting/tui_canvas.dart';
import '../render/geometry.dart';
import '../rendering/object.dart';
import '../rendering/render_view.dart';
import '../scheduler/scheduler_binding.dart';
import 'terminal_session.dart';

/// Builds a [TuiBinding] with injectable terminal seams, without mounting.
///
/// Separate from [runTuiAppForTesting] because a harness that wraps the root
/// widget — the app-scope wrapper `runTuiApp` installs, for instance — needs
/// the binding before it can build the widget it mounts.
@visibleForTesting
TuiBinding createTuiBindingForTesting({
  int width = 80,
  int height = 24,
  bool headless = false,
  InputManager? inputManager,
  Renderer? renderer,
  TerminalPlatform? terminalPlatform,
  RendererFactory? rendererFactory,
  TerminalInputDriverFactory? inputDriverFactory,
  void Function(int exitCode)? exitProcess,
  void Function(int exitCode)? onExitRequested,
  void Function(Renderer renderer)? renderFrame,
}) => TuiBinding._(
  width: width,
  height: height,
  headless: headless,
  inputManager: inputManager,
  renderer: renderer,
  terminalPlatform: terminalPlatform,
  rendererFactory: rendererFactory,
  inputDriverFactory: inputDriverFactory,
  exitProcess: exitProcess,
  onExitRequested: onExitRequested,
  renderFrame: renderFrame,
);

/// Runs [app] through a [TuiBinding] with injectable terminal seams for tests.
@visibleForTesting
TuiBinding runTuiAppForTesting(
  Widget app, {
  int width = 80,
  int height = 24,
  bool headless = false,
  InputManager? inputManager,
  Renderer? renderer,
  TerminalPlatform? terminalPlatform,
  RendererFactory? rendererFactory,
  TerminalInputDriverFactory? inputDriverFactory,
  void Function(int exitCode)? exitProcess,
  void Function(int exitCode)? onExitRequested,
}) => createTuiBindingForTesting(
  width: width,
  height: height,
  headless: headless,
  inputManager: inputManager,
  renderer: renderer,
  terminalPlatform: terminalPlatform,
  rendererFactory: rendererFactory,
  inputDriverFactory: inputDriverFactory,
  exitProcess: exitProcess,
  onExitRequested: onExitRequested,
)..runApp(app);

/// Builds the headless, one-row binding an inline host paints through.
///
/// The host takes part in every frame at its two ends, where nothing of the
/// frame is in flight, so either callback may resize or dispose the binding
/// and its renderer:
///
/// - [beginFrame] runs first, before the tickers and before the tree is
///   built. A size the host sets here is the size this frame is laid out at.
/// - [endFrame] runs last, in place of a native render, in every frame that
///   completed. It receives the frame when one was painted and null
///   otherwise, and must stop using the frame once it has resized or disposed
///   anything.
///
/// The borrowed [renderer] therefore only lends its cell buffer: it never
/// serializes a frame, so it writes nothing anywhere, and its non-terminal
/// sink, which keeps every byte until the renderer is destroyed, stays empty
/// however long the host runs.
///
/// Frames are cleared to transparent rather than black, which lets the host
/// tell a cell no widget painted behind from one a widget painted black.
@internal
TuiBinding createInlineTuiBinding({
  required int width,
  required Renderer renderer,
  required void Function() beginFrame,
  required void Function(Buffer? painted) endFrame,
  int height = 1,
}) => TuiBinding._(
  width: width,
  height: height,
  headless: true,
  renderer: renderer,
  beginFrame: beginFrame,
  endFrame: endFrame,
  clearColor: Color.transparent,
);

/// Builds the headless binding drive mode paints through.
///
/// [endFrame] runs last in every completed frame, in place of a native
/// render, exactly as it does for [createInlineTuiBinding]. The borrowed
/// [renderer] therefore never serializes a frame, and its non-terminal sink,
/// which keeps every byte until the renderer is destroyed, stays empty however
/// long a driven app runs. A painted frame stays in [Renderer.nextBuffer]
/// until the next frame that paints clears it, so that is where it is read.
@internal
TuiBinding createDriveTuiBinding({
  required int width,
  required int height,
  required Renderer renderer,
  required void Function(Buffer? painted) endFrame,
}) => TuiBinding._(
  width: width,
  height: height,
  headless: true,
  renderer: renderer,
  endFrame: endFrame,
);

/// Owns the app lifecycle graph for an OpenTUI widget tree.
final class TuiBinding {
  /// Builds the lifecycle graph; an injected [renderer] remains borrowed,
  /// including when this advanced binding is headless.
  ///
  /// With [onExitRequested], the first termination signal or unhandled Ctrl+C
  /// reports its exit code instead of disposing or exiting. The caller must
  /// finish its asynchronous cleanup, call [dispose], and set its exit code.
  /// The callback is invoked synchronously; Noir does not await asynchronous work
  /// it starts. If it throws synchronously, Noir attempts best-effort cleanup and
  /// propagates the original error. A headless binding acquires no input or signal
  /// handlers.
  TuiBinding({
    int width = 80,
    int height = 24,
    bool headless = false,
    InputManager? inputManager,
    Renderer? renderer,
    void Function(int exitCode)? onExitRequested,
  }) : this._(
         width: width,
         height: height,
         headless: headless,
         inputManager: inputManager,
         renderer: renderer,
         onExitRequested: onExitRequested,
       );

  TuiBinding._({
    int width = 80,
    int height = 24,
    bool headless = false,
    InputManager? inputManager,
    Renderer? renderer,
    TerminalPlatform? terminalPlatform,
    RendererFactory? rendererFactory,
    TerminalInputDriverFactory? inputDriverFactory,
    void Function(int exitCode)? exitProcess,
    void Function(int exitCode)? onExitRequested,
    void Function()? beginFrame,
    void Function(Buffer? painted)? endFrame,
    void Function(Renderer renderer)? renderFrame,
    Color clearColor = Color.black,
  }) : _beginFrame = beginFrame,
       _endFrame = endFrame,
       _renderFrame = renderFrame ?? _renderToTerminal,
       _clearColor = clearColor {
    SchedulerBinding? scheduler;
    BuildOwner? owner;
    InputDispatcher? inputDispatcher;
    RenderView? renderView;
    TerminalSession? session;

    try {
      scheduler = SchedulerBinding();
      _scheduler = scheduler;
      _inputManager = inputManager ?? InputManager();
      inputDispatcher = _inputManager.dispatcher;
      _inputDispatcher = inputDispatcher;
      owner = BuildOwner(inputManager: _inputManager);
      _owner = owner;
      renderView = RenderView(width: width, height: height);
      _renderView = renderView;
      owner.attachRootRenderObject(renderView);
      _scheduler.setFrameCallback(_drawFrame);
      _owner.setFrameCallback(_scheduler.scheduleFrame);
      _inputDispatcher.setEventDispatch(_scheduler.scheduleFrame);
      _inputDispatcher.setHandlerFailure(_stopAfterInputFailure);

      session = TerminalSession(
        width: width,
        height: height,
        headless: headless,
        inputDispatcher: inputDispatcher,
        renderer: renderer,
        // Session changes can affect paint metrics without changing widgets.
        // Render invalidation also schedules the frame through PipelineOwner.
        scheduleFrame: renderView.markNeedsPaint,
        onExitSignal: dispose,
        onExitRequested: onExitRequested,
        platform: terminalPlatform,
        rendererFactory: rendererFactory,
        inputDriverFactory: inputDriverFactory,
        exitProcess: exitProcess,
      );
      _session = session;

      final sessionRenderer = session.renderer;
      if (sessionRenderer != null) {
        owner.setRenderer(sessionRenderer);
      }
    } on Object catch (error, stackTrace) {
      final builtScheduler = scheduler;
      final builtOwner = owner;
      final builtRenderView = renderView;
      final builtDispatcher = inputDispatcher;
      final builtSession = session;
      rethrowAfterCleanup(error, stackTrace, [
        ?builtScheduler?.dispose,
        if (builtOwner != null && builtRenderView != null)
          () => builtOwner.clearRootRenderObject(builtRenderView),
        if (builtDispatcher != null)
          () => builtDispatcher
            ..setEventDispatch(null)
            ..setHandlerFailure(null),
        ?builtOwner?.clearRenderer,
        ?builtOwner?.dispose,
        ?builtSession?.close,
      ]);
    }
  }

  late final SchedulerBinding _scheduler;
  late final TerminalSession _session;
  late final BuildOwner _owner;
  late final InputManager _inputManager;
  late final InputDispatcher _inputDispatcher;
  late final RenderView _renderView;
  final void Function()? _beginFrame;
  final void Function(Buffer? painted)? _endFrame;
  final void Function(Renderer renderer) _renderFrame;
  final Color _clearColor;
  Element? _root;
  int _frameCount = 0;
  bool _walkingTree = false;
  bool _mounting = false;
  bool _disposing = false;
  bool _disposed = false;

  /// The input manager used by this binding.
  InputManager get inputManager => _inputManager;

  /// The renderer used by this binding, if one exists.
  Renderer? get renderer => _session.renderer;

  /// Whether this binding runs without an owned terminal renderer.
  bool get isHeadless => _session.isHeadless;

  /// The [BuildOwner] driving widget build/layout/paint for this binding.
  BuildOwner get buildOwner => _owner;

  /// Whether the tree is being mounted, or a frame is building, laying out,
  /// or painting it, right now.
  ///
  /// The tree cannot be resized or torn down under that walk, so this binding
  /// and its hosts refuse the calls that would do either while this is true.
  /// It is false in the rest of a frame: while tickers run, and at its two
  /// ends. It is true as well while a host walks the tree itself through
  /// [buildOwner], outside a frame: in [BuildOwner.buildScope], or in a
  /// layout or paint flush of its pipeline owner.
  @internal
  bool get isWalkingTree =>
      _walkingTree ||
      _mounting ||
      _owner.isBuilding ||
      _owner.pipelineOwner.isFlushing;

  /// Mount [app] as this binding's root widget and schedule the first frame.
  void runApp(Widget app) {
    if (_disposed || _disposing) {
      throw StateError('Cannot mount a widget after TuiBinding.dispose().');
    }
    if (_root != null) {
      throw StateError('TuiBinding already has a mounted root widget.');
    }

    try {
      final root = app.createElement();
      _root = root;
      _mounting = true;
      try {
        root.mount(null, _owner);
      } finally {
        _mounting = false;
      }
      _owner.finalizeTree();
      WidgetInspectorService.instance.registerRoot(root);
      _scheduler.scheduleFrame();
    } on Object catch (error, stackTrace) {
      rethrowAfterCleanup(error, stackTrace, [dispose]);
    }
  }

  /// Enable mouse reporting through the terminal renderer.
  void enableMouse({bool enableMovement = true}) {
    _session.enableMouse(enableMovement: enableMovement);
  }

  /// Disable mouse reporting through the terminal renderer.
  void disableMouse() {
    _session.disableMouse();
  }

  /// Enable Kitty keyboard reporting through the terminal renderer.
  void enableKittyKeyboard({int flags = KittyFlags.disambiguateEscapeCodes}) {
    _session.enableKittyKeyboard(flags: flags);
  }

  /// Disable Kitty keyboard reporting through the terminal renderer.
  void disableKittyKeyboard() {
    _session.disableKittyKeyboard();
  }

  static void _renderToTerminal(Renderer renderer) =>
      renderer.render(force: true);

  /// Runs one frame and decides what a failure that escapes it costs.
  ///
  /// The error always propagates unchanged, with its original stack trace.
  /// Before it does, the binding stops for good — disposing the tree and
  /// restoring the terminal as far as it can — in two cases:
  ///
  /// - Presenting the frame through the binding's renderer failed. Output
  ///   is broken, so keeping the tree alive would only fail again on the
  ///   next frame.
  /// - The session set up the terminal with a renderer it owns, and no zone
  ///   will catch the error. An uncaught error ends the isolate, and a
  ///   process that ends in raw mode on the alternate screen leaves the
  ///   user's shell unusable.
  ///
  /// Otherwise the binding keeps running: a guarded zone, a headless or
  /// borrowed-renderer host, or an inline host may recover, and the build
  /// owner has kept the work the failed frame never reached. A host that
  /// presents frames through its end-of-frame callback owns that failure,
  /// and the frame it did not present stays pending for the next one.
  void _drawFrame(Duration timestamp) {
    final root = _root;
    if (root == null) return;
    var presenting = false;
    try {
      _runFrame(timestamp, () => presenting = true);
    } on Object {
      if (presenting || _failureEndsProcess) {
        _stopAfterFailure();
      }
      rethrow;
    }
  }

  /// Whether an error escaping now ends the process with a terminal this
  /// session set up: no zone will catch it, and the session owns the
  /// renderer that changed the terminal's modes.
  bool get _failureEndsProcess =>
      _session.ownsTerminal && Zone.current.inSameErrorZone(Zone.root);

  /// Ends the binding before an input handler failure escapes, when that
  /// failure would end the process with the terminal still set up. Any other
  /// host keeps running so it can recover, like after a failed frame.
  void _stopAfterInputFailure() {
    if (_failureEndsProcess) _stopAfterFailure();
  }

  void _runFrame(Duration timestamp, void Function() willPresent) {
    // Nothing of this frame is in flight yet, so the host may resize this
    // binding here, or dispose it.
    _beginFrame?.call();
    if (_disposed) return;

    final renderer = _session.renderer;
    _owner.handleBeginFrame(timestamp);
    // A ticker or animation callback may have disposed this binding. There
    // is then nothing left to build or paint, and a renderer the caller owns
    // may already be gone.
    if (_disposed) return;

    final Buffer? painted;
    final wasWalkingTree = _walkingTree;
    _walkingTree = true;
    try {
      painted = _buildLayoutPaint(renderer);
    } finally {
      // Restored rather than cleared: a test may flush a frame from inside
      // another one's walk, and that walk is still on the stack afterwards.
      _walkingTree = wasWalkingTree;
    }

    // Presenting is the last step of a frame: nothing reads the frame or the
    // renderer after it, so the host may resize or dispose both from here.
    final endFrame = _endFrame;
    if (endFrame != null) {
      try {
        endFrame(painted);
      } on Object {
        // The host still shows the frame before this one, so the next frame
        // paints this one again, as after a paint that throws.
        if (painted != null) {
          _owner.pipelineOwner.keepPaintPending(_renderView);
        }
        rethrow;
      }
    } else if (painted != null && renderer != null) {
      willPresent();
      _renderFrame(renderer);
    }
    if (painted != null) {
      _frameCount++;
    }
  }

  /// Ends the binding after a frame failure, without replacing that error.
  void _stopAfterFailure() {
    if (_disposed || _disposing) return;
    if (_walkingTree) {
      // A frame flushed from inside another one's walk: the outer walk still
      // uses the tree, so leave the decision to the outer frame.
      return;
    }
    try {
      dispose();
    } on Object {
      // Restoration is best effort; the frame failure stays primary.
    }
  }

  /// Builds, lays out, and paints the tree for one frame.
  ///
  /// Returns the frame when anything was painted into it.
  Buffer? _buildLayoutPaint(Renderer? renderer) {
    _owner.buildScope();

    if (renderer == null) {
      _renderView.updateTerminalSize(_session.width, _session.height);
      _owner.pipelineOwner.flushLayout(
        _renderView,
        _renderView.terminalConstraints,
      );
      _session.updateMouseCursor(_owner.mouseCursor);
      return null;
    }

    final buf = renderer.nextBuffer;

    _renderView.updateTerminalSize(buf.width, buf.height);
    _owner.pipelineOwner.flushLayout(
      _renderView,
      _renderView.terminalConstraints,
    );

    _session.updateMouseCursor(_owner.mouseCursor);

    final painted = _owner.pipelineOwner.flushPaint(_renderView, (root) {
      buf.clear(_clearColor);
      final canvas = createTuiCanvas();
      final resolution = _session.pixelResolution;
      root.paint(
        PaintingContext(
          canvas,
          cellMetrics: TerminalCellMetrics(
            columns: buf.width,
            rows: buf.height,
            pixelWidth: resolution?.width,
            pixelHeight: resolution?.height,
          ),
        ),
        Offset.zero,
      );
      commitTuiCanvas(buf, canvas);
    });

    return painted ? buf : null;
  }

  /// Throws a [StateError] naming [method] while [isWalkingTree] is true.
  ///
  /// Hosts call this before they change anything, so a refused call leaves
  /// the app exactly as it was.
  @internal
  void checkNotWalkingTree(String method) {
    if (isWalkingTree) {
      throw StateError(
        '$method cannot be called while the tree is being mounted, built, '
        'laid out, or painted, which includes build and the State lifecycle '
        'methods. Call it from an event handler, a timer, or an animation '
        'callback instead.',
      );
    }
  }

  /// Flush one frame synchronously in integration tests.
  @visibleForTesting
  void debugFlushFrame([Duration timestamp = Duration.zero]) {
    _scheduler.debugFlushFrame(timestamp);
  }

  /// Whether the scheduler has a pending frame in integration tests.
  @visibleForTesting
  bool get debugHasScheduledFrame => _scheduler.hasScheduledFrame;

  /// Frames this binding has painted and presented since construction.
  ///
  /// A frame is presented by a native render, or by the host's end-of-frame
  /// callback when the binding was built with one.
  ///
  /// Deliberate: a headless renderer paints without any observable side
  /// effect, so drive mode and integration tests need a repaint signal that
  /// does not depend on diffing two captured frames.
  @visibleForTesting
  int get debugFrameCount => _frameCount;

  /// Dispose this binding and every owned lifecycle object.
  ///
  /// Safe from an event handler, a timer, or a ticker or animation callback,
  /// including one running inside a frame. Throws [StateError] before
  /// anything is torn down when called while the tree is being mounted,
  /// built, laid out, or painted, which includes `build` and the `State`
  /// lifecycle methods a rebuild runs: the tree cannot be torn down under the
  /// walk that is using it. The binding then keeps running.
  void dispose() {
    if (_disposed || _disposing) {
      return;
    }
    checkNotWalkingTree('TuiBinding.dispose()');
    _disposing = true;
    final failures = FirstErrorRecorder();
    final root = _root;
    try {
      failures.attempt(_scheduler.dispose);
      if (root != null) {
        failures.attempt(
          () => WidgetInspectorService.instance.unregisterRoot(root),
        );
        failures.attempt(root.unmount);
      }
      failures.attempt(() => _owner.clearRootRenderObject(_renderView));
      failures.attempt(
        () => _inputDispatcher
          ..setEventDispatch(null)
          ..setHandlerFailure(null),
      );
      failures.attempt(_owner.clearRenderer);
      failures.attempt(_owner.dispose);
      failures.attempt(_session.close);
    } finally {
      _root = null;
      _disposed = true;
      _disposing = false;
    }

    failures.rethrowFirst();
  }

  /// Resize the renderer and schedule a frame if dimensions changed.
  ///
  /// Throws [StateError] before anything changes when called while the tree
  /// is being mounted, built, laid out, or painted.
  void handleResize(int width, int height) {
    if (_disposed || _disposing) {
      return;
    }
    checkNotWalkingTree('TuiBinding.handleResize()');
    if (_session.resize(width, height)) {
      // The renderer dropped its frame along with the old size. A second
      // resize can restore the size the tree was last laid out at before any
      // frame runs, and then nothing in the tree is dirty, so ask for the
      // paint here rather than leaving it to layout.
      _renderView.markNeedsPaint();
      _scheduler.scheduleFrame();
    }
  }

  /// Rebuild the mounted tree and force a full layout and paint pass.
  ///
  /// Call this once a hot-reload `reloadSources` request has succeeded. Only
  /// the existing element and render graphs are re-run: the renderer, terminal
  /// session, input drivers, and every native handle stay exactly as they are.
  ///
  /// A failing `State.reassemble()` never costs the reload its rebuild or its
  /// repaint: it is reported to the zone this call began in, the same way a
  /// failing ticker tick or change-notifier listener is. Rethrowing here would
  /// abort the repaint and would be indistinguishable, at the hot-reload
  /// service extension, from the disposal race that reports "not reassembled".
  void reassemble() {
    if (_disposed || _disposing) {
      return;
    }
    final reportingZone = Zone.current;
    try {
      _owner.reassemble();
    } on Object catch (error, stackTrace) {
      reportingZone.handleUncaughtError(error, stackTrace);
    }
    // Not redundant with the rebuild above. A reloaded `performLayout` or
    // `paint` body changes no widget configuration, so every value-equality
    // render setter declines to mark anything dirty and the frame would paint
    // nothing new. One mark on the render root is enough: `flushLayout` and
    // `flushPaint` re-walk the whole tree from there.
    _renderView.markNeedsLayout();
  }
}
