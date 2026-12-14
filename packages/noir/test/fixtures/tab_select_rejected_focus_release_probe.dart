import 'package:noir/noir.dart';

import '../helpers/test_element_host.dart';

/// Run with assertions disabled: a TabSelect update that its release-mode
/// validation rejects changes no focus node, so the next accepted update
/// finds the node its widget names.
void main() {
  const constraints = BoxConstraints.tight(width: 30, height: 3);
  Widget tabs(FocusNode? node, {int tabWidth = 8}) => TabSelect<String>(
    options: const [SelectOption(name: 'One', value: 'one')],
    tabWidth: tabWidth,
    focusNode: node,
    onChanged: (index, option) {},
  );

  // Its own node, a rejected caller node, then its own node again.
  final caller = FocusNode();
  var host = TestElementHost()..mount(tabs(null));
  host.pumpFrame(constraints: constraints);
  _reject(host, tabs(caller, tabWidth: int.parse('0')));
  host
    ..update(tabs(null))
    ..pumpFrame(constraints: constraints);
  _check('caller node stays out', caller.isAttached, false);
  host.dispose();
  print('PASS:keeps-own-node');

  // A caller node, a rejected switch to its own node, then the caller node.
  host = TestElementHost()..mount(tabs(caller));
  host.pumpFrame(constraints: constraints);
  _reject(host, tabs(null, tabWidth: int.parse('0')));
  host
    ..update(tabs(caller))
    ..pumpFrame(constraints: constraints);
  _check('caller node stays in', caller.isAttached, true);
  host.dispose();
  caller.dispose();
  print('PASS:keeps-caller-node');
}

void _reject(TestElementHost host, Widget widget) {
  Object? rejection;
  try {
    host.update(widget);
  } on Object catch (error) {
    rejection = error;
  }
  if (rejection is! ArgumentError) {
    throw StateError('the zero tab width was not rejected: $rejection');
  }
}

void _check(String label, Object? actual, Object? expected) {
  if (actual != expected) {
    throw StateError('$label: expected $expected, got $actual');
  }
}
