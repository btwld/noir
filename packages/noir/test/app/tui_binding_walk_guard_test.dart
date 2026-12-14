import 'package:noir/noir.dart';
import 'package:noir/noir_low_level.dart';
import 'package:noir/src/app/app.dart' show mountTuiAppForTesting;
import 'package:noir/src/app/tui_binding.dart' show createTuiBindingForTesting;
import 'package:test/test.dart';

/// Public teardown, exit, and resize are refused while the tree is being
/// mounted, built, laid out, or painted, before anything changes. The caller
/// sees a [StateError]; the app keeps running and can end normally later.
void main() {
  const phases = <String>['mount', 'build', 'layout', 'paint'];
  final actions =
      <String, void Function(_Fixture fixture, BuildContext context)>{
        'TuiBinding.dispose': (fixture, _) => fixture.binding.dispose(),
        'TuiBinding.handleResize': (fixture, _) =>
            fixture.binding.handleResize(12, 4),
        'TuiApp.exit': (_, context) => TuiApp.exit(context, code: 3),
        'TuiApp.dispose': (_, context) => TuiApp.of(context).dispose(),
      };

  for (final phase in phases) {
    for (final action in actions.entries) {
      test('${action.key} during $phase is refused before mutation', () {
        final fixture = _Fixture();
        final outcomes = <Object?>[];
        var armed = true;
        fixture.mount(
          _Hook(
            phase: phase,
            rebuild: fixture.rebuild,
            onPhase: (context) {
              if (!armed) return;
              armed = false;
              try {
                action.value(fixture, context);
                outcomes.add('completed');
                // ignore: avoid_catching_errors
              } on StateError catch (error) {
                outcomes.add(error);
              }
            },
          ),
        );
        fixture.binding.debugFlushFrame();
        if (phase != 'mount') {
          fixture.rebuild.value++;
          fixture.binding.debugFlushFrame(const Duration(milliseconds: 8));
        }

        expect(outcomes, hasLength(1));
        expect(
          outcomes.single,
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('built, laid out, or painted'),
          ),
        );
        // Nothing changed: the app still paints at its size and can end.
        expect(fixture.exits, isEmpty);
        fixture.binding.debugFlushFrame(const Duration(milliseconds: 16));
        expect(fixture.renderer.nextBuffer.width, 20);
        expect(fixture.renderer.nextBuffer.height, 3);
        fixture.app!.requestExit(5);
        expect(fixture.exits, <int>[5]);
        expect(fixture.unmounts, 1);
      });
    }
  }

  // A host can also walk the tree itself, through the public owners and
  // outside a binding frame; the same calls are refused there.
  final directWalks =
      <String, (String, void Function(_Fixture, void Function()))>{
        'BuildOwner.buildScope': (
          'build',
          (fixture, _) {
            fixture.rebuild.value++;
            fixture.binding.buildOwner.buildScope();
          },
        ),
        'PipelineOwner.flushLayout': (
          'layout',
          (fixture, _) {
            fixture.probe.markNeedsLayout();
            fixture.binding.buildOwner.pipelineOwner.flushLayout(
              fixture.rootRenderObject,
              const BoxConstraints.tight(width: 20, height: 3),
            );
          },
        ),
        'PipelineOwner.flushPaint': (
          'none',
          (fixture, act) {
            fixture.probe.markNeedsPaint();
            fixture.binding.buildOwner.pipelineOwner.flushPaint(
              fixture.rootRenderObject,
              (_) => act(),
            );
          },
        ),
      };
  for (final walk in directWalks.entries) {
    for (final action in actions.entries) {
      test('${action.key} during a direct ${walk.key} is refused before '
          'mutation', () {
        final fixture = _Fixture();
        final outcomes = <Object?>[];
        var armed = false;
        late BuildContext hookContext;
        void act() {
          if (!armed) return;
          armed = false;
          try {
            action.value(fixture, hookContext);
            outcomes.add('completed');
            // ignore: avoid_catching_errors
          } on StateError catch (error) {
            outcomes.add(error);
          }
        }

        final (phase, run) = walk.value;
        fixture.mount(
          _Hook(
            phase: phase,
            rebuild: fixture.rebuild,
            onPhase: (context) {
              hookContext = context;
              act();
            },
            onContext: (context) => hookContext = context,
          ),
        );
        fixture.binding.debugFlushFrame();
        armed = true;
        run(fixture, act);

        expect(outcomes, hasLength(1));
        expect(
          outcomes.single,
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('built, laid out, or painted'),
          ),
        );
        expect(fixture.exits, isEmpty);
        expect(fixture.unmounts, 0, reason: 'the tree was not torn down');
        expect(fixture.renderer.nextBuffer.width, 20);
        fixture.rebuild.value++;
        fixture.binding.debugFlushFrame(const Duration(milliseconds: 16));
        expect(fixture.renderer.nextBuffer.width, 20);
        expect(fixture.renderer.nextBuffer.height, 3);
        fixture.app!.requestExit(5);
        expect(fixture.exits, <int>[5]);
        expect(fixture.unmounts, 1);
      });
    }
  }

  test('a ticker callback may still end the app inside its frame', () {
    final fixture = _Fixture();
    fixture.mount(
      _Hook(
        phase: 'ticker',
        rebuild: fixture.rebuild,
        onPhase: (context) => TuiApp.exit(context, code: 4),
      ),
    );
    fixture.binding.debugFlushFrame();
    fixture.binding.debugFlushFrame(const Duration(milliseconds: 16));
    expect(fixture.exits, <int>[4]);
    expect(fixture.unmounts, 1);
  });
}

final class _Fixture {
  _Fixture() {
    addTearDown(() {
      app?.dispose();
      renderer.dispose();
      rebuild.dispose();
    });
  }

  final Renderer renderer = Renderer.create(20, 3, testing: true)
    ..setAutoFlush(false);
  late final TuiBinding binding = createTuiBindingForTesting(
    width: 20,
    height: 3,
    headless: true,
    renderer: renderer,
  );
  final ValueNotifier<int> rebuild = ValueNotifier<int>(0);
  final List<int> exits = <int>[];
  int unmounts = 0;
  TuiApp? app;

  /// The probe the hook paints with, and the root of its render tree.
  _RenderProbe get probe => _RenderProbe.last!;

  RenderObject get rootRenderObject {
    RenderObject node = probe;
    while (node.parent != null) {
      node = node.parent!;
    }
    return node;
  }

  void mount(_Hook hook) {
    app = mountTuiAppForTesting(
      binding,
      _UnmountProbe(onUnmount: () => unmounts++, child: hook),
      exitCodeSink: exits.add,
      onMounted: (mounted) => app = mounted,
    );
  }
}

class _UnmountProbe extends StatefulWidget {
  const _UnmountProbe({required this.onUnmount, required this.child});

  final void Function() onUnmount;
  final Widget child;

  @override
  State<_UnmountProbe> createState() => _UnmountProbeState();
}

class _UnmountProbeState extends State<_UnmountProbe> {
  @override
  void dispose() {
    widget.onUnmount();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Calls [onPhase] from the named part of the frame.
class _Hook extends StatefulWidget {
  const _Hook({
    required this.phase,
    required this.onPhase,
    required this.rebuild,
    this.onContext,
  });

  final String phase;
  final void Function(BuildContext context) onPhase;
  final Listenable rebuild;
  final void Function(BuildContext context)? onContext;

  @override
  State<_Hook> createState() => _HookState();
}

class _HookState extends State<_Hook> with SingleTickerProviderStateMixin {
  Ticker? _ticker;
  var _mounted = false;

  @override
  void initState() {
    super.initState();
    widget.rebuild.addListener(_rebuild);
    if (widget.phase == 'mount') widget.onPhase(context);
    if (widget.phase == 'ticker') {
      _ticker = createTicker((_) => widget.onPhase(context))..start();
    }
  }

  void _rebuild() => setState(() {});

  @override
  void dispose() {
    widget.rebuild.removeListener(_rebuild);
    _ticker?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    widget.onContext?.call(context);
    // The first build is part of the mount; the frame's build comes after.
    if (widget.phase == 'build' && _mounted) widget.onPhase(context);
    _mounted = true;
    return _Probe(phase: widget.phase, onPhase: () => widget.onPhase(context));
  }
}

class _Probe extends RenderObjectWidget {
  const _Probe({required this.phase, required this.onPhase});

  final String phase;
  final void Function() onPhase;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderProbe(phase, onPhase);

  @override
  void updateRenderObject(BuildContext context, _RenderProbe renderObject) {}
}

class _RenderProbe extends RenderBox {
  _RenderProbe(this.phase, this.onPhase) {
    last = this;
  }

  /// The probe made last, for a test to walk its tree directly.
  static _RenderProbe? last;

  final String phase;
  final void Function() onPhase;

  @override
  void performBoxLayout(BoxConstraints constraints) {
    if (phase == 'layout') onPhase();
    size = Size(constraints.maxWidth ?? 1, 1);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (phase == 'paint') onPhase();
  }
}
