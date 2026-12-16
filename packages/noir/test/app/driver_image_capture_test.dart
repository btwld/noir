import 'dart:typed_data';

import 'package:noir/noir.dart';
import 'package:noir/src/app/driver.dart';
import 'package:noir/src/core/buffer.dart' show debugResolveBufferCharacters;
import 'package:test/test.dart';

void main() {
  test('drive cell capture publishes source-correct block image colors', () {
    final image = TerminalImage.fromRgba(
      Uint8List.fromList([255, 0, 0, 255, 0, 255, 0, 255]),
      pixelWidth: 2,
      pixelHeight: 1,
      rowStride: 8,
    );
    addTearDown(image.dispose);
    final host = DriverHost.create(width: 4, height: 2);
    addTearDown(host.dispose);
    host.binding
      ..runApp(
        Image(
          image: image,
          width: 4,
          height: 2,
          fit: ImageFit.fill,
          protocol: ImageProtocol.kitty,
        ),
      )
      ..debugFlushFrame();

    final capture = host.capture(format: DriverCaptureFormat.cells);
    expect(capture['lines'], ['████', '████']);
    final rows = (capture['rows']! as List<Object?>)
        .cast<Map<String, Object?>>();
    for (final row in rows) {
      for (final channel in ['fg', 'bg']) {
        expect(row[channel], [
          '#ff0000ff',
          '#ff0000ff',
          '#00ff00ff',
          '#00ff00ff',
        ]);
      }
    }
  });

  test('each image frame is materialized by a renderer of its own', () {
    final image = TerminalImage.fromRgba(
      Uint8List.fromList([255, 0, 0, 255, 0, 255, 0, 255]),
      pixelWidth: 2,
      pixelHeight: 1,
      rowStride: 8,
    );
    addTearDown(image.dispose);
    final host = DriverHost.create(width: 4, height: 2);
    addTearDown(host.dispose);
    final renderer = host.binding.renderer!;
    host.binding
      ..runApp(
        Image(
          image: image,
          width: 4,
          height: 2,
          fit: ImageFit.fill,
          protocol: ImageProtocol.kitty,
        ),
      )
      ..debugFlushFrame();

    final first = host.debugImageFrame!;
    expect(host.capture()['lines'], ['████', '████']);

    host.binding
      ..reassemble()
      ..debugFlushFrame();
    final second = host.debugImageFrame!;
    expect(second, isNot(same(first)));
    expect(
      () => first.nextBuffer,
      throwsStateError,
      reason: 'the previous frame and the bytes its render kept are released',
    );
    expect(host.info()['frames'], 2);
    expect(host.capture()['lines'], ['████', '████']);

    // A resize to the size already shown repaints nothing, so the image
    // frame must stay presented.
    host.resize(4, 2);
    expect(host.debugImageFrame, same(second));
    expect(host.capture()['lines'], ['████', '████']);

    final resized = host.resize(6, 2);
    expect(host.debugImageFrame, isNull);
    expect(resized['width'], 6);
    host.binding.debugFlushFrame();
    expect(host.debugImageFrame, isNotNull);
    // The root fills the terminal, so the image now spans six cells.
    expect(host.capture()['lines'], ['██████', '██████']);

    expect(
      debugResolveBufferCharacters(renderer.debugCurrentBuffer),
      isNot(contains('█')),
      reason: 'the binding renderer never renders, so its sink stays empty',
    );
  });
}
