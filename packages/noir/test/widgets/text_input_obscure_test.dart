import 'package:noir/noir.dart';
import 'package:noir/src/framework/owner.dart';
import 'package:test/test.dart';

import '../helpers/buffer_capture.dart';
import '../helpers/key_driver.dart';
import '../helpers/tui_test_app.dart';

void main() {
  group('TextInput obscureText', () {
    test(
      'onChanged receives the raw user text, not the obscuring character',
      () async {
        final changes = <String>[];
        final driver = KeyDriver(
          TextInput(autofocus: true, obscureText: true, onChanged: changes.add),
        );
        await driver.ready();
        await driver.sendCharacter('s');
        await driver.sendCharacter('e');
        await driver.sendCharacter('c');
        await driver.sendCharacter('r');
        await driver.sendCharacter('e');
        await driver.sendCharacter('t');
        expect(changes, equals(['s', 'se', 'sec', 'secr', 'secre', 'secret']));
        driver.dispose();
      },
    );

    test('paints obscuringCharacter ("*") for each grapheme in the value', () {
      final capture = BufferCapture(width: 12, height: 1);
      try {
        final captured = capture.capture(
          const TextInput(value: 'pass', obscureText: true),
        );
        // Width should be enough to fit all 4 stars.
        expect(captured.getRegion(0, 0, 12, 1).startsWith('****'), isTrue);
      } finally {
        capture.dispose();
      }
    });

    test('custom obscuringCharacter is honoured at paint time', () {
      final capture = BufferCapture(width: 12, height: 1);
      try {
        final captured = capture.capture(
          const TextInput(
            value: 'abc',
            obscureText: true,
            obscuringCharacter: '•',
          ),
        );
        expect(captured.getRegion(0, 0, 12, 1).startsWith('•••'), isTrue);
      } finally {
        capture.dispose();
      }
    });

    test(
      'shows a wide placeholder unmasked and clips it on grapheme cells',
      () {
        const placeholder = '密码😀a';
        // Each row lists the cells a field of that width must paint. A wide
        // glyph owns its overhang cell (read back as ''), and a glyph that
        // does not fit whole leaves its cells blank instead of half-painted.
        const expected = <int, List<String>>{
          8: ['密', '', '码', '', '😀', '', 'a', ' '],
          7: ['密', '', '码', '', '😀', '', 'a'],
          6: ['密', '', '码', '', '😀', ''],
          5: ['密', '', '码', '', ' '],
          3: ['密', '', ' '],
          1: [' '],
        };
        for (final MapEntry(key: width, value: cells) in expected.entries) {
          final capture = BufferCapture(width: width, height: 1);
          try {
            final frame = capture.capture(
              const TextInput(obscureText: true, placeholder: placeholder),
            );
            expect(
              [for (var x = 0; x < width; x++) frame.getChar(x, 0)],
              cells,
              reason: 'width $width',
            );
          } finally {
            capture.dispose();
          }
        }
      },
    );

    test(
      'keeps the cursor on the first cell over a clipped wide placeholder',
      () async {
        for (final width in [6, 3, 1]) {
          final app = createTuiTestApp(
            const TextInput(
              autofocus: true,
              obscureText: true,
              placeholder: '密码😀a',
            ),
            width: width,
            height: 1,
          );
          try {
            app.pumpFrame();
            await Future<void>.delayed(Duration.zero);
            app.pumpFrame();
            final frame = app.captureFrame();
            expect(frame.cursor.visible, isTrue, reason: 'width $width');
            expect(frame.cursor.x, 0, reason: 'width $width');
            expect(frame.cursor.y, 0, reason: 'width $width');
            expect(frame.getChar(0, 0), width >= 2 ? '密' : ' ');
          } finally {
            app.dispose();
          }
        }
      },
    );

    test('rejects invalid obscuringCharacter values on mount', () {
      expect(
        () => _mountTextInputWithObscuringCharacter(''),
        throwsArgumentError,
      );
      expect(
        () => _mountTextInputWithObscuringCharacter('ab'),
        throwsArgumentError,
      );
      expect(
        () => _mountTextInputWithObscuringCharacter('中'),
        throwsArgumentError,
      );
    });

    test('rejects invalid obscuringCharacter values on update', () {
      final owner = BuildOwner();
      final element = const TextInput(
        value: 'abc',
        obscureText: true,
      ).createElement()..mount(null, owner);
      try {
        expect(
          () => element.update(
            const TextInput(
              value: 'abc',
              obscureText: true,
              obscuringCharacter: '中',
            ),
          ),
          throwsArgumentError,
        );
      } finally {
        element.unmount();
        owner.dispose();
      }
    });
  });
}

void _mountTextInputWithObscuringCharacter(String obscuringCharacter) {
  final owner = BuildOwner();
  final element = TextInput(
    value: 'abc',
    obscureText: true,
    obscuringCharacter: obscuringCharacter,
  ).createElement();
  var mounted = false;
  try {
    element.mount(null, owner);
    mounted = true;
  } finally {
    if (mounted) {
      element.unmount();
    }
    owner.dispose();
  }
}
