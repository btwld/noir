import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('RenderView stays internal and out of public barrels', () {
    final publicSurfaces = [
      File('lib/noir.dart'),
      File('lib/noir_low_level.dart'),
      File('lib/noir_ffi.dart'),
    ];

    for (final file in publicSurfaces) {
      final source = file.readAsStringSync();
      expect(source, isNot(contains('RenderView')), reason: file.path);
      expect(source, isNot(contains('render_view')), reason: file.path);
    }
  });

  test(
    'binding and test harness use RenderView instead of descendant root lookup',
    () {
      final bindingSource = File(
        'lib/src/app/tui_binding.dart',
      ).readAsStringSync();
      final appSource = File('lib/src/app/app.dart').readAsStringSync();
      final hostSource = File(
        'test/helpers/test_element_host.dart',
      ).readAsStringSync();

      final rootFields = RegExp(
        r'^  (?:late\s+)?final RenderView (\w+);$',
        multiLine: true,
      ).allMatches(bindingSource).toList();
      expect(rootFields, hasLength(1), reason: 'TuiBinding owns one root');
      final root = RegExp.escape(rootFields.single.group(1)!);
      expect(
        bindingSource,
        matches(RegExp('flushLayout\\(\\s*$root\\b', multiLine: true)),
      );
      expect(bindingSource, matches(RegExp('flushPaint\\(\\s*$root\\b')));
      expect(
        bindingSource,
        isNot(contains('Element.findDescendantRenderObject')),
        reason:
            'TuiBinding frames must not pick an arbitrary render descendant.',
      );
      expect(appSource, isNot(contains('RenderView')));
      expect(appSource, isNot(contains('flushLayout')));
      expect(appSource, isNot(contains('flushPaint')));

      expect(hostSource, contains('RenderView'));
      expect(
        hostSource,
        matches(RegExp(r'flushLayout\(\s*renderView', multiLine: true)),
      );
      expect(hostSource, contains('flushPaint(renderView'));
    },
  );

  test('RenderView paint path never imports Buffer directly', () {
    final renderViewSource = File(
      'lib/src/rendering/render_view.dart',
    ).readAsStringSync();

    expect(renderViewSource, isNot(contains("import '../core/buffer.dart';")));
    expect(renderViewSource, isNot(contains('src/core/buffer.dart')));
  });

  test('display-list painting is routed through binding and compositor', () {
    final bindingSource = File(
      'lib/src/app/tui_binding.dart',
    ).readAsStringSync();
    final objectSource = File(
      'lib/src/rendering/object.dart',
    ).readAsStringSync();
    final canvasSource = File(
      'lib/src/painting/tui_canvas.dart',
    ).readAsStringSync();

    expect(bindingSource, contains('createTuiCanvas'));
    expect(bindingSource, contains('PaintingContext'));
    expect(bindingSource, contains('commitTuiCanvas'));
    expect(bindingSource, isNot(contains('root.paint(buf')));
    expect(
      objectSource,
      contains('void paint(PaintingContext context, Offset offset);'),
    );
    final compositors = [
      for (final match in RegExp(
        r'\bclass (\w*Compositor)\b',
      ).allMatches(canvasSource))
        match.group(1)!,
    ];
    expect(compositors, isNotEmpty);
    for (final compositor in compositors) {
      expect(
        compositor,
        startsWith('_'),
        reason: 'the OpenTUI compositor stays library-private',
      );
    }
    expect(canvasSource, isNot(contains('final class OpenTuiCompositor')));
  });
}
