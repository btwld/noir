import 'dart:convert';

import 'package:noir/noir.dart';
import 'package:noir/noir_low_level.dart';
import 'package:noir/src/app/app.dart' show createTuiAppForTesting;
import 'package:noir/src/app/hot_reload.dart'
    show
        debugHotReloadTarget,
        debugReassembleForTesting,
        debugResetHotReloadRegistrationForTesting,
        registerHotReloadExtensionWith;
import 'package:test/test.dart';

void main() {
  TuiApp mountApp() {
    final app = createTuiAppForTesting(TuiBinding(headless: true));
    addTearDown(app.dispose);
    return app;
  }

  test('a disposed target is released and reload reports no rebuild', () async {
    final app = mountApp();
    registerHotReloadExtensionWith(app, (_, _) {});
    expect(debugHotReloadTarget, same(app));

    app.dispose();

    expect(debugHotReloadTarget, isNull);
    expect(await _reassemble(), <String, Object?>{
      'type': 'Success',
      'reassembled': false,
    });
  });

  test('disposing a replaced app keeps the current target', () async {
    final first = mountApp();
    final second = mountApp();
    registerHotReloadExtensionWith(first, (_, _) {});
    registerHotReloadExtensionWith(second, (_, _) {});

    first.dispose();

    expect(debugHotReloadTarget, same(second));
    expect(await _reassemble(), containsPair('reassembled', true));
  });

  test('a failed registration changes nothing and a later call retries', () {
    final previous = mountApp();
    registerHotReloadExtensionWith(previous, (_, _) {});
    // The test registry above counts as registered; start from a clean one.
    debugResetHotReloadRegistrationForTesting();
    final app = mountApp();
    final error = ArgumentError('extension taken');
    expect(
      () => registerHotReloadExtensionWith(app, (_, _) => throw error),
      throwsA(same(error)),
    );
    expect(debugHotReloadTarget, same(previous));

    final registered = <String>[];
    registerHotReloadExtensionWith(app, (method, _) => registered.add(method));
    expect(registered, <String>['ext.noir.reassemble']);
    expect(debugHotReloadTarget, same(app));
  });

  test('a disposed app cannot become the target', () {
    final app = mountApp()..dispose();
    expect(
      () => registerHotReloadExtensionWith(app, (_, _) {}),
      throwsStateError,
    );
    expect(debugHotReloadTarget, isNot(same(app)));
  });
}

Future<Map<String, Object?>> _reassemble() async {
  final response = await debugReassembleForTesting();
  return (jsonDecode(response.result!) as Map).cast<String, Object?>();
}
