import 'package:test/test.dart';

import '../../example/tutorials/first_app/step_01.dart';
import '../helpers/tui_test_app.dart';

void main() {
  test('getting-started counter cells after one activation', () async {
    final app = createTuiTestApp(const CounterApp(), width: 20, height: 8);
    addTearDown(app.dispose);
    app.pumpFrame();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    app.mockInput.pressEnter();
    app.pumpFrame();
    final lines = app.captureFrame().toLines();
    expect(lines.take(5), ['', ' Count: 1', '', '  + Add one', '']);
  });
}
