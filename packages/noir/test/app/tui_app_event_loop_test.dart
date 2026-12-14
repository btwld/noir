import 'package:noir/noir.dart';
import 'package:noir/noir_low_level.dart';
import 'package:test/test.dart';

import '../helpers/tui_test_app.dart';

void main() {
  test('render-tree pointer hits survive input frames that skip paint', () {
    final hits = <MouseEvent>[];
    final paintLog = <String>[];
    final app = createTuiTestApp(
      PointerListener(
        onPointerDown: hits.add,
        child: _PaintProbe(log: paintLog),
      ),
      width: 8,
      height: 2,
    );

    try {
      app.pumpFrame();

      expect(paintLog, ['paint']);

      app.mockMouse.pressDown(0, 0);
      app.pumpFrame();

      expect(hits, hasLength(1));
      expect(paintLog, [
        'paint',
      ], reason: 'The input-scheduled clean frame must not repaint.');

      app.mockMouse.pressDown(0, 0);

      expect(hits, hasLength(2));
    } finally {
      app.dispose();
    }
  });

  test('a repaint requested during paint schedules and paints a frame', () {
    final paintLog = <String>[];
    final app = createTuiTestApp(
      _PaintProbe(log: paintLog, repaintOnce: true),
      width: 8,
      height: 2,
    );

    try {
      app.pumpFrame();

      expect(paintLog, ['paint']);
      expect(app.binding.buildOwner.pipelineOwner.debugNeedsPaint, isTrue);
      expect(app.binding.debugHasScheduledFrame, isTrue);

      app.pumpFrame();

      expect(paintLog, ['paint', 'paint']);
      expect(app.binding.buildOwner.pipelineOwner.debugNeedsPaint, isFalse);
      expect(app.binding.debugHasScheduledFrame, isFalse);
    } finally {
      app.dispose();
    }
  });
}

class _PaintProbe extends RenderObjectWidget {
  const _PaintProbe({required this.log, this.repaintOnce = false});

  final List<String> log;

  /// Whether the first paint asks for another paint from inside paint.
  final bool repaintOnce;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPaintProbe(log, repaintOnce: repaintOnce);
}

class _RenderPaintProbe extends RenderBox {
  _RenderPaintProbe(this.log, {required bool repaintOnce})
    : _repaintPending = repaintOnce;

  final List<String> log;
  bool _repaintPending;

  @override
  void performBoxLayout(BoxConstraints constraints) {
    size = const Size(2, 1);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    log.add('paint');
    if (_repaintPending) {
      _repaintPending = false;
      markNeedsPaint();
    }
  }
}
