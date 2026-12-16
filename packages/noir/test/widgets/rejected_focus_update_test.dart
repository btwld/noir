import 'dart:async';

import 'package:noir/noir.dart';
import 'package:test/test.dart';

import '../helpers/test_element_host.dart';

/// A rejected update keeps the previous widget, so a focus-owning widget
/// rejects it before it adopts or disposes a focus node: otherwise it would
/// keep the rejected widget's node while its widget names another.
void main() {
  const constraints = BoxConstraints.tight(width: 20, height: 3);

  Future<void> settle(TestElementHost host) async {
    host.pumpFrame(constraints: constraints);
    await Future<void>.delayed(Duration.zero);
    host.pumpFrame(constraints: constraints);
  }

  // Each case builds one configuration with an optional caller node, and a
  // variant with the same node that the widget rejects in didUpdateWidget.
  final cases =
      <
        ({
          String name,
          Widget Function(FocusNode? node, {required bool reject}) build,
        })
      >[
        (
          name: 'Slider',
          build: (node, {required reject}) => Slider(
            value: 5,
            max: 10,
            // A non-finite step passes the constructor's assert and is rejected
            // by the update's validation.
            step: reject ? double.infinity : 1,
            focusNode: node,
            onChanged: (_) {},
          ),
        ),
        (
          name: 'Autocomplete',
          build: (node, {required reject}) => Autocomplete<String>(
            controller: _controller,
            options: const ['alpha'],
            status: AutocompleteStatus.ready,
            optionBuilder: (context, option, highlighted) => Text(option),
            focusNode: node,
            // A node another widget already owns cannot become the options node.
            optionsFocusNode: reject ? _elsewhere : null,
            onChanged: (_) {},
            onSelected: (_) {},
            onDismiss: () {},
          ),
        ),
      ];

  for (final c in cases) {
    Widget tree(Widget child) => Column(
      children: [
        Focus(focusNode: _elsewhere, child: const Text('elsewhere')),
        child,
      ],
    );

    test(
      '${c.name} that rejects adopting a caller node keeps its own',
      () async {
        final caller = FocusNode();
        final host = TestElementHost()
          ..mount(tree(c.build(null, reject: false)));
        addTearDown(host.dispose);
        await settle(host);

        expect(
          () => host.update(tree(c.build(caller, reject: true))),
          throwsA(anything),
        );
        host.update(tree(c.build(null, reject: false)));
        await settle(host);

        // The widget names no caller node, so the caller's node is not in the
        // tree.
        expect(caller.isAttached, isFalse);

        // The caller may dispose its node without the widget noticing.
        caller.dispose();
        await settle(host);
      },
    );

    test('${c.name} that rejects dropping a caller node keeps the caller '
        'node', () async {
      final caller = FocusNode();
      addTearDown(caller.dispose);
      final host = TestElementHost()
        ..mount(tree(c.build(caller, reject: false)));
      addTearDown(host.dispose);
      await settle(host);

      expect(
        () => host.update(tree(c.build(null, reject: true))),
        throwsA(anything),
      );
      host.update(tree(c.build(caller, reject: false)));
      await settle(host);

      expect(caller.isAttached, isTrue);
      caller.requestFocus();
      await settle(host);
      expect(caller.hasFocus, isTrue);
    });
  }
}

final _elsewhere = FocusNode(debugLabel: 'elsewhere');
final _controller = TextEditingController();
