import 'package:noir/noir.dart';
import 'package:noir/noir_low_level.dart';

void main() {
  final renderer = Renderer.create(12, 3, testing: true);
  final binding = TuiBinding(
    width: 12,
    height: 3,
    headless: true,
    renderer: renderer,
  );
  try {
    try {
      binding.runApp(const Spinner(frames: ['..']));
      throw StateError('the legacy two-cell frame was accepted');
    } on ArgumentError catch (error) {
      if (error.name != 'frames') rethrow;
    }
  } finally {
    binding.dispose();
    renderer.dispose();
  }

  final migratedRenderer = Renderer.create(12, 3, testing: true);
  final migratedBinding = TuiBinding(
    width: 12,
    height: 3,
    headless: true,
    renderer: migratedRenderer,
  );
  try {
    migratedBinding.runApp(const Spinner(frames: SpinnerFrames.line));
    migratedRenderer.render(force: true);
  } finally {
    migratedBinding.dispose();
    migratedRenderer.dispose();
  }
}
