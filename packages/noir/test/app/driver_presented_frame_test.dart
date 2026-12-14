import 'dart:typed_data';

import 'package:noir/noir.dart';
import 'package:noir/noir_low_level.dart';
import 'package:noir/src/app/app.dart' show mountTuiAppForTesting;
import 'package:noir/src/app/driver.dart';
import 'package:noir/src/core/buffer.dart' show debugResolveBufferCell;
import 'package:test/test.dart';

/// A capture reads the last frame the host presented, never one a failed
/// frame left half painted: its cells, cursor, image, and frame count change
/// together, only when a frame is presented.
void main() {
  test('a paint that throws leaves the last presented frame', () async {
    final host = DriverHost.create(width: 12, height: 3);
    addTearDown(host.dispose);
    final scene = _SceneController();
    addTearDown(scene.dispose);
    final app = mountTuiAppForTesting(
      host.binding,
      _Scene(scene),
      exitCodeSink: (_) {},
    );
    addTearDown(app.dispose);
    host.binding.debugFlushFrame();
    // Autofocus lands after the first frame and shows the caret in the next.
    await Future<void>.delayed(Duration.zero);
    host.binding.debugFlushFrame(const Duration(milliseconds: 8));
    final good = host.capture(format: DriverCaptureFormat.cells);
    expect(good['lines'], ['last good', 'ab', '']);
    final frames = host.info()['frames']! as int;
    final goodCursor = good['cursor']! as Map<String, Object?>;
    expect(goodCursor['visible'], isTrue);
    expect(goodCursor['x'], 2);

    // The failing frame types into the field, which moves the caret, and
    // then a paint throws.
    scene
      ..label = 'half painted'
      ..field.text = 'abcdef'
      ..failPaint = true;
    expect(
      () => host.binding.debugFlushFrame(const Duration(milliseconds: 16)),
      throwsA(same(scene.paintError)),
    );

    final after = host.capture(format: DriverCaptureFormat.cells);
    expect(after['lines'], good['lines']);
    expect(after['rows'], good['rows']);
    expect(after['cursor'], goodCursor);
    expect(host.info()['frames'], frames);

    scene
      ..label = 'next'
      ..failPaint = false;
    host.binding.debugFlushFrame(const Duration(milliseconds: 32));
    final next = host.capture();
    expect(next['lines'], ['next', 'abcdef', '']);
    expect((next['cursor']! as Map<String, Object?>)['x'], 6);
    expect(host.info()['frames'], frames + 1);
  });

  test('a paint that throws leaves a presented image frame', () {
    final image = _image();
    addTearDown(image.dispose);
    final host = DriverHost.create(width: 4, height: 2);
    addTearDown(host.dispose);
    final scene = _SceneController()..image = image;
    addTearDown(scene.dispose);
    host.binding
      ..runApp(_Scene(scene))
      ..debugFlushFrame();
    final shown = host.debugImageFrame;
    expect(shown, isNotNull);
    expect(host.capture()['lines'], ['████', '████']);

    scene
      ..image = null
      ..label = 'text'
      ..failPaint = true;
    expect(
      () => host.binding.debugFlushFrame(const Duration(milliseconds: 16)),
      throwsA(same(scene.paintError)),
    );
    expect(host.debugImageFrame, same(shown));
    expect(host.capture()['lines'], ['████', '████']);
    expect(host.info()['frames'], 1);

    scene.failPaint = false;
    host.binding.debugFlushFrame(const Duration(milliseconds: 32));
    expect(host.debugImageFrame, isNull);
    expect(host.capture()['lines'], ['text', 'ab']);
    expect(host.info()['frames'], 2);
  });

  test('a frame that fails to present leaves the last presented frame', () {
    final renderers = _Renderers();
    final image = _image();
    addTearDown(image.dispose);
    final host = DriverHost.create(
      width: 4,
      height: 2,
      createFrameRenderer: renderers.create,
    );
    addTearDown(host.dispose);
    final scene = _SceneController()..label = 'text';
    addTearDown(scene.dispose);
    host.binding
      ..runApp(_Scene(scene))
      ..debugFlushFrame();
    final text = host.capture(format: DriverCaptureFormat.cells);
    expect(text['lines'], ['text', 'ab']);

    // The image frame paints, but its own renderer cannot be created.
    final failure = StateError('no renderer');
    renderers.failNext = failure;
    scene.image = image;
    expect(
      () => host.binding.debugFlushFrame(const Duration(milliseconds: 16)),
      throwsA(same(failure)),
    );
    expect(host.debugImageFrame, isNull);
    expect(host.capture(format: DriverCaptureFormat.cells), text);
    expect(host.info()['frames'], 1);

    // The repaint the failed frame still owes presents the image.
    host.binding.debugFlushFrame(const Duration(milliseconds: 32));
    final shown = host.debugImageFrame;
    expect(shown, isNotNull);
    expect(host.capture()['lines'], ['████', '████']);
    expect(host.info()['frames'], 2);

    // An image-to-text frame at a size the host has not presented yet
    // needs a new copy, which cannot be created either.
    host.binding.handleResize(5, 2);
    scene.image = null;
    renderers.failNext = failure;
    expect(
      () => host.binding.debugFlushFrame(const Duration(milliseconds: 48)),
      throwsA(same(failure)),
    );
    expect(host.debugImageFrame, same(shown));
    expect(host.capture()['lines'], ['████', '████']);
    expect(host.info()['width'], 4);
    expect(host.info()['frames'], 2);

    host.binding.debugFlushFrame(const Duration(milliseconds: 64));
    expect(host.debugImageFrame, isNull);
    expect(host.capture()['lines'], ['text', 'ab']);
    expect(host.info()['width'], 5);
    expect(host.info()['frames'], 3);
  });

  test('ordinary frames reuse one presented copy until the size changes', () {
    final renderers = _Renderers();
    final host = DriverHost.create(
      width: 12,
      height: 3,
      createFrameRenderer: renderers.create,
    );
    addTearDown(host.dispose);
    final scene = _SceneController();
    addTearDown(scene.dispose);
    host.binding
      ..runApp(_Scene(scene))
      ..debugFlushFrame();
    final copy = host.debugPresentedFrame;
    for (var frame = 1; frame <= 5; frame++) {
      scene.label = 'frame $frame';
      host.binding.debugFlushFrame(Duration(milliseconds: 16 * frame));
      expect(host.capture()['lines'], ['frame $frame', 'ab', '']);
    }
    expect(host.debugPresentedFrame, same(copy));
    expect(renderers.created, 1);

    host.resize(12, 3);
    expect(host.debugPresentedFrame, same(copy));
    expect(host.capture()['lines'], ['frame 5', 'ab', '']);

    host.resize(10, 2);
    expect(renderers.created, 2);
    expect(host.debugPresentedFrame, isNot(same(copy)));
    expect(() => copy.nextBuffer, throwsStateError);
    expect(host.capture()['lines'], ['', '']);
  });

  test(
    'a blank resized frame shows no caret from the frame before it',
    () async {
      final host = DriverHost.create(width: 12, height: 3);
      addTearDown(host.dispose);
      final scene = _SceneController();
      addTearDown(scene.dispose);
      final app = mountTuiAppForTesting(
        host.binding,
        _Scene(scene),
        exitCodeSink: (_) {},
      );
      addTearDown(app.dispose);
      host.binding.debugFlushFrame();
      await Future<void>.delayed(Duration.zero);
      host.binding.debugFlushFrame(const Duration(milliseconds: 8));
      final shown = host.capture();
      final caret = shown['cursor']! as Map<String, Object?>;
      expect(caret, containsPair('visible', true));
      expect(caret, containsPair('x', 2));
      expect(caret, containsPair('y', 1));
      final frames = host.info()['frames']! as int;

      // A resize to the size already shown keeps the presented frame, caret
      // and all.
      host.resize(12, 3);
      expect(host.capture(), shown);

      void expectNoCaretOutside(Map<String, Object?> capture) {
        final cursor = capture['cursor']! as Map<String, Object?>;
        expect(cursor.keys, caret.keys, reason: 'the cursor keeps its fields');
        if (cursor['visible'] == true) {
          expect(cursor['x']! as int, lessThan(capture['width']! as int));
          expect(cursor['y']! as int, lessThan(capture['height']! as int));
        }
      }

      final resized = host.resize(1, 1);
      expect(resized['frames'], frames);
      final blank = host.capture();
      expect(blank['lines'], ['']);
      expect(blank['cursor'], containsPair('visible', false));
      expectNoCaretOutside(blank);

      // The repaint the resize owes fails, so the blank frame stays.
      scene.failPaint = true;
      expect(
        () => host.binding.debugFlushFrame(const Duration(milliseconds: 16)),
        throwsA(same(scene.paintError)),
      );
      expect(host.capture(), blank);
      expect(host.info()['frames'], frames);

      // The recovered repaint presents its own frame and the caret the
      // binding placed for it.
      scene.failPaint = false;
      host.binding.debugFlushFrame(const Duration(milliseconds: 32));
      expect(host.info()['frames'], frames + 1);
      final recovered = host.capture();
      expect(recovered['lines'], ['l']);
      final placed = host.binding.buildOwner.cursorController;
      expect(recovered['cursor'], containsPair('visible', placed.isVisible));
      expect(recovered['cursor'], containsPair('x', placed.x));
      expect(recovered['cursor'], containsPair('y', placed.y));

      // Growing back to the original size shows no caret until the owed
      // repaint presents the field's again.
      host.resize(12, 3);
      expect(host.capture()['cursor'], containsPair('visible', false));
      expectNoCaretOutside(host.capture());
      host.binding.debugFlushFrame(const Duration(milliseconds: 48));
      expect(host.info()['frames'], frames + 2);
      expect(host.capture(), shown);
    },
  );

  test('a resize whose copy cannot be created changes nothing', () {
    final renderers = _Renderers();
    final host = DriverHost.create(
      width: 12,
      height: 3,
      createFrameRenderer: renderers.create,
    );
    addTearDown(host.dispose);
    final scene = _SceneController();
    addTearDown(scene.dispose);
    host.binding
      ..runApp(_Scene(scene))
      ..debugFlushFrame();
    final before = host.capture(format: DriverCaptureFormat.cells);

    final failure = StateError('no renderer');
    renderers.failNext = failure;
    expect(() => host.resize(8, 2), throwsA(same(failure)));
    expect(host.binding.renderer!.nextBuffer.width, 12);
    expect(host.binding.debugHasScheduledFrame, isFalse);
    expect(host.capture(format: DriverCaptureFormat.cells), before);
    expect(host.info()['frames'], 1);
  });

  test('the presented copy holds the painted cells exactly', () {
    final host = DriverHost.create(width: 16, height: 2);
    addTearDown(host.dispose);
    host.binding
      ..runApp(
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: 'go',
                uri: Uri.parse('https://example.com/'),
                style: const TextStyle(
                  color: Color.cyan,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const TextSpan(
                text: ' 👍🏽 漢字 ',
                style: TextStyle(
                  color: Color(1, 0.5, 0.25, 0.5),
                  backgroundColor: Color(0.2, 0.4, 0.6, 0.5),
                ),
              ),
              const TextSpan(text: 'e\u0301'),
            ],
          ),
        ),
      )
      ..debugFlushFrame();
    final painted = host.binding.renderer!.nextBuffer;
    final copy = host.debugPresentedFrame.nextBuffer;
    final paintedCells = painted.getDirectAccess();
    final copyCells = copy.getDirectAccess();
    expect(copy.width, painted.width);
    expect(copy.height, painted.height);
    for (var y = 0; y < painted.height; y++) {
      for (var x = 0; x < painted.width; x++) {
        final at = 'cell ($x, $y)';
        expect(
          debugResolveBufferCell(copy, y * copy.width + x),
          debugResolveBufferCell(painted, y * painted.width + x),
          reason: at,
        );
        expect(
          copyCells.getForeground(x, y),
          paintedCells.getForeground(x, y),
          reason: at,
        );
        expect(
          copyCells.getBackground(x, y),
          paintedCells.getBackground(x, y),
          reason: at,
        );
        expect(
          copy.linkForAttributes(copyCells.getAttributes(x, y)),
          painted.linkForAttributes(paintedCells.getAttributes(x, y)),
          reason: at,
        );
        expect(
          copyCells.getAttributes(x, y) & 0xFF,
          paintedCells.getAttributes(x, y) & 0xFF,
          reason: at,
        );
      }
    }
    expect(host.capture()['lines'], ['go 👍🏽 漢字 e\u0301', '']);
  });
}

/// Creates the host's renderers, and fails the next creation on request.
final class _Renderers {
  int created = 0;
  StateError? failNext;

  Renderer create(int width, int height) {
    final error = failNext;
    if (error != null) {
      failNext = null;
      throw error;
    }
    created++;
    return Renderer.create(width, height, testing: true);
  }
}

TerminalImage _image() => TerminalImage.fromRgba(
  Uint8List.fromList([255, 0, 0, 255, 0, 255, 0, 255]),
  pixelWidth: 2,
  pixelHeight: 1,
  rowStride: 8,
);

/// What the scene shows next, and whether its next paint throws.
final class _SceneController extends ChangeNotifier {
  final TextEditingController field = TextEditingController(text: 'ab');
  final StateError paintError = StateError('paint failed');
  String _label = 'last good';
  bool _failPaint = false;
  TerminalImage? _image;

  String get label => _label;
  set label(String value) {
    _label = value;
    notifyListeners();
  }

  bool get failPaint => _failPaint;
  set failPaint(bool value) {
    _failPaint = value;
    notifyListeners();
  }

  TerminalImage? get image => _image;
  set image(TerminalImage? value) {
    _image = value;
    notifyListeners();
  }

  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }
}

class _Scene extends StatefulWidget {
  const _Scene(this.controller);

  final _SceneController controller;

  @override
  State<_Scene> createState() => _SceneState();
}

class _SceneState extends State<_Scene> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final image = controller.image;
    if (image != null) {
      return Image(
        image: image,
        width: 4,
        height: 2,
        fit: ImageFit.fill,
        protocol: ImageProtocol.kitty,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(controller.label),
        TextInput(controller: controller.field, autofocus: true),
        _Thrower(fail: controller.failPaint, error: controller.paintError),
      ],
    );
  }
}

/// Throws [error] from its paint while [fail] is true, after the widgets
/// above it have painted.
class _Thrower extends RenderObjectWidget {
  const _Thrower({required this.fail, required this.error});

  final bool fail;
  final StateError error;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderThrower(error, fail: fail);

  @override
  void updateRenderObject(BuildContext context, _RenderThrower renderObject) {
    renderObject.fail = fail;
  }
}

class _RenderThrower extends RenderBox {
  _RenderThrower(this.error, {required bool fail}) : _fail = fail;

  final StateError error;
  bool _fail;

  bool get fail => _fail;
  set fail(bool value) {
    if (_fail == value) return;
    _fail = value;
    markNeedsPaint();
  }

  @override
  void performBoxLayout(BoxConstraints constraints) {
    size = Size(constraints.maxWidth ?? 0, 0);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_fail) throw error;
  }
}
