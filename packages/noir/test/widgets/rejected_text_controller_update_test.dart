import 'package:noir/noir.dart';
import 'package:noir/src/app/driver.dart';
import 'package:test/test.dart';

/// A focused editor that adopts a replacement controller repairs its
/// selection. When the replacement's own listener breaks the selection
/// again, the repair fails and the update is rejected after the editor has
/// already subscribed to the replacement. The editor then stays on the
/// accepted controller, and a retry of the accepted widget edits only that
/// controller.
void main() {
  final cases = <({String name, Widget Function(TextEditingController) build})>[
    (
      name: 'TextInput',
      build: (controller) => TextInput(controller: controller, autofocus: true),
    ),
    (
      name: 'TextArea',
      build: (controller) => TextArea(
        controller: controller,
        autofocus: true,
        width: 20,
        height: 2,
      ),
    ),
  ];

  for (final c in cases) {
    test('${c.name} retried after a rejected controller replacement edits '
        'only the accepted controller', () async {
      final accepted = TextEditingController(text: 'keep');
      final rejected = TextEditingController(text: 'other');
      addTearDown(accepted.dispose);
      addTearDown(rejected.dispose);
      var breakSelection = true;
      void unrepairable() {
        // Breaks the selection the editor's repair just placed, once.
        if (!breakSelection) return;
        breakSelection = false;
        rejected.text = rejected.text;
      }

      rejected.addListener(unrepairable);

      final key = GlobalKey<_SwapState>();
      final host = DriverHost.create(width: 20, height: 2);
      addTearDown(host.dispose);
      host.binding
        ..runApp(_Swap(key: key, initial: c.build(accepted)))
        ..debugFlushFrame();
      await Future<void>.delayed(Duration.zero);
      host.binding.debugFlushFrame();

      key.currentState!.show(c.build(rejected));
      expect(
        () => host.binding.debugFlushFrame(),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('remained unusable'),
          ),
        ),
      );
      rejected.removeListener(unrepairable);
      expect(
        rejected.hasListeners,
        isFalse,
        reason: 'the rejected controller is released with its widget',
      );

      key.currentState!.show(c.build(accepted));
      host.binding.debugFlushFrame();

      host.binding.inputManager
        ..dispatchKey(
          KeyEvent(
            logicalKey: LogicalKeyboardKey.forCharacter('!'),
            keyCode: '!'.codeUnitAt(0),
            character: '!',
          ),
        )
        ..dispatchPaste(PasteEvent('?'));
      host.binding.debugFlushFrame();

      expect(accepted.text, 'keep!?');
      expect(rejected.text, 'other');
      expect(rejected.hasListeners, isFalse);
      final lines = (host.capture()['lines']! as List<Object?>).cast<String>();
      expect(lines.first, contains('keep!?'));

      // Both caller-owned controllers stay usable.
      rejected
        ..text = 'still usable'
        ..addListener(() {});
      accepted.text = 'again';
      host.binding.debugFlushFrame();
      expect(
        (host.capture()['lines']! as List<Object?>).cast<String>().first,
        contains('again'),
      );
    });

    test('${c.name} keeps its own controller when a caller controller '
        'replacing it is rejected', () async {
      final rejected = TextEditingController(text: 'other');
      addTearDown(rejected.dispose);
      var breakSelection = true;
      void unrepairable() {
        if (!breakSelection) return;
        breakSelection = false;
        rejected.text = rejected.text;
      }

      rejected.addListener(unrepairable);

      final key = GlobalKey<_SwapState>();
      final host = DriverHost.create(width: 20, height: 2);
      addTearDown(host.dispose);
      Widget owned() => switch (c.name) {
        'TextInput' => const TextInput(autofocus: true),
        _ => const TextArea(autofocus: true, width: 20, height: 2),
      };
      host.binding
        ..runApp(_Swap(key: key, initial: owned()))
        ..debugFlushFrame();
      await Future<void>.delayed(Duration.zero);
      host.binding.inputManager.dispatchPaste(PasteEvent('mine'));
      host.binding.debugFlushFrame();

      key.currentState!.show(c.build(rejected));
      expect(() => host.binding.debugFlushFrame(), throwsA(isA<StateError>()));
      rejected.removeListener(unrepairable);

      // Before any retry, the editor still edits the text it owns.
      host.binding.inputManager.dispatchPaste(PasteEvent('!'));
      host.binding.debugFlushFrame();
      expect(rejected.text, 'other');
      expect(rejected.hasListeners, isFalse);
      expect(
        (host.capture()['lines']! as List<Object?>).cast<String>().first,
        contains('mine!'),
      );

      key.currentState!.show(owned());
      host.binding.inputManager.dispatchPaste(PasteEvent('?'));
      host.binding.debugFlushFrame();
      expect(rejected.text, 'other');
      expect(
        (host.capture()['lines']! as List<Object?>).cast<String>().first,
        contains('mine!?'),
      );
    });

    test('${c.name} reports the repair failure when its previous controller '
        'cannot be restored', () async {
      final accepted = TextEditingController(text: 'keep');
      final rejected = TextEditingController(text: 'other');
      final corrected = TextEditingController(text: 'fixed');
      addTearDown(rejected.dispose);
      addTearDown(corrected.dispose);
      var breakSelection = true;
      void unrepairable() {
        // Breaks the repaired selection once, and the caller drops the
        // controller the editor would return to.
        if (!breakSelection) return;
        breakSelection = false;
        accepted.dispose();
        rejected.text = rejected.text;
      }

      rejected.addListener(unrepairable);

      final key = GlobalKey<_SwapState>();
      final host = DriverHost.create(width: 20, height: 2);
      addTearDown(host.dispose);
      host.binding
        ..runApp(_Swap(key: key, initial: c.build(accepted)))
        ..debugFlushFrame();
      await Future<void>.delayed(Duration.zero);
      host.binding.debugFlushFrame();

      key.currentState!.show(c.build(rejected));
      expect(
        () => host.binding.debugFlushFrame(),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('remained unusable'),
          ),
        ),
      );
      rejected.removeListener(unrepairable);

      // Retrying the disposed controller is rejected rather than leaving the
      // editor on the rejected one.
      key.currentState!.show(c.build(accepted));
      expect(() => host.binding.debugFlushFrame(), throwsStateError);

      key.currentState!.show(c.build(corrected));
      host.binding.debugFlushFrame();
      host.binding.inputManager.dispatchPaste(PasteEvent('!'));
      host.binding.debugFlushFrame();
      expect(corrected.text, 'fixed!');
      expect(rejected.text, 'other');
      // The caller's rejected controller is released, not disposed.
      expect(rejected.hasListeners, isFalse);
      rejected.addListener(() {});
      expect(
        (host.capture()['lines']! as List<Object?>).cast<String>().first,
        contains('fixed!'),
      );
    });
  }
}

final class _Swap extends StatefulWidget {
  const _Swap({required this.initial, super.key});

  final Widget initial;

  @override
  State<_Swap> createState() => _SwapState();
}

final class _SwapState extends State<_Swap> {
  late Widget _child = widget.initial;

  void show(Widget child) => setState(() => _child = child);

  @override
  Widget build(BuildContext context) => _child;
}
