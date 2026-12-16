import 'dart:async';
import 'dart:convert';

import 'package:characters/characters.dart';
import 'package:noir/noir.dart';
import 'package:noir/src/app/prompt_session.dart'
    show createPromptSessionForTesting;
import 'package:noir/src/core/input.dart' show InputDispatcher;
import 'package:noir/src/core/stdin_input_driver.dart'
    show SharedStdinInputSource, StdinInputDriver, StdinInputSource;
import 'package:test/test.dart';

/// A prompt session asks on a terminal it does not own: it reads keys from
/// standard input only while a question is open, draws its rows below the
/// cursor, and leaves a one-line receipt and the terminal's modes as it
/// found them however the question ends.
void main() {
  group('confirm', () {
    test('answers with y and leaves a receipt', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.confirm('Deploy now?', initialValue: false);
      await t.settle();
      expect(t.screen.lines, ['◆ Deploy now?', '  ○ Yes / ● No']);
      expect(t.input.lineMode, isFalse, reason: 'keys arrive unbuffered');
      expect(t.input.echoMode, isFalse);

      t.type('y');
      expect(await answer, const PromptAnswered(true));
      expect(t.screen.lines, ['◇ Deploy now? Yes', '']);
      expect(t.screen.cursorVisible, isTrue);
      expect(t.screen.bracketedPaste, isFalse);
      expect(t.input.lineMode, isTrue, reason: 'modes restored');
      expect(t.input.echoMode, isTrue);
      await session.close();
    });

    // The choice Enter gives is always on screen, whatever the width:
    // narrower rows drop the indent, then the spacing, then the other
    // choice, and at the narrowest show the current choice's initial.
    for (final columns in const [2, 3, 4, 5, 6, 8, 9, 10, 12, 13, 15, 20, 40]) {
      for (final initial in const [true, false]) {
        test('at $columns columns the visible choice is the one Enter gives, '
            'starting at ${initial ? 'Yes' : 'No'}', () async {
          final t = _Terminal(columns: columns);
          final session = t.open();
          final answer = session.confirm('Continue?', initialValue: initial);
          await t.settle();
          _expectVisibleChoice(t, initial);
          t.type('\x1b[C'); // Right moves to No.
          await t.settle();
          _expectVisibleChoice(t, false);
          t.type('\x1b[D'); // Left moves to Yes.
          await t.settle();
          _expectVisibleChoice(t, true);
          t.type('\t');
          await t.settle();
          _expectVisibleChoice(t, false);
          t.type('\r');
          expect(await answer, const PromptAnswered(false));
          await session.close();
        });
      }
    }

    test('a resize keeps the current choice visible', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.confirm('Continue?', initialValue: false);
      await t.settle();
      _expectVisibleChoice(t, false);
      t
        ..columns = 7
        ..resize();
      await t.settle();
      _expectVisibleChoice(t, false);
      t
        ..columns = 40
        ..resize();
      await t.settle();
      _expectVisibleChoice(t, false);
      t.type('\r');
      expect(await answer, const PromptAnswered(false));
      await session.close();
    });

    test('Enter gives the highlighted answer and arrows move it', () async {
      final t = _Terminal();
      final session = t.open();
      final first = session.confirm('Overwrite?', initialValue: true);
      await t.settle();
      t.type('\r');
      expect(await first, const PromptAnswered(true));

      final second = session.confirm('Overwrite?', initialValue: true);
      await t.settle();
      t.type('\x1b[C');
      await t.settle();
      expect(t.screen.lines.last, '  ○ Yes / ● No');
      t.type('\r');
      expect(await second, const PromptAnswered(false));
      await session.close();
    });

    test(
      'h, l, Tab, and the vertical arrows move between the answers',
      () async {
        final t = _Terminal();
        final session = t.open();
        final answer = session.confirm('Overwrite?', initialValue: true);
        await t.settle();
        for (final (key, shown) in const [
          ('l', '  ○ Yes / ● No'),
          ('h', '  ● Yes / ○ No'),
          ('\t', '  ○ Yes / ● No'),
          ('\x1b[A', '  ● Yes / ○ No'),
          ('\x1b[B', '  ○ Yes / ● No'),
        ]) {
          t.type(key);
          await t.settle();
          expect(
            t.screen.lines.last,
            shown,
            reason: 'after ${jsonEncode(key)}',
          );
        }
        t.type('\r');
        expect(await answer, const PromptAnswered(false));
        await session.close();
      },
    );
  });

  group('select', () {
    const options = [
      PromptOption(value: 'min', label: 'minimal', hint: 'one file'),
      PromptOption(value: 'full', label: 'full'),
      PromptOption(value: 'cli', label: 'cli'),
    ];

    test('moves with arrows, j and k, Home and End', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.select('Template', options: options);
      await t.settle();
      expect(t.screen.lines, [
        '◆ Template',
        '  ● minimal  one file',
        '  ○ full',
        '  ○ cli',
      ]);
      expect(t.screen.cursorVisible, isFalse);

      t.type('j');
      await t.settle();
      expect(t.screen.lines[2], '  ● full');
      t.type('\x1b[F');
      await t.settle();
      expect(t.screen.lines[3], '  ● cli');
      t.type('k');
      t.type('\x1b[H');
      t.type('\x1b[B');
      await t.settle();
      t.type('\r');
      expect(await answer, const PromptAnswered('full'));
      expect(t.screen.lines.first, '◇ Template full');
      await session.close();
    });

    test('shows a bounded window that follows the highlight', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.select(
        'Pick',
        options: [
          for (var i = 0; i < 10; i++) PromptOption(value: i, label: 'item $i'),
        ],
        maxVisible: 3,
      );
      await t.settle();
      expect(t.screen.lines, [
        '◆ Pick  1/10',
        '  ● item 0',
        '  ○ item 1',
        '  ○ item 2',
      ]);
      t.type('jjjj');
      await t.settle();
      expect(t.screen.lines, [
        '◆ Pick  5/10',
        '  ○ item 2',
        '  ○ item 3',
        '  ● item 4',
      ]);
      t.type('\r');
      expect(await answer, const PromptAnswered(4));
      await session.close();
    });

    test('Page Down and Page Up move by the visible window', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.select(
        'Pick',
        options: [
          for (var i = 0; i < 10; i++) PromptOption(value: i, label: 'item $i'),
        ],
        maxVisible: 3,
      );
      await t.settle();
      t.type('\x1b[6~');
      await t.settle();
      expect(t.screen.lines.first, '◆ Pick  4/10');
      t.type('\x1b[6~\x1b[6~\x1b[6~');
      await t.settle();
      expect(t.screen.lines.first, '◆ Pick  10/10', reason: 'stops at the end');
      t.type('\x1b[5~');
      await t.settle();
      expect(t.screen.lines, [
        '◆ Pick  7/10',
        '  ● item 6',
        '  ○ item 7',
        '  ○ item 8',
      ]);
      t.type('\r');
      expect(await answer, const PromptAnswered(6));
      await session.close();
    });

    test('a short terminal bounds the rows the question takes', () async {
      final t = _Terminal(lines: 4);
      final session = t.open();
      final answer = session.select(
        'Pick',
        options: [
          for (var i = 0; i < 10; i++) PromptOption(value: i, label: 'item $i'),
        ],
      );
      await t.settle();
      expect(t.screen.lines, hasLength(3));
      t.type('\x1b');
      await t.settle();
      expect(
        await answer,
        const PromptCancelled<int>(PromptCancelReason.escape),
      );
      await session.close();
    });

    test('rejects an empty list or an initial index outside it', () {
      final t = _Terminal();
      final session = t.open();
      expect(
        () => session.select<int>('Pick', options: const []),
        throwsArgumentError,
      );
      expect(
        () => session.select('Pick', options: options, initialIndex: 3),
        throwsArgumentError,
      );
      expect(
        () => session.select('Pick', options: options, maxVisible: 0),
        throwsArgumentError,
      );
      expect(t.input.listens, 0);
    });
  });

  group('text', () {
    test('edits one line of Unicode text', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.text('Name', placeholder: 'my_app');
      await t.settle();
      expect(t.screen.lines, ['◆ Name', '  my_app']);
      expect(t.screen.cursorVisible, isTrue);
      expect(t.screen.cursor, (row: 1, column: 2));

      t.type('héllo 👋x');
      t.type('\x7f');
      await t.settle();
      expect(t.screen.lines[1], '  héllo 👋');
      t.type('\x1b[H');
      t.type('¡');
      t.type('\r');
      expect(await answer, const PromptAnswered('¡héllo 👋'));
      expect(t.screen.lines.first, '◇ Name ¡héllo 👋');
      await session.close();
    });

    test('a pasted text is inserted as typed', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.text('Token');
      await t.settle();
      expect(t.screen.bracketedPaste, isTrue);
      t.type('\x1b[200~abc 123\x1b[201~');
      t.type('\r');
      expect(await answer, const PromptAnswered('abc 123'));
      await session.close();
    });

    test('a pasted line break does not end or empty the line', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.text('Token');
      await t.settle();
      t.type('\x1b[200~abc\ndef\n\x1b[201~');
      await t.settle();
      expect(t.screen.lines.last, '  abc def', reason: 'still open');
      t.type('\r');
      expect(await answer, const PromptAnswered('abc def'));
      await session.close();
    });

    test(
      'a paste leaves out escape sequences and control characters',
      () async {
        final t = _Terminal();
        final session = t.open();
        final answer = session.text('Token');
        await t.settle();
        const link = '\x1b]8;;https://x\x1b\\link\x1b]8;;\x1b\\';
        t.type('\x1b[200~\x1b[31mred\x1b[0m\tok\x07$link\x1b[201~');
        await t.settle();
        t.type('\r');
        expect(await answer, const PromptAnswered('red oklink'));
        await session.close();
      },
    );

    test('an initial value must be one line of printable text', () async {
      final t = _Terminal();
      final session = t.open();
      for (final value in const [
        'a\nb',
        'tab\there',
        '\x1b[31mred',
        'del\x7f',
      ]) {
        expect(
          () => session.text('Name', initialValue: value),
          throwsArgumentError,
          reason: jsonEncode(value),
        );
      }
      expect(t.input.listens, 0);
      await session.close();
    });

    test('a rejected text stays with the reason below it', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.text(
        'Port',
        initialValue: 'abc',
        validator: (value) =>
            int.tryParse(value) == null ? 'Enter a number.' : null,
      );
      await t.settle();
      t.type('\r');
      await t.settle();
      expect(t.screen.lines, ['▲ Port', '  abc', '  Enter a number.']);

      t.type('\x7f\x7f\x7f');
      await t.settle();
      expect(t.screen.lines, ['◆ Port', ''], reason: 'typing clears it');
      t.type('8080\r');
      expect(await answer, const PromptAnswered('8080'));
      expect(t.screen.lines, ['◇ Port 8080', '']);
      await session.close();
    });

    test('a sensitive answer is masked and left out of the receipt', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.text('API key', sensitive: true);
      await t.settle();
      t.type('s3cret');
      await t.settle();
      expect(t.screen.lines[1], '  ••••••');
      t.type('\r');
      expect(await answer, const PromptAnswered('s3cret'));
      expect(t.screen.lines.first, '◇ API key (hidden)');
      expect(t.screen.history.join(), isNot(contains('s3cret')));
      await session.close();
    });
  });

  group('cancellation', () {
    test('Escape cancels', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.text('Name');
      await t.settle();
      t.type('\x1b');
      expect(
        await answer,
        const PromptCancelled<String>(PromptCancelReason.escape),
      );
      expect(t.screen.lines.first, '■ Name cancelled');
      expect(t.input.echoMode, isTrue);
      await session.close();
    });

    test('Ctrl+C as a key or a signal interrupts without exiting', () async {
      final t = _Terminal();
      final session = t.open();
      final byKey = session.confirm('Go?', initialValue: true);
      await t.settle();
      t.type('\x03');
      expect(
        await byKey,
        const PromptCancelled<bool>(PromptCancelReason.interrupt),
      );
      expect(t.screen.lines.first, '■ Go? interrupted');

      final bySignal = session.confirm('Go?', initialValue: true);
      await t.settle();
      expect(t.interruptListeners, 1, reason: 'watched while asking only');
      t.interrupt();
      expect(
        await bySignal,
        const PromptCancelled<bool>(PromptCancelReason.interrupt),
      );
      expect(t.interruptListeners, 0);
      expect(t.resizeListeners, 0);
      await session.close();
    });

    test(
      'the end of input cancels and makes later questions unavailable',
      () async {
        final t = _Terminal();
        final session = t.open();
        final answer = session.text('Name');
        await t.settle();
        await t.input.end();
        expect(
          await answer,
          const PromptCancelled<String>(PromptCancelReason.endOfInput),
        );
        expect(t.input.lineMode, isTrue);
        expect(session.isInteractive, isFalse);
        expect(
          await session.confirm('Again?', initialValue: true),
          isA<PromptUnavailable<bool>>(),
        );
        await session.close();
      },
    );

    test('a read error ends the question with that error', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.text('Name');
      await t.settle();
      final error = StateError('read failed');
      t.input.fail(error);
      await expectLater(answer, throwsA(same(error)));
      expect(t.input.lineMode, isTrue);
      expect(t.input.echoMode, isTrue);
      expect(t.screen.cursorVisible, isTrue);
      await session.close();
    });

    test('a throwing validator ends the question with its error', () async {
      final uncaught = <Object>[];
      final error = StateError('validator failed');
      await runZonedGuarded(() async {
        final t = _Terminal();
        final session = t.open();
        final answer = session.text('Name', validator: (_) => throw error);
        await t.settle();
        t.type('x\r');
        await expectLater(answer, throwsA(same(error)));
        expect(t.input.lineMode, isTrue);
        expect(t.input.echoMode, isTrue);
        expect(t.screen.cursorVisible, isTrue);
        expect(t.screen.bracketedPaste, isFalse);
        expect(t.screen.lines, [''], reason: 'its rows are erased');

        // The session stays usable.
        final next = session.confirm('Go on?', initialValue: true);
        await t.settle();
        t.type('y');
        expect(await next, const PromptAnswered(true));
        await session.close();
      }, (error, _) => uncaught.add(error));
      expect(uncaught, isEmpty, reason: 'the error went to the future');
    });

    test(
      'an output failure during a question ends it with that error',
      () async {
        final uncaught = <Object>[];
        final error = StateError('terminal gone');
        await runZonedGuarded(() async {
          final t = _Terminal();
          final session = t.open();
          final answer = session.select(
            'Pick',
            options: const [
              PromptOption(value: 1, label: 'one'),
              PromptOption(value: 2, label: 'two'),
            ],
          );
          await t.settle();
          t.failWrites = error;
          t.type('j');
          await expectLater(answer, throwsA(same(error)));
          expect(t.input.lineMode, isTrue);
          expect(t.input.echoMode, isTrue);
          expect(t.resizeListeners, 0);
          expect(t.interruptListeners, 0);
          t.failWrites = null;
          await session.close();
        }, (error, _) => uncaught.add(error));
        expect(uncaught, isEmpty);
      },
    );

    test('an answer stands when its receipt cannot be written', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.confirm('Go?', initialValue: true);
      await t.settle();
      t
        ..failWrites = StateError('terminal gone')
        ..type('y');
      expect(await answer, const PromptAnswered(true));
      expect(t.input.lineMode, isTrue);
      expect(t.input.echoMode, isTrue);
      t.failWrites = null;
      await session.close();
    });

    test('input that is no longer a terminal makes it unavailable', () async {
      final t = _Terminal();
      final session = t.open();
      t.input.terminal = false;
      final answer = session.confirm('Go?', initialValue: true);
      expect(
        await answer,
        const PromptUnavailable<bool>(
          'Standard input is no longer a terminal.',
        ),
      );
      expect(t.screen.lines, ['']);
      expect(t.screen.cursorVisible, isTrue);
      expect(t.screen.bracketedPaste, isFalse);
      expect(t.resizeListeners, 0);
      expect(t.interruptListeners, 0);
      await session.close();
    });

    test(
      'an output failure ends the question and restores the modes',
      () async {
        final error = StateError('terminal gone');
        final t = _Terminal();
        final session = t.open();
        t.failWrites = error;
        final answer = session.confirm('Go?', initialValue: true);
        await expectLater(answer, throwsA(same(error)));
        expect(t.input.lineMode, isTrue);
        expect(t.input.echoMode, isTrue);
        t.failWrites = null;
        await session.close();
      },
    );

    test('a terminal that cannot change modes is left as it was', () async {
      final t = _Terminal()..input.failModeChange = StateError('no tty');
      final session = t.open();
      await expectLater(
        session.confirm('Go?', initialValue: true),
        throwsStateError,
      );
      expect(t.input.lineMode, isTrue);
      expect(t.input.echoMode, isTrue);
      expect(t.screen.cursorVisible, isTrue);
      expect(t.screen.bracketedPaste, isFalse);
      await session.close();
    });

    test('closing the session ends an open question', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.text('Name');
      await t.settle();
      await session.close();
      expect(await answer, isA<PromptUnavailable<String>>());
      expect(t.screen.lines, ['']);
      expect(t.input.cancelled, isTrue);
      expect(t.resizeListeners, 0);
      expect(t.interruptListeners, 0);
      expect(() => session.text('Again'), throwsStateError);
    });

    test('closing reports a failed echo restore after releasing the input, '
        'and the question stays unavailable', () async {
      final t = _Terminal();
      final session = t.open(accessible: true);
      final answer = session.text('Password', sensitive: true);
      await t.settle();
      expect(t.input.echoMode, isFalse);
      final restore = StateError('echo restore failed');
      t.input.failEchoRestore = restore;

      await expectLater(session.close(), throwsA(same(restore)));
      expect(await answer, isA<PromptUnavailable<String>>());
      expect(t.input.cancels, 1, reason: 'the input is released once');
      expect(t.interruptListeners, 0);
      expect(() => session.text('Again'), throwsStateError);
      await session.close();
      expect(t.input.cancels, 1);
    });

    test('closing reports the first failure when releasing the input fails '
        'too', () async {
      final t = _Terminal();
      final session = t.open(accessible: true);
      final answer = session.text('Password', sensitive: true);
      await t.settle();
      final restore = StateError('echo restore failed');
      t.input
        ..failEchoRestore = restore
        ..failCancel = StateError('cancel failed');

      await expectLater(session.close(), throwsA(same(restore)));
      expect(await answer, isA<PromptUnavailable<String>>());
      expect(t.input.cancels, 1);
    });

    test('closing reports a failed input release', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.text('Name');
      await t.settle();
      final cancel = StateError('cancel failed');
      t.input.failCancel = cancel;

      await expectLater(session.close(), throwsA(same(cancel)));
      expect(await answer, isA<PromptUnavailable<String>>());
      expect(t.input.cancels, 1);
      expect(t.input.lineMode, isTrue);
      expect(t.input.echoMode, isTrue);
    });
  });

  group('session', () {
    test('one subscription serves every question, paused between', () async {
      final t = _Terminal();
      final session = t.open();
      expect(t.input.listens, 0, reason: 'nothing is read before a question');

      final first = session.confirm('One?', initialValue: true);
      await t.settle();
      t.type('y');
      expect(await first, const PromptAnswered(true));
      expect(t.input.paused, isTrue);

      // Typed between questions, the keys wait for the next one.
      t.type('n');
      final second = session.confirm('Two?', initialValue: true);
      expect(await second, const PromptAnswered(false));
      expect(t.input.listens, 1);
      await session.close();
      expect(t.input.cancelled, isTrue);
    });

    test('a second question while one is open is refused', () async {
      final t = _Terminal();
      final session = t.open();
      final first = session.confirm('One?', initialValue: true);
      expect(
        () => session.confirm('Two?', initialValue: true),
        throwsStateError,
      );
      await t.settle();
      t.type('y');
      expect(await first, const PromptAnswered(true));
      await session.close();
    });

    test('keys after the answer are not taken as another answer', () async {
      final t = _Terminal();
      final session = t.open();
      final first = session.text('One');
      await t.settle();
      t.type('a\r\r\r');
      expect(await first, const PromptAnswered('a'));
      final second = session.text('Two', initialValue: 'b');
      await t.settle();
      expect(t.screen.lines.last, '  b', reason: 'still open');
      t.type('\r');
      expect(await second, const PromptAnswered('b'));
      await session.close();
    });

    test('the keys after a y in the same read are dropped', () async {
      final t = _Terminal();
      final session = t.open();
      final first = session.confirm('One?', initialValue: false);
      await t.settle();
      t.type('yn');
      expect(await first, const PromptAnswered(true));
      final second = session.confirm('Two?', initialValue: true);
      await t.settle();
      expect(t.screen.lines, [
        '◇ One? Yes',
        '◆ Two?',
        '  ● Yes / ○ No',
      ], reason: 'still open');
      t.type('\r');
      expect(await second, const PromptAnswered(true));
      await session.close();
    });

    test('without a terminal every question is unavailable at once', () async {
      final t = _Terminal();
      final session = t.open(unavailable: 'Standard input is not a terminal.');
      expect(session.isInteractive, isFalse);
      expect(
        await session.confirm('Go?', initialValue: true),
        const PromptUnavailable<bool>('Standard input is not a terminal.'),
      );
      expect(t.input.listens, 0, reason: 'a pipe is never read');
      expect(t.writes, isEmpty);
      await session.close();
    });

    test('a terminal that shrinks redraws the question at its width', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.text('A fairly long question about names');
      await t.settle();
      expect(t.screen.lines.first, '◆ A fairly long question about names');

      t.columns = 20;
      t.resize();
      await t.settle();
      expect(t.screen.lines.first, '◆ A fairly long ...');
      t.type('\r');
      expect(await answer, const PromptAnswered(''));
      await session.close();
    });

    test('a resize notification redraws even at the same size', () async {
      final t = _Terminal();
      final session = t.open();
      final answer = session.confirm('Go?', initialValue: true);
      await t.settle();
      final before = t.writes.length;
      t.resize();
      await t.settle();
      expect(t.writes.length, greaterThan(before));
      expect(t.screen.lines, ['◆ Go?', '  ● Yes / ○ No']);
      t.type('y');
      await answer;
      await session.close();
    });

    test('a polled resize at the same size draws nothing', () async {
      final t = _Terminal();
      final session = t.open(resizesArePolls: true);
      final answer = session.confirm('Go?', initialValue: true);
      await t.settle();
      final before = t.writes.length;
      t.resize();
      await t.settle();
      expect(t.writes.length, before);

      t.columns = 12;
      t.resize();
      await t.settle();
      expect(t.writes.length, greaterThan(before));
      t.type('y');
      await answer;
      await session.close();
    });

    test('a taller or shorter terminal resizes a select window', () async {
      final t = _Terminal(lines: 5);
      final session = t.open();
      final answer = session.select(
        'Pick',
        options: [
          for (var i = 0; i < 10; i++) PromptOption(value: i, label: 'item $i'),
        ],
      );
      await t.settle();
      expect(t.screen.lines, hasLength(4));
      t.lines = 8;
      t.resize();
      await t.settle();
      expect(t.screen.lines, hasLength(7));
      t.type('\r');
      expect(await answer, const PromptAnswered(0));
      await session.close();
    });

    test('a one-column terminal shows blank rows until it widens', () async {
      final t = _Terminal(columns: 1);
      final session = t.open();
      final answer = session.confirm('Go?', initialValue: true);
      await t.settle();
      expect(t.screen.lines, ['', '']);
      expect(t.screen.widestDrawnRow, 0);
      t.columns = 20;
      t.resize();
      await t.settle();
      expect(t.screen.lines, ['◆ Go?', '  ● Yes / ○ No']);
      t.type('y');
      expect(await answer, const PromptAnswered(true));
      await session.close();
    });

    test(
      "the terminal's own colors, so its theme keeps them readable",
      () async {
        final t = _Terminal();
        final session = t.open();
        final answer = session.select(
          'Pick',
          options: const [
            PromptOption(value: 1, label: 'one', hint: 'first'),
            PromptOption(value: 2, label: 'two'),
          ],
        );
        await t.settle();
        final drawn = t.writes.join();
        expect(drawn, isNot(contains('38;2;')), reason: 'no fixed RGB shades');
        expect(drawn, contains('\x1b[0;36m◆'), reason: 'cyan, as themed');
        expect(drawn, contains('\x1b[0;2m'), reason: 'secondary text is dim');
        t.type('\r');
        await answer;
        expect(t.writes.last, contains('\x1b[0;32m◇'));
        expect(t.writes.join(), isNot(contains('38;2;')));
        await session.close();
      },
    );

    test('without color, a placeholder and hints are still dim', () async {
      final t = _Terminal();
      final session = t.open(colors: false);
      final answer = session.text('Name', placeholder: 'my_app');
      await t.settle();
      expect(t.screen.lines, ['◆ Name', '  my_app']);
      expect(t.writes.join(), contains('\x1b[0;2mmy_app'));
      t.type('x');
      await t.settle();
      expect(t.screen.lines, ['◆ Name', '  x'], reason: 'gone once typing');
      t.type('\r');
      await answer;
      await session.close();
    });

    test('monochrome output writes no color', () async {
      final t = _Terminal();
      final session = t.open(colors: false);
      final answer = session.confirm('Go?', initialValue: true);
      await t.settle();
      t.type('y');
      await answer;
      expect(t.writes.join(), isNot(contains('38;2;')));
      expect(t.screen.lines.first, '◇ Go? Yes');
      await session.close();
    });
  });

  group('standard input', () {
    test('a second session waits until the first gives the input up', () async {
      final t = _Terminal();
      final stdin = SharedStdinInputSource(t.input);
      final first = t.open(through: stdin);
      final second = t.open(through: stdin);

      final asked = first.confirm('One?', initialValue: true);
      await t.settle();
      expect(second.isInteractive, isFalse);
      expect(
        await second.confirm('Two?', initialValue: true),
        isA<PromptUnavailable<bool>>(),
        reason: 'the first session holds standard input',
      );
      t.type('y');
      expect(await asked, const PromptAnswered(true));
      expect(
        await second.confirm('Two?', initialValue: true),
        isA<PromptUnavailable<bool>>(),
        reason: 'held between questions too',
      );

      await first.close();
      final next = second.confirm('Two?', initialValue: true);
      await t.settle();
      t.type('n');
      expect(await next, const PromptAnswered(false));
      expect(t.input.listens, 1, reason: 'the one subscription moved over');
      await second.close();
    });

    test('once released, standard input is not read again', () async {
      final t = _Terminal();
      final stdin = SharedStdinInputSource(t.input);
      final first = t.open(through: stdin);
      final asked = first.confirm('One?', initialValue: true);
      await t.settle();
      t.type('y');
      await asked;
      await first.close();
      await Future<void>.delayed(Duration.zero);
      expect(t.input.cancelled, isTrue, reason: 'the program can exit');

      final later = t.open(through: stdin);
      expect(later.isInteractive, isFalse);
      final answer = await later.confirm('Again?', initialValue: true);
      expect(answer, isA<PromptUnavailable<bool>>());
      expect(t.writes.join(), isNot(contains('Again?')));
      await later.close();
    });

    test('an app that takes the input over in the same turn reports its '
        'own key handler failures', () async {
      final t = _Terminal();
      final stdin = SharedStdinInputSource(t.input);
      final promptErrors = <Object>[];
      final appErrors = <Object>[];
      final keys = <String>[];
      final failure = StateError('key handler failed');
      late StdinInputDriver driver;

      final done = Completer<void>();
      unawaited(
        runZonedGuarded(() async {
          final session = t.open(through: stdin);
          final asked = session.confirm('One?', initialValue: true);
          await t.settle();
          t.type('y');
          await asked;
          await session.close();
          // The app starts in the turn the session closes, in its own zone.
          runZonedGuarded(() {
            final dispatcher = InputDispatcher()
              ..onKey((event) {
                keys.add(event.character ?? '');
                if (event.character == 'x') throw failure;
              });
            driver = StdinInputDriver(dispatcher, source: stdin);
            expect(driver.start(), isTrue);
          }, (error, _) => appErrors.add(error));
          done.complete();
        }, (error, _) => promptErrors.add(error)),
      );
      await done.future;

      t
        ..type('a')
        ..type('x');
      await Future<void>.delayed(Duration.zero);
      expect(keys, ['a', 'x']);
      expect(appErrors, [same(failure)]);
      expect(promptErrors, isEmpty);
      driver.stop();
    });
  });

  group('receipt', () {
    String receiptText(String write) => write
        .split('\n')
        .first
        .replaceAll(RegExp(r'\x1b\[[0-9;]*[AJm]'), '')
        .replaceAll('\r', '');

    test('a long answer is cut to the row the question took', () async {
      final t = _Terminal(columns: 20);
      final session = t.open();
      final value = 'x' * 60;
      final answer = session.text('Name', initialValue: value);
      await t.settle();
      t.screen.widestDrawnRow = 0;
      t.type('\r');
      expect(await answer, PromptAnswered(value));
      expect(t.screen.lines, ['◇ Name xxxxxxxxx...', '']);
      expect(t.screen.widestDrawnRow, lessThanOrEqualTo(19));
      await session.close();
    });

    test('a long message is cut when cancelled', () async {
      final t = _Terminal(columns: 24);
      final session = t.open();
      final answer = session.text('x' * 60);
      await t.settle();
      t.screen.widestDrawnRow = 0;
      t.type('\x1b');
      expect(
        await answer,
        const PromptCancelled<String>(PromptCancelReason.escape),
      );
      expect(t.screen.lines, [startsWith('■ '), '']);
      final row = t.screen.lines.first;
      expect(terminalStringWidth(row), lessThanOrEqualTo(23));
      expect(row, endsWith('...'));
      expect(row, isNot(contains('cancelled')));
      await session.close();
    });

    test('the cut keeps whole graphemes', () async {
      for (final value in ['日本語のラベル' * 4, 'e\u0301' * 20, '👩‍💻' * 10]) {
        final t = _Terminal(columns: 18);
        final session = t.open();
        final answer = session.text('Name', initialValue: value);
        await t.settle();
        t.screen.widestDrawnRow = 0;
        t.type('\r');
        expect(await answer, PromptAnswered(value));
        // Measure the written text directly because the fake draws by rune.
        final row = receiptText(t.writes.last);
        expect(terminalStringWidth(row), lessThanOrEqualTo(17));
        expect(row, endsWith('...'));
        final kept = row.substring(0, row.length - 3);
        final full = '◇ Name $value'.characters;
        expect(kept.characters, full.take(kept.characters.length));
        expect(kept.characters, isNot(contains('\u0301')));
        final next = full.elementAt(kept.characters.length);
        expect(terminalStringWidth('$kept$next...'), greaterThan(17));
        await session.close();
      }
    });

    test('styles are applied after the cut', () async {
      Future<String> writeReceipt({required bool colors}) async {
        final t = _Terminal(columns: 20);
        final session = t.open(colors: colors);
        final value = 'x' * 60;
        final answer = session.text('Name', initialValue: value);
        await t.settle();
        t.screen.widestDrawnRow = 0;
        t.type('\r');
        expect(await answer, PromptAnswered(value));
        final write = t.writes.last;
        await session.close();
        return write;
      }

      final styled = await writeReceipt(colors: true);
      final plain = await writeReceipt(colors: false);
      expect(receiptText(styled), receiptText(plain));
      expect(terminalStringWidth(receiptText(styled)), lessThanOrEqualTo(19));
      expect(styled, contains('\x1b[0;32m◇\x1b[0m'));
      expect(styled, contains('\x1b[0;2mxxxxxxxxx...\x1b[0m'));
    });

    test('a grapheme can span the message and answer', () async {
      final t = _Terminal(columns: 10);
      final session = t.open();
      const value = '\uFE0Fxx';
      final answer = session.text('Name', initialValue: value);
      await t.settle();
      t.screen.widestDrawnRow = 0;
      t.type('\r');
      expect(await answer, const PromptAnswered(value));
      final row = receiptText(t.writes.last);
      expect(terminalStringWidth(row), 9);
      expect(row, '◇ Name...');
      await session.close();
    });

    test('a sensitive answer stays hidden when cut', () async {
      final t = _Terminal(columns: 12);
      final session = t.open();
      const secret = '0123456789abcdefghijklmnopqrstuvwxyzABCD';
      final answer = session.text('API key', sensitive: true);
      await t.settle();
      t.type(secret);
      await t.settle();
      t.screen.widestDrawnRow = 0;
      t.type('\r');
      expect(await answer, const PromptAnswered(secret));
      final row = t.screen.lines.first;
      expect(terminalStringWidth(row), lessThanOrEqualTo(11));
      expect(row, endsWith('...'));
      expect(
        '◇ API key (hidden)',
        startsWith(row.substring(0, row.length - 3)),
      );
      final history = t.screen.history.join();
      expect(history, isNot(contains(secret)));
      for (var i = 0; i <= secret.length - 4; i++) {
        expect(history, isNot(contains(secret.substring(i, i + 4))));
      }
      await session.close();
    });

    for (final columns in const [1, 2, 3, 4, 5, 24, 40, 60, 80, 120]) {
      test('every receipt fits a terminal $columns columns wide', () async {
        final t = _Terminal(columns: columns);
        final session = t.open();
        var widest = 0;
        Future<void> measure() async {
          await t.settle();
          if (t.screen.widestDrawnRow > widest) {
            widest = t.screen.widestDrawnRow;
          }
        }

        final select = session.select(
          'Which of these long option labels do you prefer?',
          options: const [
            PromptOption(value: 1, label: 'a label that will not fit'),
            PromptOption(value: 2, label: '日本語のラベル', hint: 'wide'),
          ],
        );
        await measure();
        t.type('j');
        await measure();
        t.screen.widestDrawnRow = 0;
        t.type('\r');
        expect(await select, const PromptAnswered(2));
        await measure();
        t.screen.widestDrawnRow = 0;
        final text = session.text('Name', initialValue: 'x' * 200);
        await measure();
        t.type('\x1b[H');
        await measure();
        t.screen.widestDrawnRow = 0;
        t.type('\r');
        expect(await text, PromptAnswered('x' * 200));
        await measure();
        expect(
          widest,
          lessThan(columns < 2 ? 2 : columns),
          reason: 'a row never reaches the last column, where it would wrap',
        );
        if (columns <= 5) {
          expect(
            t.screen.lines.first,
            ['', '.', '..', '...', '◇...'][columns - 1],
          );
          if (columns == 1) expect(widest, 0);
        }
        await session.close();
      });
    }

    test('the receipt uses the width at the time of the answer', () async {
      final t = _Terminal();
      final session = t.open();
      final value = 'x' * 60;
      final answer = session.text('Name', initialValue: value);
      await t.settle();
      t.columns = 12;
      t.screen.widestDrawnRow = 0;
      t.type('\r');
      expect(await answer, PromptAnswered(value));
      expect(t.screen.lines, ['◇ Name x...', '']);
      expect(t.screen.widestDrawnRow, lessThanOrEqualTo(11));
      await session.close();
    });

    test(
      'a failed size read keeps the width the rows were laid out at',
      () async {
        final t = _Terminal(columns: 20);
        final session = t.open();
        final value = 'x' * 60;
        final answer = session.text('Name', initialValue: value);
        await t.settle();
        t.failColumns = StateError('the terminal reports no size');
        t.type('\r');
        expect(await answer, PromptAnswered(value));
        expect(t.screen.lines, ['◇ Name xxxxxxxxx...', '']);
        await session.close();
      },
    );

    test('accessible mode writes the full answer', () async {
      final t = _Terminal(columns: 12);
      final session = t.open(accessible: true);
      final value = 'x' * 60;
      final answer = session.text('Name');
      await t.settle();
      t.screen.widestDrawnRow = 0;
      t.type('$value\n');
      expect(await answer, PromptAnswered(value));
      expect(t.writes.last, 'Answer: $value\n');
      expect(t.writes.join(), isNot(contains('\x1b')));
      await session.close();
    });
  });

  group('accessible mode', () {
    test('asks in plain lines and reads a typed line', () async {
      final t = _Terminal();
      final session = t.open(accessible: true);
      final confirm = session.confirm('Deploy now?', initialValue: false);
      await t.settle();
      expect(t.writes.join(), 'Deploy now? [y/N] ');
      expect(t.input.lineMode, isTrue, reason: 'the terminal edits the line');
      expect(t.input.echoMode, isTrue);
      t.type('maybe\n');
      await t.settle();
      expect(
        t.writes.join(),
        endsWith('Answer y for yes or n for no.\nDeploy now? [y/N] '),
      );
      t.type('yes\n');
      expect(await confirm, const PromptAnswered(true));

      final select = session.select(
        'Template',
        options: const [
          PromptOption(value: 'a', label: 'minimal'),
          PromptOption(value: 'b', label: 'full', hint: 'everything'),
        ],
      );
      await t.settle();
      expect(
        t.writes.join(),
        endsWith(
          'Template\n  1. minimal\n  2. full - everything\nChoose 1-2 [1]: ',
        ),
      );
      t.type('3\n2\n');
      expect(await select, const PromptAnswered('b'));
      expect(t.writes.join(), contains('Enter a number from 1 to 2.'));

      final text = session.text(
        'Port',
        initialValue: '80',
        validator: (v) => int.tryParse(v) == null ? 'Enter a number.' : null,
      );
      await t.settle();
      t.type('x\n\n');
      expect(await text, const PromptAnswered('80'));
      expect(
        t.writes.join(),
        isNot(contains('\x1b')),
        reason: 'plain text only',
      );
      expect(t.input.listens, 1);
      await session.close();
    });

    test('lines read together answer the questions in turn', () async {
      final t = _Terminal();
      final session = t.open(accessible: true);
      final first = session.text('First');
      t.input.add([...utf8.encode('one\ntw'), 0xc3]);
      t.input.add([0xa9, ...utf8.encode('\nthree\n')]);
      expect(await first, const PromptAnswered('one'));
      expect(await session.text('Second'), const PromptAnswered('twé'));
      expect(await session.text('Third'), const PromptAnswered('three'));
      await session.close();
    });

    test('a text answer keeps the spaces typed around it', () async {
      final t = _Terminal();
      final session = t.open(accessible: true);
      final text = session.text('Indent');
      t.type('  two  \n');
      expect(await text, const PromptAnswered('  two  '));
      final confirm = session.confirm('Sure?', initialValue: false);
      t.type(' y \n');
      expect(await confirm, const PromptAnswered(true));
      await session.close();
    });

    test('a sensitive answer is read without echo', () async {
      final t = _Terminal();
      final session = t.open(accessible: true);
      final answer = session.text('Password', sensitive: true);
      await t.settle();
      expect(t.input.echoMode, isFalse);
      t.type('hunter2\n');
      expect(await answer, const PromptAnswered('hunter2'));
      expect(t.input.echoMode, isTrue);
      expect(t.writes.join(), isNot(contains('hunter2')));
      await session.close();
    });

    test('Ctrl+C and the end of input cancel', () async {
      final t = _Terminal();
      final session = t.open(accessible: true);
      final interrupted = session.text('Name');
      await t.settle();
      t.interrupt();
      expect(
        await interrupted,
        const PromptCancelled<String>(PromptCancelReason.interrupt),
      );
      final ended = session.text('Name');
      await t.settle();
      await t.input.end();
      expect(
        await ended,
        const PromptCancelled<String>(PromptCancelReason.endOfInput),
      );
      await session.close();
    });
  });
}

/// The terminal a session runs on: a fake standard input, a screen that
/// interprets what the session writes, and the size and signal seams.
final class _Terminal {
  _Terminal({this.columns = 40, this.lines = 24});

  final input = _FakeInput();
  final screen = _Screen();
  final writes = <String>[];
  int columns;
  int lines;
  StateError? failWrites;
  StateError? failColumns;
  final _resizes = StreamController<void>.broadcast(sync: true);
  final _interrupts = StreamController<void>.broadcast(sync: true);

  int get interruptListeners => _interrupts.hasListener ? 1 : 0;

  int get resizeListeners => _resizes.hasListener ? 1 : 0;

  PromptSession open({
    String? unavailable,
    bool accessible = false,
    bool colors = true,
    bool resizesArePolls = false,
    StdinInputSource? through,
  }) => createPromptSessionForTesting(
    output: _Sink(this),
    input: through ?? input,
    columns: () {
      final failure = failColumns;
      if (failure != null) throw failure;
      return columns;
    },
    lines: () => lines,
    resizes: () => _resizes.stream,
    resizesArePolls: resizesArePolls,
    interrupts: () => _interrupts.stream,
    unavailable: unavailable,
    accessible: accessible,
    colors: colors,
  );

  void write(String text) {
    final failure = failWrites;
    if (failure != null) throw failure;
    writes.add(text);
    screen.apply(text, width: columns);
  }

  void type(String keys) => input.add(utf8.encode(keys));

  void resize() => _resizes.add(null);

  void interrupt() => _interrupts.add(null);

  /// Lets the frame timer present what the last keys changed.
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 60));
}

final class _Sink implements StringSink {
  _Sink(this._terminal);

  final _Terminal _terminal;

  @override
  void write(Object? object) => _terminal.write('$object');

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      write(objects.join(separator));

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));

  @override
  void writeln([Object? object = '']) => write('$object\n');
}

/// Expects the confirm question's choice row to show [value], the answer
/// Enter gives, marked as the current choice, in full where it fits.
void _expectVisibleChoice(_Terminal t, bool value) {
  final label = value ? 'Yes' : 'No';
  final row = t.screen.lines.length > 1 ? t.screen.lines[1] : '';
  final width = t.columns - 1;
  final marked = RegExp(r'●\s?(\w+)').firstMatch(row)?.group(1);
  final shown = marked ?? row.trim();
  expect(shown, isNotEmpty, reason: 'row "$row" at $width cells');
  expect(label, startsWith(shown), reason: 'row "$row" at $width cells');
  if (width >= '● $label'.length) {
    expect(shown, label, reason: 'row "$row" at $width cells');
  }
  expect(
    row,
    isNot(contains(value ? '● No' : '● Yes')),
    reason: 'the other choice is never marked',
  );
}

/// Standard input as a single-subscription stream, as Dart's is.
final class _FakeInput implements StdinInputSource {
  final _bytes = StreamController<List<int>>();
  int listens = 0;
  int cancels = 0;
  bool cancelled = false;
  StateError? failModeChange;

  /// Thrown when echo is turned back on.
  StateError? failEchoRestore;

  /// The error cancelling the input completes with.
  StateError? failCancel;
  // The session under test owns and cancels it; this keeps a handle to see
  // whether it is paused.
  // ignore: cancel_subscriptions
  StreamSubscription<List<int>>? _subscription;
  bool _lineMode = true;
  bool _echoMode = true;

  bool get paused => _subscription?.isPaused ?? false;

  /// Whether the input is a terminal; a test can take it away mid-session.
  bool terminal = true;

  @override
  bool get hasTerminal => terminal;

  @override
  bool get lineMode => _lineMode;

  @override
  set lineMode(bool value) {
    final failure = failModeChange;
    if (failure != null && !value) throw failure;
    _lineMode = value;
  }

  @override
  bool get echoMode => _echoMode;

  @override
  set echoMode(bool value) {
    final failure = failModeChange;
    if (failure != null && !value) throw failure;
    final restore = failEchoRestore;
    if (restore != null && value) throw restore;
    _echoMode = value;
  }

  @override
  StreamSubscription<List<int>> listen(void Function(List<int>) onData) {
    listens++;
    _bytes.onCancel = () {
      cancels++;
      cancelled = true;
      final failure = failCancel;
      if (failure != null) return Future<void>.error(failure);
    };
    return _subscription = _bytes.stream.listen(onData);
  }

  void add(List<int> bytes) => _bytes.add(bytes);

  void fail(Object error) => _bytes.addError(error);

  Future<void> end() async {
    await _bytes.close();
    await Future<void>.delayed(Duration.zero);
  }
}

/// Interprets the cursor movement and erasing a session writes, enough to
/// see the rows it leaves on screen.
final class _Screen {
  final List<List<String>> _rows = [<String>[]];
  final history = <String>[];
  int _row = 0;
  int _column = 0;
  bool cursorVisible = true;
  bool bracketedPaste = false;
  int widestDrawnRow = 0;

  ({int row, int column}) get cursor => (row: _row, column: _column);

  List<String> get lines => [for (final row in _rows) row.join().trimRight()];

  void apply(String text, {required int width}) {
    history.add(text);
    final sequence = RegExp(r'\x1b\[([?]?)([0-9;]*)([A-Za-z])');
    var index = 0;
    while (index < text.length) {
      final char = text[index];
      if (char == '\x1b') {
        final match = sequence.matchAsPrefix(text, index);
        if (match == null) throw FormatException('unknown escape', text, index);
        _control(match[1]!, match[2]!, match[3]!);
        index = match.end;
        continue;
      }
      final rune = text.runes.elementAt(text.substring(0, index).runes.length);
      final glyph = String.fromCharCode(rune);
      index += glyph.length;
      switch (glyph) {
        case '\r':
          _column = 0;
        case '\n':
          _row++;
          _column = 0;
          while (_rows.length <= _row) {
            _rows.add(<String>[]);
          }
        default:
          final cells = terminalStringWidth(glyph);
          final row = _rows[_row];
          while (row.length < _column) {
            row.add(' ');
          }
          if (row.length == _column) {
            row.add(glyph);
          } else {
            row[_column] = glyph;
          }
          for (var i = 1; i < cells; i++) {
            if (row.length > _column + i) {
              row[_column + i] = '';
            } else {
              row.add('');
            }
          }
          _column += cells;
          if (_column > widestDrawnRow) widestDrawnRow = _column;
      }
    }
  }

  void _control(String private, String parameters, String command) {
    final n = parameters.isEmpty ? 1 : int.parse(parameters.split(';').first);
    if (private == '?') {
      final on = command == 'h';
      if (parameters == '25') cursorVisible = on;
      if (parameters == '2004') bracketedPaste = on;
      return;
    }
    switch (command) {
      case 'A':
        _row = _row - n < 0 ? 0 : _row - n;
      case 'C':
        _column += n;
      case 'K':
        final row = _rows[_row];
        if (row.length > _column) row.removeRange(_column, row.length);
      case 'J':
        final row = _rows[_row];
        if (row.length > _column) row.removeRange(_column, row.length);
        _rows.removeRange(_row + 1, _rows.length);
      case 'm':
        break;
      default:
        throw FormatException('unexpected control $command');
    }
  }
}
