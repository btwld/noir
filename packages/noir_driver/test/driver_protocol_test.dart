@TestOn('vm')
@Tags(['safe-process-spawning'])
library;

import 'dart:async';
import 'dart:convert';

import 'package:noir_driver/noir_driver.dart';
import 'package:test/test.dart';

const _probe = 'test/fixtures/driver_stalled_service_probe.dart';

/// A response the app should never send fails as a [FormatException], and a
/// caller's callback that throws ends a wait with its own error.
void main() {
  group('a malformed capture', () {
    final cases = <String, void Function(Map<String, Object?> json)>{
      'missing width': (json) => json.remove('width'),
      'a string height': (json) => json['height'] = '1',
      'lines that are not a list': (json) => json['lines'] = 'ok',
      'a line that is not a string': (json) => json['lines'] = [1],
      'a missing cursor': (json) => json.remove('cursor'),
      'a cursor x that is not an int': (json) => _cursor(json)['x'] = '0',
      'a cursor color that is not hex': (json) =>
          _cursor(json)['color'] = 'red',
      'a row that is not an object': (json) => json['rows'] = ['row'],
      'a row with fewer colors than cells': (json) =>
          _row(json)['fg'] = ['#ffffffff'],
      'an attribute that is not an int': (json) =>
          _row(json)['attrs'] = ['0', 0],
    };
    for (final MapEntry(key: name, value: mutate) in cases.entries) {
      test('with $name is a FormatException', () {
        expect(DriverFrame.fromJson(_capture()).lines, ['ok']);
        final json = _capture();
        mutate(json);
        expect(() => DriverFrame.fromJson(json), throwsFormatException);
      });
    }
  });

  group('a malformed tree', () {
    final cases = <String, void Function(Map<String, Object?> json)>{
      'a root that is not an object': (json) => json['root'] = 'root',
      'a node without a type': (json) => _root(json).remove('type'),
      'a focus flag that is not a bool': (json) =>
          _root(json)['focused'] = 'no',
      'children that are not a list': (json) => _root(json)['children'] = {},
      'a child that is not an object': (json) => _root(json)['children'] = [1],
      'a hit point with a string x': (json) =>
          _root(json)['hitPoint'] = {'x': '1', 'y': 0},
    };
    for (final MapEntry(key: name, value: mutate) in cases.entries) {
      test('with $name is a FormatException', () {
        expect(DriverTree.fromJson(_tree()).root?.type, 'Root');
        final json = _tree();
        mutate(json);
        expect(() => DriverTree.fromJson(json), throwsFormatException);
      });
    }
  });

  group('a malformed service response', () {
    test('fails waitStable instead of reading as unstable', () async {
      final driver = await NoirDriver.launch(
        _probe,
        arguments: ['--malformed-stable'],
        onAppOutput: (_) {},
      );
      addTearDown(driver.kill);

      await expectLater(
        driver.waitStable(),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('ext.noir.driver.waitStable'),
          ),
        ),
      );
      expect(await driver.quit(), 0, reason: 'the session is still usable');
    });

    test('fails launch, which still ends the app it started', () async {
      final output = <String>[];
      await expectLater(
        NoirDriver.launch(
          _probe,
          arguments: ['--malformed-info'],
          onAppOutput: output.add,
          timeout: const Duration(seconds: 30),
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            allOf(contains('ext.noir.driver.info'), contains('frames')),
          ),
        ),
      );
    });
  });

  group('a callback that throws ends its wait with its own error', () {
    final failure = StateError('callback failed');
    const budget = Duration(seconds: 4);

    Future<void> expectOneCall(
      Future<Object?> Function(void Function() onCall) wait,
    ) async {
      var calls = 0;
      await expectLater(wait(() => calls++), throwsA(same(failure)));
      // A wait that kept polling after the failure would call again.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(calls, 1);
    }

    test('pollFrameAdvance', () async {
      await expectOneCall(
        (onCall) => pollFrameAdvance(
          frames: () {
            onCall();
            throw failure;
          },
          before: 0,
          cap: budget,
        ),
      );
    });

    test('awaitDriverReady', () async {
      await expectOneCall(
        (onCall) => awaitDriverReady(
          frames: () {
            onCall();
            throw failure;
          },
          timeout: budget,
        ),
      );
    });

    test('waitForDriverText', () async {
      await expectOneCall(
        (onCall) => waitForDriverText(
          'never',
          capture: () {
            onCall();
            throw failure;
          },
          timeout: budget,
        ),
      );
    });

    test('waitForDriverLocator', () async {
      await expectOneCall(
        (onCall) => waitForDriverLocator(
          const DriverLocator.byKey('never'),
          fetchTree: () async {
            onCall();
            throw failure;
          },
          timeout: budget,
        ),
      );
    });

    test('waitForAbsentDriverLocator', () async {
      await expectOneCall(
        (onCall) => waitForAbsentDriverLocator(
          const DriverLocator.byKey('never'),
          fetchTree: () {
            onCall();
            throw failure;
          },
          timeout: budget,
        ),
      );
    });

    test('clickDriverLocator', () async {
      await expectOneCall(
        (onCall) => clickDriverLocator(
          const DriverLocator.byType('Root'),
          fetchTree: () async => DriverTree.fromJson(_tree()),
          click: (_) {
            onCall();
            throw failure;
          },
        ),
      );
    });
  });
}

Map<String, Object?> _capture() => _copy(<String, Object?>{
  'type': 'Success',
  'format': 'cells',
  'width': 2,
  'height': 1,
  'lines': ['ok'],
  'rows': [
    {
      'chars': ['o', 'k'],
      'fg': ['#ffffffff', '#ffffffff'],
      'bg': ['#000000ff', '#000000ff'],
      'attrs': [0, 0],
      'links': [null, null],
    },
  ],
  'cursor': {
    'visible': false,
    'x': 0,
    'y': 0,
    'style': 'block',
    'color': '#ffffffff',
    'blinking': false,
  },
});

Map<String, Object?> _tree() => _copy(<String, Object?>{
  'type': 'Success',
  'root': {
    'type': 'Root',
    'key': null,
    'text': null,
    'focused': false,
    'hasFocusedDescendant': false,
    'hitPoint': {'x': 0, 'y': 0},
    'children': <Object?>[],
  },
});

/// A fresh decoded copy, shaped exactly as a VM-service response arrives.
Map<String, Object?> _copy(Map<String, Object?> json) =>
    jsonDecode(jsonEncode(json)) as Map<String, Object?>;

Map<String, Object?> _cursor(Map<String, Object?> json) =>
    json['cursor']! as Map<String, Object?>;

Map<String, Object?> _row(Map<String, Object?> json) =>
    (json['rows']! as List<Object?>).first! as Map<String, Object?>;

Map<String, Object?> _root(Map<String, Object?> json) =>
    json['root']! as Map<String, Object?>;
