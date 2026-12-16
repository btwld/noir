import 'dart:io';

import 'package:test/test.dart';

void main() {
  final input = File('lib/src/widgets/text_input.dart').readAsStringSync();
  final area = File('lib/src/widgets/text_area.dart').readAsStringSync();
  final mixin = File(
    'lib/src/widgets/text_editing_owner_mixin.dart',
  ).readAsStringSync();
  final connection = File(
    'lib/src/widgets/text_input_connection.dart',
  ).readAsStringSync();
  final inputGolden = File(
    'test/golden/text_input_golden_test.dart',
  ).readAsStringSync();
  final areaGolden = File(
    'test/golden/text_area_golden_test.dart',
  ).readAsStringSync();
  final publicBarrel = File('lib/noir.dart').readAsStringSync();
  final lowLevelBarrel = File('lib/noir_low_level.dart').readAsStringSync();

  test('editor widgets do not seed or repair controller selection', () {
    expect(input, isNot(contains('owned.selection =')));
    expect(area, isNot(contains('owned.setCursor(')));
    expect(area, isNot(contains('controller.setCursor(')));
  });

  test('shared owner has one listener and synchronous repair only', () {
    expect(
      RegExp(r'addListener\(handleControllerChanged\)').allMatches(mixin),
      hasLength(1),
    );
    // test/widgets/text_editing_owner_cardinality_test.dart holds that a
    // repair's own selection write does not re-enter the listener.
    expect(mixin, contains('TextSelection.collapsed'));
    expect(mixin, isNot(contains('Future')));
    expect(mixin, isNot(contains('Timer')));
    expect(mixin, isNot(contains('addPostFrameCallback')));
  });

  test('editor States have one shared reconciliation and rebuild owner', () {
    for (final (widgetType, library) in [
      ('TextInput', input),
      ('TextArea', area),
    ]) {
      final (name: stateName, body: source) = _classMatching(
        library,
        RegExp('class (\\w+) extends State<$widgetType>'),
      );
      expect(
        source,
        contains('TextEditingOwnerStateMixin<$widgetType>'),
        reason: '$stateName must compose the shared semantic owner',
      );
      expect(
        RegExp(r'\breconcileControllerUpdate\s*\(').allMatches(source),
        isEmpty,
        reason: '$stateName must not reconcile directly; the mixin owns it',
      );
      expect(
        RegExp(r'\bsyncController\s*\(').allMatches(source),
        hasLength(1),
        reason: '$stateName must sync each parent update exactly once',
      );
      expect(
        source,
        isNot(contains('setState(')),
        reason: '$stateName must not add a second rebuild owner',
      );
    }

    expect(
      RegExp(
        r'reconcileControllerUpdate\(controllerChanged: controllerChanged\)',
      ).allMatches(mixin),
      hasLength(1),
      reason: 'the mixin must own the single reconciliation call',
    );
  });

  test('connection exposes no second selection or repaint owner', () {
    expect(connection, isNot(contains('onStateChanged')));
    expect(connection, isNot(contains('ensureActiveSelection')));
    expect(input, isNot(contains('onStateChanged:')));
    expect(area, isNot(contains('onStateChanged:')));
  });

  test('editor cursor goldens retain cursor sidecars', () {
    expect(inputGolden, isNot(contains('captureCursor: false')));
    expect(areaGolden, isNot(contains('captureCursor: false')));
    expect(inputGolden, isNot(contains('but not cursor visibility')));
  });

  test('TextArea consumes one passive render-owned layout-metrics pair', () {
    for (final forbidden in <String>[
      "import '../framework/element.dart';",
      'context.element',
      'RenderObjectElement',
      'visitChildren',
    ]) {
      expect(
        area.contains(forbidden),
        isFalse,
        reason: 'TextArea State must not traverse Elements for $forbidden',
      );
    }

    // test/widgets/text_area_controller_test.dart holds what the pair does:
    // the latest completed layout sizes the cursor viewport, a pair with a
    // zero axis falls back to the width and height hints, and a resize
    // replaces the previous pair. This holds who may write and read it.
    final holders = [
      for (final match in _classHeader.allMatches(area))
        if (_braceBody(area, match.end).contains('void publish(Size size)'))
          match.group(1)!,
    ];
    expect(holders, hasLength(1), reason: 'one layout-metrics holder');
    final holderName = holders.single;
    final holderType = RegExp.escape(holderName);
    expect(
      holderName,
      startsWith('_'),
      reason: 'the layout-metrics holder stays library-private',
    );
    final holder = _classMatching(area, RegExp('class ($holderType) ')).body;
    expect(
      RegExp(r'^  Size\? \w+;$', multiLine: true).allMatches(holder),
      hasLength(1),
    );
    expect(holder, contains('Size? get lastCompletedSize'));
    expect(holder, contains('void publish(Size size)'));
    for (final forbidden in <String>[
      'ValueNotifier',
      'ChangeNotifier',
      'addListener',
      'removeListener',
      'notifyListeners',
      'VoidCallback',
      'Function(',
      'callback',
      'setState',
      'addPostFrameCallback',
    ]) {
      expect(
        holder,
        isNot(contains(forbidden)),
        reason: 'layout metrics must remain passive: $forbidden',
      );
    }

    final state = _classMatching(
      area,
      RegExp(r'class (\w+) extends State<TextArea>'),
    ).body;
    final stateHolders = RegExp(
      'final $holderType (\\w+)\\s*=\\s*$holderType\\(\\);',
    ).allMatches(state).toList();
    expect(
      stateHolders,
      hasLength(1),
      reason: 'State must own exactly one identity-stable metrics holder',
    );
    final stateMetrics = stateHolders.single.group(1)!;
    expect(
      RegExp('$holderType\\(\\)').allMatches(area),
      hasLength(1),
      reason: 'production must construct only the State-lifetime holder',
    );
    expect(
      RegExp(
        'layoutMetrics:\\s*${RegExp.escape(stateMetrics)},',
      ).allMatches(state),
      hasLength(1),
      reason: 'State must pass its exact lifetime holder to the leaf',
    );
    final viewport = _braceBody(
      state,
      state.indexOf(' get ', state.indexOf('({int width, int height}) get ')),
    );
    expect(viewport, contains('$stateMetrics.lastCompletedSize'));
    expect(
      viewport,
      matches(
        RegExp(
          r'if \(completedSize != null &&\s*'
          r'completedSize\.width > 0 &&\s*'
          r'completedSize\.height > 0\)',
        ),
      ),
      reason: 'a completed size is consumed only as a both-positive pair',
    );
    expect(
      viewport,
      contains(
        'return (width: completedSize.width, height: completedSize.height);',
      ),
    );
    expect(
      viewport,
      contains('return (width: widget.width ?? 80, height: widget.height);'),
      reason: 'an unusable completed pair must use the whole fallback pair',
    );

    final leaf = _classMatching(
      area,
      RegExp(r'class (\w+) extends RenderObjectWidget'),
    ).body;
    expect(leaf, contains('required this.layoutMetrics'));
    expect(leaf, contains('final $holderName layoutMetrics;'));
    final leafConstructors = RegExp(
      r'RenderTextArea\.(\w+)\(',
    ).allMatches(leaf).toList();
    expect(leafConstructors, hasLength(1));
    expect(
      leafConstructors.single.group(1),
      startsWith('_'),
      reason: 'only the widget may hand RenderTextArea a holder',
    );
    expect(leaf, contains('layoutMetrics: layoutMetrics'));

    final render = area.substring(area.indexOf('class RenderTextArea'));
    final renderHolders = RegExp(
      'final $holderType\\? (\\w+);',
    ).allMatches(render).toList();
    expect(renderHolders, hasLength(1));
    final publish = '${renderHolders.single.group(1)!}?.publish(size);';
    final layout = _slice(
      render,
      'void performBoxLayout(BoxConstraints constraints)',
      'void paint(PaintingContext context, Offset offset)',
    );
    final sizeAssignment = layout.indexOf('size = Size(');
    final sizeAssignmentEnd = layout.indexOf(';', sizeAssignment);
    final publication = layout.indexOf(publish);
    expect(sizeAssignment, isNonNegative);
    expect(sizeAssignmentEnd, greaterThan(sizeAssignment));
    expect(
      publication,
      greaterThan(sizeAssignmentEnd),
      reason: 'metrics publication must follow successful size assignment',
    );
    expect(
      publish.allMatches(area),
      hasLength(1),
      reason: "completed render layout must remain the holder's sole writer",
    );

    final publicConstructor = _slice(render, '  RenderTextArea({', '  })');
    expect(publicConstructor, isNot(contains('layoutMetrics')));
    for (final parameter in <String>[
      'cursorController',
      'lines',
      'cursorLine',
      'cursorColumn',
      'placeholder',
      'heightLines',
      'explicitWidth',
      'color',
      'backgroundColor',
      'cursorColor',
      'cursorStyle',
      'focused',
      'scrollLine',
      'scrollCell',
    ]) {
      expect(
        RegExp('required [^,]+ $parameter,').allMatches(publicConstructor),
        hasLength(1),
        reason: 'public RenderTextArea parameter changed: $parameter',
      );
    }
    expect(
      RegExp('required [^,]+ [a-zA-Z]+,').allMatches(publicConstructor),
      hasLength(14),
      reason: 'public RenderTextArea constructor shape must stay exact',
    );
    expect(
      publicBarrel,
      contains("export 'src/widgets/text_area.dart' show TextArea;"),
    );
    expect(
      RegExp(
        r"export 'src/widgets/text_area\.dart'[^;]*;",
      ).allMatches(publicBarrel),
      hasLength(1),
    );
    expect(
      lowLevelBarrel,
      contains("export 'src/widgets/text_area.dart' show RenderTextArea;"),
    );
    expect(
      RegExp(
        r"export 'src/widgets/text_area\.dart'[^;]*;",
      ).allMatches(lowLevelBarrel),
      hasLength(1),
    );
    expect(publicBarrel, isNot(contains('RenderTextArea')));
    expect(lowLevelBarrel, isNot(contains(holderName)));
  });
}

final _classHeader = RegExp(
  r'^(?:(?:abstract|base|final|sealed|interface)\s+)*class\s+(\w+)',
  multiLine: true,
);

/// The name and source, header through closing brace, of the first class
/// [header] matches; its first group is the class name.
({String name, String body}) _classMatching(String source, RegExp header) {
  final match = header.firstMatch(source);
  expect(match, isNotNull, reason: 'missing class: ${header.pattern}');
  final open = source.indexOf('{', match!.end);
  return (
    name: match.group(1)!,
    body: source.substring(match.start, open) + _braceBody(source, open),
  );
}

/// The brace-matched block that opens at the first `{` after [from].
String _braceBody(String source, int from) {
  final open = source.indexOf('{', from);
  expect(open, isNonNegative, reason: 'missing body');
  var depth = 0;
  for (var index = open; index < source.length; index++) {
    switch (source[index]) {
      case '{':
        depth++;
      case '}':
        depth--;
        if (depth == 0) {
          return source.substring(open, index + 1);
        }
    }
  }
  fail('unbalanced braces');
}

String _slice(String source, String startMarker, String endMarker) {
  final start = source.indexOf(startMarker);
  final end = source.indexOf(endMarker, start);
  expect(start, isNonNegative, reason: 'missing source marker: $startMarker');
  expect(end, greaterThan(start), reason: 'missing source marker: $endMarker');
  return source.substring(start, end);
}
