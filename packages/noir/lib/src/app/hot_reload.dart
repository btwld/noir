import 'dart:convert';
import 'dart:developer' as developer;

import 'package:meta/meta.dart';

import 'app.dart';

/// VM-service method a hot-reload driver calls after `reloadSources` succeeds.
const String _reassembleMethod = 'ext.noir.reassemble';

/// The app the registered handler rebuilds. Last registration wins, and a
/// disposed app releases itself, so the registry never keeps one alive.
TuiApp? _hotReloadApp;

/// Whether this isolate already owns [_reassembleMethod].
///
/// `dart:developer.registerExtension` throws on a duplicate method name, and
/// an isolate can host several apps over its lifetime, so registration is
/// separated from the app it targets.
bool _extensionRegistered = false;

/// Apps that have been disposed. Weak, so it keeps none of them alive.
final Expando<bool> _disposedApps = Expando<bool>('disposed TuiApp');

/// Registers a VM-service extension handler; `dart:developer` in production.
@internal
typedef HotReloadExtensionRegistrar =
    void Function(String method, developer.ServiceExtensionHandler handler);

/// Lets a hot-reload driver rebuild [app] over the VM service.
///
/// [runTuiApp] registers this automatically. Custom hosts that mount a
/// [TuiApp] themselves can call it with that handle. After a driver's
/// `reloadSources` request succeeds, invoking the `ext.noir.reassemble`
/// service extension calls [TuiApp.reassemble], so edited `build()`,
/// `performLayout`, and `paint` bodies show up on the next frame without
/// restarting the process or recreating any native resource.
///
/// ```dart
/// void main() => runTuiApp(const CounterApp());
/// ```
///
/// Calling this again replaces the target app; the underlying registration
/// happens only once per isolate. Disposing the target app releases it, and
/// the extension then reports that nothing was reassembled. Registration is
/// all or nothing: if the VM refuses the extension, the error propagates and
/// the previous target stays in place. Throws [StateError] for a disposed
/// [app]. Shipping the call is harmless: without a running VM service — an
/// ahead-of-time build, for instance — nothing can invoke the extension.
///
/// Source changes the Dart VM cannot swap into a live isolate still need a
/// restart: `main()` bodies, `initState` bodies for already-mounted state,
/// signatures referenced by frames on the stack, enum-to-class conversions,
/// and any change to the bundled OpenTUI native library. Override
/// `State.reassemble()` to re-derive whatever an `initState` body computed
/// from code the reload may have just changed.
void registerHotReloadExtension(TuiApp app) =>
    registerHotReloadExtensionWith(app, developer.registerExtension);

/// [registerHotReloadExtension] with an injected [register] for tests.
@internal
@visibleForTesting
void registerHotReloadExtensionWith(
  TuiApp app,
  HotReloadExtensionRegistrar register,
) {
  if (_disposedApps[app] ?? false) {
    throw StateError('Cannot register a disposed TuiApp for hot reload.');
  }
  if (!_extensionRegistered) {
    // Mark the registration only once the VM has accepted it, so a refused
    // registration leaves the registry exactly as it was.
    register(_reassembleMethod, _handleReassemble);
    _extensionRegistered = true;
  }
  _hotReloadApp = app;
}

/// Records that [app] is disposed and forgets it if it is the current target.
///
/// Called by [TuiApp.dispose]. A different, newer target is left in place.
@internal
void releaseHotReloadApp(TuiApp app) {
  _disposedApps[app] = true;
  if (identical(_hotReloadApp, app)) {
    _hotReloadApp = null;
  }
}

/// The app a reassemble request would rebuild, for tests.
@internal
@visibleForTesting
TuiApp? get debugHotReloadTarget => _hotReloadApp;

/// Runs the reassemble handler without a VM service, for tests.
@internal
@visibleForTesting
Future<developer.ServiceExtensionResponse> debugReassembleForTesting() =>
    _handleReassemble(_reassembleMethod, const <String, String>{});

/// Forgets the isolate's registration, for tests that exercise it.
@internal
@visibleForTesting
void debugResetHotReloadRegistrationForTesting() {
  _extensionRegistered = false;
}

Future<developer.ServiceExtensionResponse> _handleReassemble(
  String method,
  Map<String, String> parameters,
) async {
  // A disposed app has already released itself, so a target is always live.
  // A disposal racing a reload therefore reports `reassembled: false` here,
  // rather than failing the request.
  final app = _hotReloadApp;
  var reassembled = false;
  if (app != null) {
    app.reassemble();
    reassembled = true;
  }
  return developer.ServiceExtensionResponse.result(
    jsonEncode(<String, Object?>{
      'type': 'Success',
      'reassembled': reassembled,
    }),
  );
}
