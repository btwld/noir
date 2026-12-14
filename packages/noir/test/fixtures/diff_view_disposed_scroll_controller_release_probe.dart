import 'package:noir/noir.dart';

import '../helpers/test_element_host.dart';

/// Run with assertions disabled: a DiffView update naming a disposed caller
/// scroll controller is rejected before it changes anything, so the view
/// keeps scrolling with the controller it has, and a corrected retry adopts
/// the replacement.
void main() {
  final document = const UnifiedDiffParser().parse('''
--- a.txt
+++ a.txt
@@ -1 +1 @@ first
-a
+b
@@ -10 +10 @@ second
-c
+d
''');
  final hunks = DiffViewController();
  final first = ScrollController();
  final disposed = ScrollController()..dispose();
  final corrected = ScrollController();
  Widget view({ScrollController? scrollController}) => DiffView(
    document: document,
    controller: hunks,
    scrollController: scrollController,
  );
  const constraints = BoxConstraints.tight(width: 30, height: 2);

  final host = TestElementHost()..mount(view(scrollController: first));
  try {
    host.pumpFrame(constraints: constraints);

    Object? rejection;
    try {
      host.update(view(scrollController: disposed));
    } on Object catch (error) {
      rejection = error;
    }
    if (rejection is! StateError ||
        !rejection.message.contains('scrollController')) {
      throw StateError('the disposed controller was not rejected: $rejection');
    }
    print('PASS:rejected');

    // The view still scrolls with its controller: a hunk jump moves it.
    hunks.jumpToHunk(1);
    host.pumpFrame(constraints: constraints);
    if (!first.hasListeners || first.offset <= 0) {
      throw StateError(
        'the view lost its controller: ${first.hasListeners} ${first.offset}',
      );
    }
    print('PASS:scrolls-after-rejection');

    host
      ..update(view(scrollController: corrected))
      ..pumpFrame(constraints: constraints);
    if (!corrected.hasListeners ||
        corrected.viewportExtent != 2 ||
        first.hasListeners) {
      throw StateError(
        'the corrected controller was not adopted: '
        '${corrected.hasListeners} ${corrected.viewportExtent}',
      );
    }
    print('PASS:corrected-retry');
  } finally {
    host.dispose();
    hunks.dispose();
    first.dispose();
    corrected.dispose();
  }
}
