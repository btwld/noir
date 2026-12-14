import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('TuiBinding delegates layout and paint to PipelineOwner', () {
    final source = File('lib/src/app/tui_binding.dart').readAsStringSync();
    final appSource = File('lib/src/app/app.dart').readAsStringSync();

    expect(source, contains('.pipelineOwner.flushLayout('));
    expect(source, contains('.pipelineOwner.flushPaint('));
    expect(source, isNot(contains('renderObject.layout(')));
    expect(source, isNot(contains('renderObject.paint(')));
    expect(appSource, isNot(contains('pipelineOwner')));
    expect(appSource, isNot(contains('flushLayout')));
    expect(appSource, isNot(contains('flushPaint')));
  });

  test('PipelineOwner remains internal to source libraries', () {
    final publicBarrels = [
      File('lib/noir.dart'),
      File('lib/noir_low_level.dart'),
      File('lib/noir_ffi.dart'),
    ];

    for (final file in publicBarrels) {
      final source = file.readAsStringSync();
      expect(source, isNot(contains('PipelineOwner')), reason: file.path);
      expect(source, isNot(contains('pipeline_owner')), reason: file.path);
    }
  });

  test('PipelineOwner flushes display-list painting through root callback', () {
    final bindingSource = File(
      'lib/src/app/tui_binding.dart',
    ).readAsStringSync();
    final objectSource = File(
      'lib/src/rendering/object.dart',
    ).readAsStringSync();

    expect(bindingSource, contains('.pipelineOwner.flushPaint('));
    expect(bindingSource, contains('commitTuiCanvas'));
    expect(bindingSource, contains('PaintingContext'));
    expect(objectSource, contains('TuiCanvas'));
    expect(objectSource, isNot(contains("import '../core/buffer.dart';")));
  });

  test('RenderObjectElement delegates invalidation to render setters', () {
    final source = File('lib/src/framework/element.dart').readAsStringSync();
    final classSource = _classBody(
      source,
      'class RenderObjectElement extends Element {',
    );

    const updateMarker = 'void update(Widget newWidget)';
    const rebuildMarker = 'void performRebuild()';
    final updateDeclaration = classSource.indexOf(updateMarker);
    final updateOverride = classSource.lastIndexOf(
      '@override',
      updateDeclaration,
    );
    final rebuildDeclaration = classSource.indexOf(
      rebuildMarker,
      updateDeclaration,
    );
    final rebuildOverride = classSource.lastIndexOf(
      '@override',
      rebuildDeclaration,
    );
    expect(updateDeclaration, isNonNegative);
    expect(updateOverride, isNonNegative);
    expect(rebuildDeclaration, greaterThan(updateDeclaration));
    expect(rebuildOverride, greaterThan(updateDeclaration));
    final updateSource = classSource.substring(updateOverride, rebuildOverride);

    expect(updateSource, contains('updateRenderObject'));
    expect(updateSource, isNot(contains('markNeedsLayout')));
    expect(updateSource, isNot(contains('markNeedsPaint')));
  });

  test('attachment notification remains an annotated internal hook', () {
    final source = File('lib/src/rendering/object.dart').readAsStringSync();
    const declaration = 'void didAttach(PipelineOwner owner)';
    final method = source.indexOf(declaration);
    expect(method, isNonNegative);
    final annotationStart = source.lastIndexOf('@internal', method);
    final protectedAnnotation = source.lastIndexOf('@protected', method);
    expect(annotationStart, isNonNegative);
    expect(protectedAnnotation, greaterThan(annotationStart));
    final declarationSource = source.substring(annotationStart, method);
    expect(declarationSource.trim(), '@internal\n  @protected');
  });
}

String _classBody(String source, String declaration) {
  final start = source.indexOf(declaration);
  expect(start, isNonNegative, reason: 'missing $declaration');
  final open = source.indexOf('{', start);
  var depth = 0;
  for (var index = open; index < source.length; index++) {
    switch (source[index]) {
      case '{':
        depth++;
      case '}':
        depth--;
        if (depth == 0) {
          return source.substring(start, index + 1);
        }
    }
  }
  fail('unbalanced braces after $declaration');
}
