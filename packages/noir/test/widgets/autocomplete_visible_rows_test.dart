import 'package:noir/noir.dart';
import 'package:test/test.dart';

import '../helpers/tui_test_app.dart';

/// An Autocomplete whose parent leaves no row under the field shows no
/// options, so neither the field nor the list can select one: Tab does not
/// reach the hidden list, arrows and Enter select nothing, and typing still
/// edits the field. Restoring the space restores the list.
void main() {
  late TextEditingController controller;
  late FocusNode field;
  late FocusNode options;
  late GlobalKey<_SizedState> key;
  late TuiTestApp app;

  setUp(() {
    controller = TextEditingController(text: 'o');
    field = FocusNode(debugLabel: 'field');
    options = FocusNode(debugLabel: 'options');
    key = GlobalKey<_SizedState>();
  });

  tearDown(() {
    app.dispose();
    controller.dispose();
    field.dispose();
    options.dispose();
  });

  void mount(int height) {
    app = createTuiTestApp(
      _Sized(
        key: key,
        height: height,
        controller: controller,
        field: field,
        options: options,
      ),
      width: 12,
      height: 6,
    );
  }

  Future<void> expectNoInvisibleSelection() async {
    expect(app.captureFrame().toLines().first, startsWith('o'));
    expect(app.captureFrame().toText(), isNot(contains('beta')));

    app.mockInput.pressTab();
    await _settle(app);
    expect(options.hasFocus, isFalse, reason: 'the hidden list takes focus');
    expect(field.hasPrimaryFocus, isTrue);

    app.mockInput
      ..pressArrow(ArrowDirection.down)
      ..pressEnter();
    await _settle(app);
    expect(key.currentState!.selected, isEmpty);

    app.mockInput.typeText('x');
    await _settle(app);
    expect(controller.text, endsWith('x'));
    expect(field.hasPrimaryFocus, isTrue);
  }

  test('one row selects nothing from the field or the list', () async {
    mount(1);
    await _settle(app);
    expect(field.hasPrimaryFocus, isTrue);

    await expectNoInvisibleSelection();
  });

  test('shrinking the focused list to no rows hands focus to the field, '
      'and restoring the space restores the list', () async {
    mount(4);
    await _settle(app);
    app.mockInput.pressTab();
    await _settle(app);
    expect(options.hasPrimaryFocus, isTrue);
    app.mockInput.pressArrow(ArrowDirection.down);
    await _settle(app);

    key.currentState!.resize(1);
    await _settle(app);
    expect(options.hasFocus, isFalse);
    expect(field.hasPrimaryFocus, isTrue);
    await expectNoInvisibleSelection();

    key.currentState!.resize(4);
    await _settle(app);
    expect(app.captureFrame().toText(), contains('beta'));
    app.mockInput.pressTab();
    await _settle(app);
    expect(options.hasPrimaryFocus, isTrue);
    app.mockInput.pressEnter();
    await _settle(app);
    expect(key.currentState!.selected, ['beta']);
  });
}

class _Sized extends StatefulWidget {
  const _Sized({
    required this.height,
    required this.controller,
    required this.field,
    required this.options,
    super.key,
  });

  final int height;
  final TextEditingController controller;
  final FocusNode field;
  final FocusNode options;

  @override
  State<_Sized> createState() => _SizedState();
}

class _SizedState extends State<_Sized> {
  late int height = widget.height;
  final selected = <String>[];

  void resize(int value) => setState(() => height = value);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SizedBox(
        height: height,
        child: Autocomplete<String>(
          controller: widget.controller,
          options: const ['alpha', 'beta'],
          status: AutocompleteStatus.ready,
          focusNode: widget.field,
          optionsFocusNode: widget.options,
          autofocus: true,
          optionBuilder: (context, option, highlighted) => Text(option),
          onChanged: (_) {},
          onSelected: selected.add,
          onDismiss: () {},
        ),
      ),
    ],
  );
}

Future<void> _settle(TuiTestApp app) async {
  await Future<void>.delayed(Duration.zero);
  app.pumpFrame();
  await Future<void>.delayed(Duration.zero);
  app.pumpFrame();
}
