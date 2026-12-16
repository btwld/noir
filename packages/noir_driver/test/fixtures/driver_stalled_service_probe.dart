import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

// A responsive VM-service peer with deliberately pending or malformed RPCs.
// Shutdown tests can also leave it alive after acknowledging quit, reject the
// request, or let it end by itself soon after it is ready. Every quit request
// is reported on stdout so a test can count them, and so is the parent-loss
// channel on request.
void main(List<String> arguments) {
  if (arguments.contains('--print-parent')) {
    stdout.writeln('parent: ${Platform.environment['NOIR_DRIVE_PARENT']}');
  }
  if (arguments.contains('--malformed-output')) {
    // `out` and `err`, each followed by a byte that is never valid UTF-8,
    // then enough output on both streams to fill a pipe nobody drains.
    stdout.add([0x6f, 0x75, 0x74, 0xff, 0x0a]);
    stderr.add([0x65, 0x72, 0x72, 0xfe, 0x0a]);
    final filler = '${'x' * 1023}\n' * 256;
    stdout.write(filler);
    stderr.write(filler);
    stdout.writeln('output done');
  }
  final keepAlive = Timer.periodic(const Duration(seconds: 1), (_) {});
  var infoRequests = 0;
  registerExtension('ext.noir.driver.info', (_, _) async {
    final first = infoRequests++ == 0;
    if (first && arguments.contains('--delayed-ready')) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (first && arguments.contains('--exit-after-ready')) {
      keepAlive.cancel();
      Timer(const Duration(milliseconds: 200), () => exit(7));
    }
    final frames = arguments.contains('--malformed-info') ? '1' : 1;
    return ServiceExtensionResponse.result(
      jsonEncode({
        'type': 'Success',
        'width': 80,
        'height': 24,
        'frames': frames,
      }),
    );
  });
  registerExtension('ext.noir.driver.waitStable', (_, _) {
    if (arguments.contains('--malformed-stable')) {
      return Future.value(
        ServiceExtensionResponse.result(
          jsonEncode({'type': 'Success', 'stable': 'yes', 'frames': 1}),
        ),
      );
    }
    return Completer<ServiceExtensionResponse>().future;
  });
  registerExtension(
    'ext.noir.driver.sendBytes',
    (_, _) => Completer<ServiceExtensionResponse>().future,
  );
  registerExtension('ext.noir.driver.quit', (_, _) async {
    stdout.writeln('quit requested');
    if (arguments.contains('--fail-quit')) {
      return ServiceExtensionResponse.error(-32000, 'quit rejected');
    }
    if (arguments.contains('--ignore-quit')) {
      stdout.writeln('quit acknowledged');
      return ServiceExtensionResponse.result('{"type":"Success"}');
    }
    keepAlive.cancel();
    Timer(const Duration(milliseconds: 100), () => exit(0));
    return ServiceExtensionResponse.result('{"type":"Success"}');
  });
}
