/// A flutter_driver-style client for a Noir app running in drive mode.
///
/// [NoirDriver.launch] starts any Noir entry point as an ordinary Dart process
/// with `NOIR_DRIVE=1` and a VM service, then talks to it only over
/// `ext.noir.driver.*`. The app paints into OpenTUI's non-terminal testing
/// renderer, so this needs no TTY, no raw mode, and no change to the app.
///
/// ```dart
/// final driver = await NoirDriver.launch('example/counter.dart');
/// await driver.clickLocator(const DriverLocator.byKey('increment'));
/// print((await driver.capture()).lines.join('\n'));
/// await driver.quit();
/// ```
///
/// [waitForText] polls painted capture rows for a substring. Locator
/// [DriverLocator.byText] matches `Text` / `RichText` source, not those cells.
///
/// `DriverFrameMatchers` asserts on a captured frame and prints it on failure.
///
/// This is a separate package from `noir` so an app never carries a
/// process-control channel in its production dependencies: add `noir_driver`
/// under `dev_dependencies`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vm_service/utils.dart';
import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

import 'ansi_keys.dart';
import 'app_output.dart';
import 'driver_json.dart';
import 'driver_polling.dart';
import 'driver_shutdown.dart';
import 'driver_tree.dart';

/// Polls [frames] until it is greater than [before], or [cap] expires.
///
/// Used after injected input so a continuously animating app does not pay
/// the full `waitStable` timeout. Returns whether a later frame arrived.
///
/// [cap] bounds the whole wait, a pending [frames] response included: once it
/// runs out no further request is issued, and a count that arrives late is
/// not a success. The first probe always goes out, so a zero [cap] still
/// reports a count that is already available. An error from [frames]
/// propagates rather than reading as "no frame".
Future<bool> pollFrameAdvance({
  required Future<int> Function() frames,
  required int before,
  Duration cap = defaultSettle,
  Future<void> Function(Duration duration) delay = pollDelay,
}) async {
  final deadline = PollDeadline(cap);
  while (true) {
    var abandoned = false;
    final count = await deadline.bound(
      frames(),
      onExpired: () {
        abandoned = true;
        return before;
      },
    );
    if (count > before) {
      return true;
    }
    if (abandoned || deadline.isExpired) {
      return false;
    }
    await deadline.pause(const Duration(milliseconds: 10), delay: delay);
    if (deadline.isExpired) {
      return false;
    }
  }
}

/// Waits for the driven app's extensions and its first painted frame.
///
/// Registration precedes the scheduled initial layout, so a successful service
/// response alone does not make capture or pointer locators ready. [timeout]
/// bounds both registration and the wait for a positive frame count.
Future<void> awaitDriverReady({
  required Future<int> Function() frames,
  required Duration timeout,
  Future<void> Function(Duration duration) delay = pollDelay,
}) async {
  final deadline = PollDeadline(timeout);
  Never timedOut() => throw TimeoutException(
    'The driven app did not paint its first frame',
    timeout,
  );
  while (true) {
    try {
      final count = await deadline.bound(frames(), onExpired: timedOut);
      if (count > 0) return;
      if (deadline.isExpired) {
        timedOut();
      }
    } on RPCError catch (error) {
      if (error.code != _methodNotFound || deadline.isExpired) {
        rethrow;
      }
    }
    if (!deadline.isExpired) {
      await deadline.pause(const Duration(milliseconds: 50), delay: delay);
    }
    if (deadline.isExpired) {
      timedOut();
    }
  }
}

/// Polls [capture] until a painted row contains [text], then returns that
/// frame.
///
/// [timeout] bounds the whole wait, a pending [capture] response included:
/// once it runs out no further capture is requested and a late one is not
/// accepted. The first capture is always requested. A [capture] error
/// propagates as itself rather than as a timeout.
Future<DriverFrame> waitForDriverText(
  String text, {
  required Future<DriverFrame> Function() capture,
  Duration timeout = const Duration(seconds: 5),
  Duration pollInterval = const Duration(milliseconds: 50),
}) => pollSnapshots<DriverFrame, DriverFrame>(
  fetch: capture,
  timeout: timeout,
  pollInterval: pollInterval,
  resolve: (frame) => frame.contains(text) ? frame : null,
  onTimeout: (lastFrame) => StateError(
    lastFrame == null
        ? 'Timed out waiting for "$text": no frame was captured within '
              '$timeout.'
        : 'Timed out waiting for "$text". Last frame:\n'
              '${lastFrame.lines.join('\n')}',
  ),
);

/// Whether [error] is the VM service disappearing with the driven isolate.
///
/// After [TuiApp.exit], in-flight input RPCs fail this way. That is the
/// app's exit, not a driver fault. The service reports the exit either as
/// the vanished-service code or, when the socket closes while a request is
/// still outstanding, as a disposed connection. `vm_service` raises the
/// latter with the generic server-error code and the disposed-connection
/// message, so both spellings are accepted. Which one arrives depends on
/// timing.
bool isDrivenServiceGone(Object error) {
  if (error is! RPCError) return false;
  if (error.code == RPCErrorKind.kServiceDisappeared.code) return true;
  if (error.code == RPCErrorKind.kConnectionDisposed.code) return true;
  return error.code == RPCErrorKind.kServerError.code &&
      error.message == RPCErrorKind.kConnectionDisposed.message;
}

/// How long input waits for the app to paint before returning.
///
/// Short on purpose: a key an app ignores paints nothing, and charging every
/// such call a long timeout would make a scripted session crawl.
const Duration defaultSettle = Duration(milliseconds: 100);

/// Drives one Noir app process over its `ext.noir.driver.*` surface.
///
/// Input methods return whether the app painted within their settle window.
/// False means no frame arrived in time — which happens both when the app
/// ignored the input and when it is still working on it — so a following
/// [capture] may still show the pre-input frame. When an app can be slow to
/// respond, either raise `settle` or assert through [waitForText] or
/// [waitFor] rather than a bare [capture].
class NoirDriver {
  NoirDriver._({
    required VmService service,
    required String isolateId,
    required DriverShutdown shutdown,
    required Duration requestTimeout,
  }) : _service = service,
       _isolateId = isolateId,
       _shutdown = shutdown,
       _requestTimeout = requestTimeout;

  /// Starts [entryPoint] in drive mode and connects to its VM service.
  ///
  /// The app starts with `dart run`, which resolves the app's package and
  /// runs its build hooks before the program starts. With [build] false the
  /// app starts as `dart <entryPoint>` does, with no such step, and gets
  /// [entryPoint] as an absolute path, so a file named like a `dart` command
  /// still runs as a file. The app then loads native assets through
  /// `.dart_tool/native_assets.yaml`, the mapping that the package's last
  /// `dart run` or `dart test` wrote, and the files that mapping names must
  /// still exist. From Dart 3.14 each run stages its native assets in a
  /// temporary folder that it deletes when it exits, so keep the default
  /// whenever another run can replace the mapping. Before Dart 3.14,
  /// `dart run` copies native libraries to the same paths in `.dart_tool`
  /// each time, and on Windows that copy fails once this process has loaded
  /// one of them: that is the case [build] false is for.
  ///
  /// [width] and [height] set the emulated terminal size. The child's stdout
  /// and stderr are captured rather than inherited so the driving terminal
  /// stays clean for rendered frames; each line goes to [onAppOutput], which
  /// defaults to a prefixed line on this process's stderr. Bytes that are not
  /// valid UTF-8 arrive as U+FFFD. Both streams are drained until the app
  /// closes them, so the app never blocks writing its output. If
  /// [onAppOutput] throws, the driver stops calling it and reports that first
  /// error, once, to the zone that called [launch], as an uncaught error; a
  /// failure reading the output is reported the same way. Neither affects
  /// what [launch], [quit], or [kill] return or throw. The child's stdin
  /// is a pipe this driver holds open and never writes to: when this process
  /// ends without shutting the app down, the pipe closes and the app shuts
  /// itself down rather than run on with nobody to quit it.
  ///
  /// [timeout] is one budget for process start, connection, isolate discovery,
  /// and the first frame. A failed launch terminates the owned process, then
  /// releases its connection and workspace once it has exited, including
  /// resources that arrive late, through the same path as [quit] and [kill].
  /// [requestTimeout] bounds each later service request, separately from an
  /// input method's frame-settle window. Expiry throws [TimeoutException]; it
  /// does not cancel work already accepted by the app.
  static Future<NoirDriver> launch(
    String entryPoint, {
    int width = 80,
    int height = 24,
    List<String> arguments = const <String>[],
    bool build = true,
    void Function(String line)? onAppOutput,
    Duration timeout = const Duration(seconds: 60),
    Duration requestTimeout = const Duration(seconds: 30),
  }) async {
    if (timeout.isNegative || requestTimeout.isNegative) {
      throw ArgumentError('Driver timeouts must be non-negative.');
    }
    if (width <= 0 || height <= 0) {
      throw ArgumentError('Driver dimensions must be positive.');
    }
    final target = File(entryPoint);
    if (!target.existsSync()) {
      throw ArgumentError.value(entryPoint, 'entryPoint', 'No such file');
    }

    final workspace = Directory.systemTemp.createTempSync('noir_drive_');
    final serviceInfo = File('${workspace.path}/service_info.json');
    final deadline = PollDeadline(timeout);
    final started = Future<Process>.sync(
      () => Process.start(
        Platform.resolvedExecutable,
        <String>[
          if (build) 'run',
          '--enable-vm-service=0',
          '--write-service-info=${serviceInfo.path}',
          // `dart info` would run the CLI's own command.
          if (build) target.path else target.absolute.path,
          ...arguments,
        ],
        environment: <String, String>{
          'NOIR_DRIVE': '1',
          'NOIR_DRIVE_SIZE': '${width}x$height',
          // This driver owns the write end of the app's stdin and never
          // writes to or closes it, so the app reads its end as the driver
          // going away, however this process ends.
          'NOIR_DRIVE_PARENT': 'stdin',
        },
      ),
    );
    DriverShutdown? shutdown;
    VmService? service;
    try {
      final launched = await acquireBeforeDeadline<Process>(
        started,
        deadline: deadline,
        // A start that lands after the deadline is owned only to end it.
        release: (lateProcess) => (_ownProcess(
          lateProcess,
          workspace,
          () => null,
        )..terminate()).closed.then<void>((_) {}),
        operation: 'Starting the driven process',
      );
      final owned = shutdown = _ownProcess(launched, workspace, () => service);
      unawaited(
        drainAppOutput(
          <Stream<List<int>>>[launched.stdout, launched.stderr],
          onAppOutput ?? _reportAppOutput,
          onFailure: Zone.current.handleUncaughtError,
        ),
      );

      final connection = service = await _connect(
        serviceInfo,
        () => owned.hasExited,
        deadline,
      );
      final vm = await deadline.bound(
        connection.getVM(),
        onExpired: () {
          throw TimeoutException('Discovering the driven isolate', timeout);
        },
      );
      final isolateId = vm.isolates!.first.id!;
      final driver = NoirDriver._(
        service: connection,
        isolateId: isolateId,
        shutdown: owned,
        requestTimeout: requestTimeout,
      );
      await driver._awaitDriverSurface(deadline);
      return driver;
    } on Object {
      // Cleanup retains ownership, but may not extend the launch deadline.
      final owned = shutdown;
      if (owned != null) {
        // The connection and workspace are released once the process exits.
        owned.terminate();
      } else {
        // A start that lands late is owned and released by its acquisition.
        // One that fails, now or later, leaves only the workspace behind.
        started
            .then<void>(
              (_) {},
              onError: (Object _) => _deleteWorkspace(workspace),
            )
            .ignore();
      }
      rethrow;
    }
  }

  final VmService _service;
  final String _isolateId;
  final DriverShutdown _shutdown;
  final Duration _requestTimeout;

  /// The emulated terminal size and the frames the app has painted.
  ///
  /// Every request in this class throws [FormatException] naming the
  /// `ext.noir.driver.*` method when its response does not have the shape
  /// that method promises.
  Future<({int width, int height, int frames})> info() async => _parse(
    'info',
    await _call('info'),
    (json) => (
      width: readJson<int>(json, 'width'),
      height: readJson<int>(json, 'height'),
      frames: readJson<int>(json, 'frames'),
    ),
  );

  /// Captures the last rendered frame as text rows plus the cursor.
  Future<DriverFrame> capture() async =>
      _parse('capture', await _call('capture'), DriverFrame.fromJson);

  /// Captures the last rendered frame with per-cell colors and attributes.
  Future<DriverFrame> captureCells() async => _parse(
    'capture',
    await _call('capture', args: <String, Object?>{'format': 'cells'}),
    DriverFrame.fromJson,
  );

  /// Fetches a structured element snapshot, unbounded when depth is omitted.
  Future<DriverTree> tree({int? maxDepth}) async {
    final json = await _call(
      'tree',
      args: maxDepth == null
          ? null
          : <String, Object?>{'maxDepth': '$maxDepth'},
    );
    return _parse('tree', json, DriverTree.fromJson);
  }

  /// Fetches a fresh tree and returns every exact [locator] match.
  Future<List<DriverNode>> findAll(DriverLocator locator) async =>
      (await tree()).findAll(locator);

  /// Fetches a fresh tree and requires exactly one [locator] match.
  Future<DriverNode> find(DriverLocator locator) async =>
      (await tree()).find(locator);

  /// Polls fresh trees until [locator] resolves to exactly one node.
  Future<DriverNode> waitFor(
    DriverLocator locator, {
    Duration timeout = const Duration(seconds: 5),
  }) => waitForDriverLocator(locator, fetchTree: tree, timeout: timeout);

  /// Polls fresh trees until [locator] has no matches.
  Future<void> waitForAbsent(
    DriverLocator locator, {
    Duration timeout = const Duration(seconds: 5),
  }) => waitForAbsentDriverLocator(locator, fetchTree: tree, timeout: timeout);

  /// Waits for the app to stop scheduling frames.
  ///
  /// This is an explicit idle query. Input and resize settle on a later
  /// frame count instead, because a continuously animating app never goes
  /// quiet. Returns false when [timeout] expires first; capture still works.
  /// [timeout] is measured on a monotonic clock and bounds a reply the app
  /// never sends; a negative one is treated as zero.
  Future<bool> waitStable({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final deadline = PollDeadline(timeout);
    final Map<String, dynamic> json;
    try {
      json = await _call(
        'waitStable',
        args: <String, Object?>{
          'timeoutMs': '${deadline.remaining.inMilliseconds}',
        },
        timeout: deadline.remaining,
      );
    } on TimeoutException {
      return false;
    }
    return _parse('waitStable', json, (json) => readJson<bool>(json, 'stable'));
  }

  /// Polls painted capture rows until one contains [text], then returns that frame.
  ///
  /// This is a painted-frame substring wait, not a [DriverLocator.byText]
  /// lookup. Polling is client-side on purpose: the app side stays a small
  /// set of stateless queries, so a driver can define any wait it needs
  /// without growing the extension surface.
  Future<DriverFrame> waitForText(
    String text, {
    Duration timeout = const Duration(seconds: 5),
  }) => waitForDriverText(text, capture: capture, timeout: timeout);

  /// Sends the key [name] and waits up to [settle] for the resulting frame.
  ///
  /// Returns whether a frame arrived. See [defaultSettle] for what a false
  /// return does and does not mean.
  Future<bool> sendKey(String name, {Duration settle = defaultSettle}) =>
      _sendBytes(encodeKey(name), settle);

  /// Types [text] as one UTF-8 byte run and waits up to [settle] for a frame.
  Future<bool> typeText(String text, {Duration settle = defaultSettle}) =>
      _sendBytes(encodeText(text), settle);

  /// Presses and releases [button] at the zero-based cell (x, y).
  Future<bool> click(
    int x,
    int y, {
    DriverMouseButton button = DriverMouseButton.left,
    Duration settle = defaultSettle,
  }) => _sendBytes(encodeClick(x, y, button: button), settle);

  /// Re-resolves [locator], then clicks its current visible hit-tested point.
  Future<bool> clickLocator(
    DriverLocator locator, {
    DriverMouseButton button = DriverMouseButton.left,
    Duration settle = defaultSettle,
  }) async {
    var painted = false;
    await clickDriverLocator(
      locator,
      fetchTree: tree,
      click: (point) async {
        painted = await click(point.x, point.y, button: button, settle: settle);
      },
    );
    return painted;
  }

  /// Sends one wheel notch in [direction] at the zero-based cell (x, y).
  Future<bool> scroll(
    int x,
    int y,
    DriverScrollDirection direction, {
    Duration settle = defaultSettle,
  }) => _sendBytes(encodeScroll(x, y, direction), settle);

  /// Resizes the emulated terminal and reports the applied dimensions.
  Future<({int width, int height})> resize(int width, int height) async {
    final applied = _parse(
      'resize',
      await _call(
        'resize',
        args: <String, Object?>{'width': '$width', 'height': '$height'},
      ),
      (json) => (
        width: readJson<int>(json, 'width'),
        height: readJson<int>(json, 'height'),
        frames: readJson<int>(json, 'frames'),
      ),
    );
    await pollFrameAdvance(frames: _frames, before: applied.frames);
    return (width: applied.width, height: applied.height);
  }

  /// Rebuilds the whole widget tree through `ext.noir.reassemble`.
  Future<bool> reassemble() async {
    final response = await _service
        .callServiceExtension('ext.noir.reassemble', isolateId: _isolateId)
        .timeout(_requestTimeout);
    return response.json?['reassembled'] == true;
  }

  /// Swaps edited sources into the live isolate, then rebuilds the tree.
  ///
  /// A rejected swap leaves the app running on its last good sources, so the
  /// recovery path is to fix the file and reload again.
  ///
  /// With no watcher to judge timestamps, the driver forces recompilation so
  /// the VM cannot skip a stale-timestamped edit and report success anyway.
  Future<({bool reloaded, bool reassembled, String? message})> reload() async {
    final ReloadReport report;
    try {
      report = await _service
          .reloadSources(_isolateId, force: true)
          .timeout(_requestTimeout);
    } on RPCError catch (error) {
      return (
        reloaded: false,
        reassembled: false,
        message: error.details ?? error.message,
      );
    }
    if (report.success != true) {
      return (reloaded: false, reassembled: false, message: '$report');
    }
    final reassembled = await reassemble();
    return (reloaded: true, reassembled: reassembled, message: null);
  }

  /// Waits up to [timeout] for the driven process's exit code.
  ///
  /// Completes once the process has exited and its VM service connection and
  /// temporary workspace are released. Throws [TimeoutException] on expiry
  /// and kills the owned process; release still follows its exit. Use [quit]
  /// to request graceful shutdown, or [kill] to terminate it immediately.
  Future<int> waitForExit({Duration timeout = const Duration(seconds: 10)}) =>
      _shutdown.wait(PollDeadline(timeout));

  /// Asks the app to shut down, then returns its exit code.
  ///
  /// A request that fails means the app cannot acknowledge, so it is killed
  /// instead. Drive mode holds the isolate open with a keep-alive timer, so
  /// waiting on an app that will never quit itself would hang the driver.
  /// [timeout] bounds the request, the exit, and the release of the
  /// connection and workspace together. Throws [TimeoutException] if they
  /// have not finished within that budget; the process is then killed and its
  /// release still follows the exit.
  ///
  /// [quit] and [kill] share one shutdown: a call made while another is in
  /// flight returns the identical future, with that call's budget, and a call
  /// after one finished returns its exit code without sending anything. Only
  /// a shutdown that timed out is not reused, so a later call waits again.
  /// The connection and workspace are released once, after the process
  /// exits; when a release step fails, every other step still runs and the
  /// first failure is what each call reports.
  Future<int> quit({Duration timeout = const Duration(seconds: 10)}) =>
      _shutdown.shutdown(
        timeout,
        request: (deadline) => _call('quit', timeout: deadline.remaining),
      );

  /// Kills the app process, then returns its exit code.
  ///
  /// Kills at once even while a [quit] is in flight, then joins that shutdown
  /// as [quit] describes. Throws [TimeoutException] if exit and release exceed
  /// [timeout].
  Future<int> kill({Duration timeout = const Duration(seconds: 10)}) {
    _shutdown.terminate();
    return _shutdown.shutdown(timeout);
  }

  Future<bool> _sendBytes(List<int> bytes, Duration settle) async {
    final frameBaseline = _parse(
      'sendBytes',
      await _call(
        'sendBytes',
        args: <String, Object?>{'bytes': base64Encode(bytes)},
      ),
      (json) => readJson<int>(json, 'frames'),
    );
    // Wait for a paint, not for the scheduler to go idle. A pulsing app
    // never reports stable. If the input ended the app, the service is
    // gone and there will never be another frame.
    try {
      return await pollFrameAdvance(
        frames: _frames,
        before: frameBaseline,
        cap: settle,
      );
    } on Object catch (error) {
      if (isDrivenServiceGone(error)) {
        return false;
      }
      rethrow;
    }
  }

  Future<int> _frames() async => (await info()).frames;

  Future<Map<String, dynamic>> _call(
    String method, {
    Map<String, Object?>? args,
    Duration? timeout,
  }) async {
    final response = await _service
        .callServiceExtension(
          'ext.noir.driver.$method',
          isolateId: _isolateId,
          args: args,
        )
        .timeout(timeout ?? _requestTimeout);
    final json = response.json;
    if (json == null || json['type'] != 'Success') {
      throw StateError('ext.noir.driver.$method failed: $json');
    }
    return json;
  }

  /// Reads one `ext.noir.driver.[method]` response with [read], naming the
  /// method in the [FormatException] a malformed response throws.
  T _parse<T>(
    String method,
    Map<String, dynamic> json,
    T Function(Map<String, Object?> json) read,
  ) {
    try {
      return read(json);
    } on FormatException catch (error) {
      throw FormatException(
        'ext.noir.driver.$method returned a malformed response: '
        '${error.message}',
        jsonEncode(json),
      );
    }
  }

  Future<void> _awaitDriverSurface(PollDeadline deadline) => awaitDriverReady(
    // Startup owns the launch budget. A deliberately short requestTimeout
    // applies only after launch and must not cut its readiness phase short.
    frames: () async => _parse(
      'info',
      await _call('info', timeout: deadline.remaining),
      (json) => readJson<int>(json, 'frames'),
    ),
    timeout: deadline.remaining,
  );
}

/// One captured drive-mode frame.
class DriverFrame {
  /// Holds the captured rows, optional per-cell detail, and cursor snapshot.
  const DriverFrame({
    required this.width,
    required this.height,
    required this.lines,
    required this.rows,
    required this.cursor,
  });

  /// Reads one `ext.noir.driver.capture` response.
  ///
  /// Throws [FormatException] when [json] is not one.
  factory DriverFrame.fromJson(Map<String, dynamic> json) => DriverFrame(
    width: readJson<int>(json, 'width'),
    height: readJson<int>(json, 'height'),
    lines: readJsonList<String>(json, 'lines'),
    rows: <List<DriverCell>>[
      if (json['rows'] != null)
        for (final (index, row) in readJsonList<Object?>(json, 'rows').indexed)
          _parseRow(jsonObject(row, '"rows"[$index]', json)),
    ],
    cursor: DriverCursor.fromJson(readJsonObject(json, 'cursor')),
  );

  /// Emulated terminal columns.
  final int width;

  /// Emulated terminal rows.
  final int height;

  /// Right-trimmed text of each row.
  final List<String> lines;

  /// Per-cell detail, empty unless the frame came from [NoirDriver.captureCells].
  final List<List<DriverCell>> rows;

  /// Cursor state observed when the frame was captured.
  final DriverCursor cursor;

  /// Whether any row contains [text].
  bool contains(String text) => lines.any((line) => line.contains(text));

  static List<DriverCell> _parseRow(Map<String, Object?> row) {
    final chars = readJsonList<String>(row, 'chars');
    final foregrounds = readJsonList<String>(row, 'fg');
    final backgrounds = readJsonList<String>(row, 'bg');
    final attributes = readJsonList<int>(row, 'attrs');
    if (foregrounds.length != chars.length ||
        backgrounds.length != chars.length ||
        attributes.length != chars.length) {
      throw FormatException(
        'Expected "fg", "bg", and "attrs" to hold one entry per cell',
        row,
      );
    }
    return <DriverCell>[
      for (var x = 0; x < chars.length; x++)
        DriverCell(
          char: chars[x],
          foreground: DriverColor.parse(foregrounds[x]),
          background: DriverColor.parse(backgrounds[x]),
          attributes: attributes[x],
        ),
    ];
  }
}

/// One captured terminal cell.
class DriverCell {
  /// Holds one cell's resolved text, colors, and attribute bits.
  const DriverCell({
    required this.char,
    required this.foreground,
    required this.background,
    required this.attributes,
  });

  /// Resolved cell text; empty for the trailing half of a wide grapheme.
  final String char;

  /// Foreground color.
  final DriverColor foreground;

  /// Background color.
  final DriverColor background;

  /// Raw OpenTUI attribute bits.
  final int attributes;
}

/// Cursor state captured alongside a frame.
class DriverCursor {
  /// Holds the cursor's visibility, position, shape, color, and blink state.
  const DriverCursor({
    required this.visible,
    required this.x,
    required this.y,
    required this.style,
    required this.color,
    required this.blinking,
  });

  /// Reads the `cursor` object of a capture response.
  ///
  /// Throws [FormatException] when [json] is not one.
  factory DriverCursor.fromJson(Map<String, Object?> json) => DriverCursor(
    visible: readJson<bool>(json, 'visible'),
    x: readJson<int>(json, 'x'),
    y: readJson<int>(json, 'y'),
    style: readJson<String>(json, 'style'),
    color: DriverColor.parse(readJson<String>(json, 'color')),
    blinking: readJson<bool>(json, 'blinking'),
  );

  /// Whether the app showed the cursor.
  final bool visible;

  /// Cursor column, zero-based.
  final int x;

  /// Cursor row, zero-based.
  final int y;

  /// Cursor shape name.
  final String style;

  /// Cursor color.
  final DriverColor color;

  /// Whether the cursor blinks.
  final bool blinking;

  @override
  String toString() => visible
      ? 'cursor visible at ($x,$y) style=$style '
            'color=${color.toAnsiHex()} blinking=$blinking'
      : 'cursor hidden';
}

/// An 8-bit-per-channel color parsed from a capture response.
class DriverColor {
  /// Holds one color's channels in the range 0–255.
  const DriverColor(this.red, this.green, this.blue, this.alpha);

  /// Parses `#rrggbb` or `#rrggbbaa`.
  factory DriverColor.parse(String hex) {
    final digits = hex.startsWith('#') ? hex.substring(1) : hex;
    if (digits.length != 6 && digits.length != 8) {
      throw FormatException('Expected 6 or 8 hex digits, received "$hex"');
    }
    int channel(int index) =>
        int.parse(digits.substring(index * 2, index * 2 + 2), radix: 16);
    return DriverColor(
      channel(0),
      channel(1),
      channel(2),
      digits.length == 8 ? channel(3) : 255,
    );
  }

  /// Red channel, 0–255.
  final int red;

  /// Green channel, 0–255.
  final int green;

  /// Blue channel, 0–255.
  final int blue;

  /// Alpha channel, 0–255.
  final int alpha;

  /// Returns `#rrggbb` for this color.
  String toAnsiHex() =>
      '#${red.toRadixString(16).padLeft(2, '0')}'
      '${green.toRadixString(16).padLeft(2, '0')}'
      '${blue.toRadixString(16).padLeft(2, '0')}';
}

const int _methodNotFound = -32601;

void _reportAppOutput(String line) {
  stderr.writeln('[app] $line');
}

/// Waits for the child VM to publish its service URI, then connects to it.
Future<VmService> _connect(
  File serviceInfo,
  bool Function() exited,
  PollDeadline deadline,
) async {
  while (!deadline.isExpired) {
    if (exited()) {
      throw StateError('The app exited before publishing a VM service URI.');
    }
    final uri = _readServiceUri(serviceInfo);
    if (uri != null) {
      return acquireBeforeDeadline(
        vmServiceConnectUri(
          convertToWebSocketUrl(serviceProtocolUrl: uri).toString(),
        ),
        deadline: deadline,
        release: (connection) => connection.dispose(),
        operation: 'Connecting to the driven VM service',
      );
    }
    await deadline.pause(const Duration(milliseconds: 50), delay: pollDelay);
  }
  throw TimeoutException(
    'The app never published ${serviceInfo.path}',
    deadline.budget,
  );
}

/// Owns [process] from here on: killing it ends it, and once it has exited
/// its workspace is deleted and the [connection] it has by then is released.
///
/// The shutdown holds [process], and with it the write end of the app's
/// stdin, until the exit. A collected pipe would close and read as a lost
/// driver on the app's side.
DriverShutdown _ownProcess(
  Process process,
  Directory workspace,
  VmService? Function() connection,
) => DriverShutdown(
  exitCode: process.exitCode,
  terminate: () => process.kill(ProcessSignal.sigkill),
  release: <FutureOr<void> Function()>[
    // Synchronous, so a connection that is slow to close cannot hold it up.
    () => _deleteWorkspace(workspace),
    () => connection()?.dispose(),
  ],
);

Uri? _readServiceUri(File serviceInfo) {
  if (!serviceInfo.existsSync()) {
    return null;
  }
  final contents = serviceInfo.readAsStringSync();
  if (contents.isEmpty) {
    return null;
  }
  try {
    // `--write-service-info` writes `{"uri":"http://host:port/token/"}`.
    final uri = (jsonDecode(contents) as Map<String, Object?>)['uri'];
    return uri is String && uri.isNotEmpty ? Uri.parse(uri) : null;
  } on FormatException {
    // The VM is still writing the file; retry on the next tick.
    return null;
  }
}

void _deleteWorkspace(Directory workspace) {
  try {
    if (workspace.existsSync()) {
      workspace.deleteSync(recursive: true);
    }
  } on FileSystemException {
    // A temp directory that outlives the run is not worth failing over.
  }
}
