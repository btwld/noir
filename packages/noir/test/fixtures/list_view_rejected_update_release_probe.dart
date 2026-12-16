// The probe's row builder takes the selected flag positionally, as
// ListView's item builder does.
// ignore_for_file: avoid_positional_boolean_parameters

import 'package:noir/noir.dart';

import '../helpers/test_element_host.dart';

/// Run with assertions disabled: a ListView update that its release-mode
/// validation rejects leaves the list as it was, so it keeps scrolling with
/// its original controller, and a corrected retry adopts the replacement.
void main() {
  final original = ViewportController();
  final replacement = ViewportController();
  final built = <int>[];
  Widget list(ViewportController controller, {int itemExtent = 1}) => ListView(
    itemCount: 8,
    height: 3,
    itemExtent: itemExtent,
    controller: controller,
    itemBuilder: (context, index, selected) {
      built.add(index);
      return Text('$index');
    },
  );
  const constraints = BoxConstraints.tight(width: 10, height: 3);

  final host = TestElementHost()..mount(list(original));
  try {
    host.pumpFrame(constraints: constraints);
    _check('mounted', built, [0, 1, 2]);
    _check('original extents', _extents(original), [8, 3, 0, true]);

    Object? rejection;
    try {
      host.update(list(replacement, itemExtent: int.parse('0')));
    } on Object catch (error) {
      rejection = error;
    }
    if (rejection is! ArgumentError) {
      throw StateError('the zero item extent was not rejected: $rejection');
    }
    _check('rejected leaves the replacement', _extents(replacement), [
      0,
      0,
      0,
      false,
    ]);
    _check('rejected keeps the original', _extents(original), [8, 3, 0, true]);
    print('PASS:rejected');

    built.clear();
    original.jumpTo(2);
    host.pumpFrame(constraints: constraints);
    _check('scrolls after the rejection', built, [2, 3, 4]);
    print('PASS:scrolls-after-rejection');

    built.clear();
    host
      ..update(list(replacement))
      ..pumpFrame(constraints: constraints);
    _check('retry releases the original', _extents(original), [8, 3, 2, false]);
    _check('retry adopts the replacement', _extents(replacement), [
      8,
      3,
      0,
      true,
    ]);
    _check('retry shows the replacement window', built, [0, 1, 2]);

    built.clear();
    replacement.jumpTo(5);
    host.pumpFrame(constraints: constraints);
    _check('scrolls with the replacement', built, [5, 6, 7]);
    original.jumpTo(0);
    host.pumpFrame(constraints: constraints);
    _check('ignores the original', built, [5, 6, 7]);
    print('PASS:corrected-retry');
  } finally {
    host.dispose();
    original.dispose();
    replacement.dispose();
  }
}

List<Object> _extents(ViewportController controller) => [
  controller.contentExtent,
  controller.viewportExtent,
  controller.scrollOffset,
  controller.hasListeners,
];

void _check(String label, List<Object> actual, List<Object> expected) {
  final matches =
      actual.length == expected.length &&
      Iterable<int>.generate(
        actual.length,
      ).every((index) => actual[index] == expected[index]);
  if (!matches) {
    throw StateError('$label: expected $expected, got $actual');
  }
}
