/// Interactive questions between lines of ordinary command-line output.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:math' as math;

import 'package:characters/characters.dart';
import 'package:meta/meta.dart';

import '../core/ansi_row.dart';
import '../core/buffer.dart';
import '../core/color.dart';
import '../core/grapheme_metrics.dart';
import '../core/input.dart';
import '../core/renderer.dart';
import '../core/stdin_input_driver.dart';
import '../core/terminal_style.dart';
import '../foundation/change_notifier.dart';
import '../foundation/first_error.dart';
import '../foundation/text_editing_controller.dart';
import '../framework/build_context.dart';
import '../framework/widget.dart';
import '../painting/text_layout.dart';
import '../painting/text_span.dart';
import '../painting/text_style.dart';
import '../rendering/flex.dart';
import '../rendering/stack.dart' show StackFit;
import '../widgets/flexible.dart';
import '../widgets/layout_builder.dart';
import '../widgets/row_column.dart';
import '../widgets/sized_box.dart';
import '../widgets/stack.dart';
import '../widgets/text.dart';
import '../widgets/text_input.dart';
import 'inline_host.dart';
import 'tui_binding.dart';

/// How a question asked by a [PromptSession] ended.
///
/// Switch over the three cases:
///
/// ```dart
/// switch (await prompts.confirm('Deploy now?', initialValue: false)) {
///   case PromptAnswered(value: true):
///     deploy();
///   case PromptAnswered(value: false):
///     stderr.writeln('Skipped.');
///   case PromptCancelled(reason: PromptCancelReason.interrupt):
///     exitCode = 130;
///   case PromptCancelled() || PromptUnavailable():
///     exitCode = 1;
/// }
/// ```
@immutable
sealed class PromptResult<T> {
  const PromptResult._();
}

/// The user answered the question with [value].
@immutable
final class PromptAnswered<T> extends PromptResult<T> {
  /// Records the answer [value].
  const PromptAnswered(this.value) : super._();

  /// The answer.
  final T value;

  @override
  bool operator ==(Object other) =>
      other is PromptAnswered<T> && other.value == value;

  @override
  int get hashCode => Object.hash(PromptAnswered, value);

  @override
  String toString() => 'PromptAnswered($value)';
}

/// Why the user left a question without answering it.
enum PromptCancelReason {
  /// The user pressed Escape.
  escape,

  /// The user pressed Ctrl+C.
  ///
  /// The session does not end the program: the application decides what an
  /// interrupt means. Exit code 130 is the convention for a program that
  /// stops because of one.
  interrupt,

  /// The input ended, as when the terminal closed.
  endOfInput,
}

/// The user left the question without answering it, for [reason].
@immutable
final class PromptCancelled<T> extends PromptResult<T> {
  /// Records a question left for [reason].
  const PromptCancelled(this.reason) : super._();

  /// Why the question ended without an answer.
  final PromptCancelReason reason;

  @override
  bool operator ==(Object other) =>
      other is PromptCancelled<T> && other.reason == reason;

  @override
  int get hashCode => Object.hash(PromptCancelled, reason);

  @override
  String toString() => 'PromptCancelled(${reason.name})';
}

/// The question was never asked, for the [reason] given.
///
/// A session asks nothing when there is no terminal to ask on: standard
/// input or the output is redirected, or the terminal cannot move its
/// cursor. Fall back to a flag, an environment variable, or a default.
@immutable
final class PromptUnavailable<T> extends PromptResult<T> {
  /// Records a question that could not be asked, for [reason].
  const PromptUnavailable(this.reason) : super._();

  /// A sentence that says why the question could not be asked.
  final String reason;

  @override
  bool operator ==(Object other) =>
      other is PromptUnavailable<T> && other.reason == reason;

  @override
  int get hashCode => Object.hash(PromptUnavailable, reason);

  @override
  String toString() => 'PromptUnavailable($reason)';
}

/// One choice that [PromptSession.select] offers.
@immutable
final class PromptOption<T> {
  /// Offers [value] under [label], with an optional one-line [hint].
  const PromptOption({required this.value, required this.label, this.hint});

  /// What [PromptSession.select] answers when this option is chosen.
  final T value;

  /// The text the option is shown with.
  final String label;

  /// Muted text shown after the [label] while the option is highlighted.
  final String? hint;
}

/// Asks questions on the terminal, one at a time, between lines of ordinary
/// output.
///
/// A command-line program that needs a decision mid-run — a name for a new
/// project, which template to use, whether to overwrite a file — asks it
/// here, and goes on printing afterwards. Each question takes a few rows
/// below the cursor while it is open. Once it is answered, those rows are
/// replaced by a one-line receipt, so the scrollback keeps a compact record
/// of the choices that were made.
///
/// ```dart
/// final prompts = PromptSession();
/// try {
///   final name = await prompts.text('Project name', placeholder: 'my_app');
///   if (name case PromptAnswered(:final value)) createProject(value);
/// } finally {
///   await prompts.close();
/// }
/// ```
///
/// A question starts at the beginning of the line the cursor is on, so end
/// any partial line of output before asking.
///
/// Questions draw on [output] — standard error unless another terminal
/// stream is given — and read keys from standard input. The session never
/// writes to standard output, never enters the alternate screen, and never
/// enables mouse reporting, so the program's own output stays where it is.
///
/// A question is drawn in the terminal's own cyan, green, yellow, and red,
/// which the terminal's theme shades for its background, light or dark,
/// with secondary text dim rather than gray. Its state is also marked by a
/// symbol — `◆` open, `▲` rejected, `◇` answered, `■` cancelled — so it
/// reads without color too.
///
/// A question needs a terminal on both ends. When standard input or the
/// output is not a terminal, every question returns [PromptUnavailable] at
/// once and standard input is never read, so a pipe given to the program
/// stays the program's to read. [isInteractive] tells which case applies
/// before anything is asked.
///
/// ## Keys
///
/// Every question takes Enter to answer, Escape to cancel, and Ctrl+C to
/// interrupt. A cancelled or interrupted question returns [PromptCancelled];
/// the session never ends the program itself. [confirm] takes `y` and `n`,
/// and the arrow keys, `h`, `l`, or Tab to move between Yes and No.
/// [select] takes the up and down arrows, `k` and `j`, Home, End, Page Up
/// and Page Down. [text] edits one line: the arrow keys, Home and End move,
/// Backspace and Delete erase, and a paste is inserted as typed text, with
/// its line breaks and tabs turned into spaces and other control characters
/// left out.
///
/// Keys that arrive after a question is answered but in the same read as
/// the answering key, as a held key or a quick double press can, are
/// dropped rather than given to the next question, so one Enter answers
/// one question.
///
/// ## Accessible mode
///
/// With `accessible: true` the session asks in plain lines instead: a
/// question is printed, the answer is typed on a line of its own with the
/// terminal's usual line editing, and nothing is redrawn or colored. It
/// suits screen readers and terminals that cannot move the cursor. Escape
/// has no meaning there; Ctrl+C still interrupts.
///
/// ## Terminal state
///
/// While a question is open the session turns off echo and line buffering,
/// enables bracketed paste and, outside a text question, hides the cursor.
/// It restores all of them when the question ends, however it ends:
/// answered, cancelled, interrupted, at the end of input, or because
/// reading, drawing, or starting the question failed. Between questions
/// the terminal is left as the program found it, so Ctrl+C keeps its usual
/// meaning there.
///
/// When the terminal is resized while a question is open, the question is
/// drawn again at the new size. A terminal made narrower may re-wrap the
/// rows already on screen first, and a fragment of them can then stay above
/// the redrawn question, as with [InlineHost].
///
/// ## Standard input
///
/// A Dart program can listen to standard input only once. The session
/// takes it on its first question and holds it until [close], pausing it
/// between questions, so ask every question of a run through one session.
/// Close the session when the last question is answered: an open session
/// keeps the program running. A reader that starts as soon as [close]
/// returns, such as a full-screen app run next, takes standard input over;
/// once a turn of the event loop has passed with no reader, it is released
/// so the program can exit, and nothing can read it again.
///
/// A question returns [PromptUnavailable] when standard input cannot be
/// taken: while a full-screen app or another session reads it, after it has
/// been released, or after it has ended.
final class PromptSession {
  /// Opens a session that asks on [output], which defaults to standard
  /// error.
  ///
  /// Nothing is read or written until the first question. With
  /// [accessible] true, questions are asked in plain lines, as the class
  /// documentation describes. With [colors] false no color is written, the
  /// behavior the `NO_COLOR` convention asks for; the symbols that mark a
  /// question's state are still shown.
  factory PromptSession({
    io.Stdout? output,
    bool accessible = false,
    bool colors = true,
  }) {
    final sink = output ?? io.stderr;
    final input = processStdin;
    final unavailable = _unavailableReason(input, sink, accessible: accessible);
    return PromptSession._(
      output: sink,
      input: input,
      unavailable: unavailable,
      accessible: accessible,
      colors: colors,
      columns: () => sink.terminalColumns,
      lines: () => sink.terminalLines,
      resizes: _terminalResizes,
      resizesArePolls: io.Platform.isWindows,
      interrupts: () => io.ProcessSignal.sigint.watch().map((_) {}),
    );
  }

  PromptSession._({
    required StringSink output,
    required StdinInputSource input,
    required String? unavailable,
    required bool accessible,
    required bool colors,
    required int Function() columns,
    required int Function() lines,
    required Stream<void> Function() resizes,
    required bool resizesArePolls,
    required Stream<void> Function() interrupts,
  }) : _output = output,
       _unavailable = unavailable,
       _accessible = accessible,
       _colors = colors,
       _readColumns = columns,
       _readLines = lines,
       _resizes = resizes,
       _resizesArePolls = resizesArePolls,
       _interrupts = interrupts,
       _input = _SessionInput(input);

  final StringSink _output;
  final String? _unavailable;
  final bool _accessible;
  final bool _colors;
  final int Function() _readColumns;
  final int Function() _readLines;
  final Stream<void> Function() _resizes;

  /// Whether a resize notification only asks to look at the size again, as
  /// on Windows, rather than saying that the terminal changed.
  final bool _resizesArePolls;
  final Stream<void> Function() _interrupts;
  final _SessionInput _input;

  final _TypedLines _lines = _TypedLines();
  _OpenQuestion<Object?>? _active;
  bool _closed = false;

  /// Whether questions are asked, rather than answered at once with
  /// [PromptUnavailable].
  ///
  /// False when standard input or the output is not a terminal, when an
  /// interactive session's terminal cannot move the cursor, while something
  /// else in the program reads standard input, after it has been released
  /// or has ended, and after [close].
  bool get isInteractive =>
      _unavailable == null && _input.available && !_closed;

  /// Asks a yes-or-no question.
  ///
  /// [initialValue] is the answer that is highlighted first, and so the one
  /// Enter gives when the user changes nothing. It has no default: decide
  /// which answer is the safe one for each question.
  ///
  /// Throws [StateError] while another question of this session is open,
  /// and after [close].
  Future<PromptResult<bool>> confirm(
    String message, {
    required bool initialValue,
  }) => _ask(
    () => _accessible
        ? _PlainConfirm(message, initialValue: initialValue)
        : _ConfirmQuestion(message, value: initialValue),
  );

  /// Asks the user to choose one of [options].
  ///
  /// [initialIndex] is the option highlighted first. At most [maxVisible]
  /// options are shown at once, fewer on a short terminal, and the window
  /// scrolls to keep the highlighted option in view.
  ///
  /// Throws [ArgumentError] when [options] is empty, [initialIndex] is not
  /// one of its indices, or [maxVisible] is less than one. Throws
  /// [StateError] while another question of this session is open, and after
  /// [close].
  Future<PromptResult<T>> select<T>(
    String message, {
    required List<PromptOption<T>> options,
    int initialIndex = 0,
    int maxVisible = 7,
  }) {
    if (options.isEmpty) {
      throw ArgumentError.value(options, 'options', 'must not be empty');
    }
    if (initialIndex < 0 || initialIndex >= options.length) {
      throw ArgumentError.value(
        initialIndex,
        'initialIndex',
        'must be an index of options',
      );
    }
    if (maxVisible < 1) {
      throw ArgumentError.value(maxVisible, 'maxVisible', 'must be positive');
    }
    final snapshot = List<PromptOption<T>>.unmodifiable(options);
    return _ask(
      () => _accessible
          ? _PlainSelect<T>(message, snapshot, initialIndex)
          : _SelectQuestion<T>(
              message,
              snapshot,
              initialIndex,
              maxVisible,
              _readLines,
            ),
    );
  }

  /// Asks for one line of text.
  ///
  /// The field starts with [initialValue], and shows [placeholder] while it
  /// is empty. On Enter, [validator] receives the text and returns a message
  /// that says what is wrong with it, or null to accept it. A rejected text
  /// stays in the field with the message below it, so the user can correct
  /// it.
  ///
  /// With [sensitive] true, each typed character is shown as a bullet, and
  /// the receipt left behind says the answer is hidden instead of showing
  /// it.
  ///
  /// Throws [ArgumentError] when [initialValue] holds a line break, a tab,
  /// or another control character, since the field edits one line of
  /// printable text. Throws [StateError] while another question of this
  /// session is open, and after [close].
  Future<PromptResult<String>> text(
    String message, {
    String initialValue = '',
    String? placeholder,
    String? Function(String value)? validator,
    bool sensitive = false,
  }) {
    if (initialValue.runes.any(_isControl)) {
      throw ArgumentError.value(
        initialValue,
        'initialValue',
        'must be one line without control characters',
      );
    }
    return _ask(
      () => _accessible
          ? _PlainText(message, initialValue, validator, sensitive: sensitive)
          : _TextQuestion(
              message,
              initialValue,
              placeholder,
              validator,
              sensitive: sensitive,
            ),
    );
  }

  /// Ends the session and stops reading standard input.
  ///
  /// An open question ends with [PromptUnavailable], and its rows are
  /// erased. Later questions throw [StateError]. A second call does nothing.
  ///
  /// Every step is attempted: the open question gives back the terminal's
  /// modes, and standard input is released. The returned future then fails
  /// with the first of those steps to fail, with its own stack trace, since
  /// the program has to know when the terminal was not restored.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final failures =
        _active?.abandon('The prompt session was closed.') ??
        FirstErrorRecorder();
    Object? releaseError;
    StackTrace? releaseStackTrace;
    try {
      await _input.close();
    } on Object catch (error, stackTrace) {
      releaseError = error;
      releaseStackTrace = stackTrace;
    }
    failures.rethrowFirst();
    if (releaseError != null) {
      Error.throwWithStackTrace(releaseError, releaseStackTrace!);
    }
  }

  /// Opens the question [create] makes: a [_PlainQuestion] or an
  /// [_InteractiveQuestion] answered with a [T].
  Future<PromptResult<T>> _ask<T>(Object Function() create) {
    if (_closed) {
      throw StateError('PromptSession is closed.');
    }
    if (_active != null) {
      throw StateError(
        'Another question of this PromptSession is still open. Await its '
        'answer before asking the next one.',
      );
    }
    final unavailable = _unavailable;
    if (unavailable != null) {
      return Future.value(PromptUnavailable<T>(unavailable));
    }
    final String? blocked;
    try {
      blocked = _input.open();
    } on Object catch (error, stackTrace) {
      return Future.error(error, stackTrace);
    }
    if (blocked != null) {
      return Future.value(PromptUnavailable<T>(blocked));
    }
    final question = create();
    final open = switch (question) {
      _PlainQuestion<T>() => _PlainOpenQuestion<T>(this, question),
      _InteractiveQuestion<T>() => _InteractiveOpenQuestion<T>(this, question),
      _ => throw StateError('Unknown question $question'),
    };
    _active = open;
    // Everything the question starts — its input, frames, and watchers —
    // runs in this zone, so a failure in any of them, a validator's
    // included, ends the question through its future and restores the
    // terminal. A failure after the question has ended belongs to the
    // caller's zone, where it would have gone without this one.
    final caller = Zone.current;
    runZonedGuarded(open.start, (error, stackTrace) {
      if (open._done) {
        caller.handleUncaughtError(error, stackTrace);
      } else {
        open.fail(error, stackTrace);
      }
    });
    return open.result;
  }

  void _release(_OpenQuestion<Object?> question) {
    if (identical(_active, question)) _active = null;
  }
}

String? _unavailableReason(
  StdinInputSource input,
  io.Stdout output, {
  required bool accessible,
}) {
  if (!input.hasTerminal) {
    return 'Standard input is not a terminal.';
  }
  if (!output.hasTerminal) {
    return 'The prompt output is not a terminal.';
  }
  if (accessible) return null;
  if (!InlineHost.canDrawOn(output)) {
    return 'The terminal cannot redraw a question in place. Use accessible '
        'mode to ask in plain lines.';
  }
  return null;
}

/// Opens a session over injected terminal seams.
///
/// [input] stands in for standard input and [output] for the terminal the
/// questions are drawn on. [unavailable], when given, is the reason every
/// question returns [PromptUnavailable].
@internal
@visibleForTesting
PromptSession createPromptSessionForTesting({
  required StringSink output,
  required StdinInputSource input,
  required int Function() columns,
  int Function()? lines,
  Stream<void> Function()? resizes,
  bool resizesArePolls = false,
  Stream<void> Function()? interrupts,
  String? unavailable,
  bool accessible = false,
  bool colors = true,
}) => PromptSession._(
  output: output,
  input: input,
  unavailable: unavailable,
  accessible: accessible,
  colors: colors,
  columns: columns,
  lines: lines ?? () => 24,
  resizes: resizes ?? () => const Stream<void>.empty(),
  resizesArePolls: resizesArePolls,
  interrupts: interrupts ?? () => const Stream<void>.empty(),
);

/// The one subscription to standard input a session holds, shared by every
/// question it asks.
///
/// [open] takes standard input on the first question; each question then
/// reads it through [listen] and cancels when it ends, which pauses it until
/// the next one. [close] gives it back.
final class _SessionInput implements StdinInputSource {
  _SessionInput(this._source);

  final StdinInputSource _source;
  // Held across questions and cancelled in close.
  // ignore: cancel_subscriptions
  StreamSubscription<List<int>>? _subscription;
  // Closed by the reader's cancel, when its question ends.
  // ignore: close_sinks
  StreamController<List<int>>? _reader;
  bool _closed = false;

  /// Called once when the input ends or fails to be read.
  void Function(Object? error, StackTrace? stackTrace)? onEnd;

  /// Whether the input has ended; nothing more will be read from it.
  bool ended = false;

  /// Whether a question could read the input now.
  bool get available {
    if (ended || _closed) return false;
    if (_subscription != null) return true;
    final source = _source;
    return source is! SharedStdinInputSource || source.canListen;
  }

  @override
  bool get hasTerminal => _source.hasTerminal;

  @override
  bool get lineMode => _source.lineMode;

  @override
  set lineMode(bool value) => _source.lineMode = value;

  @override
  bool get echoMode => _source.echoMode;

  @override
  set echoMode(bool value) => _source.echoMode = value;

  /// Takes the input for the session, unless it already holds it, and
  /// leaves it paused. Returns why it cannot be read, or null.
  String? open() {
    if (ended) return 'The input ended before this question.';
    if (_subscription != null) return null;
    try {
      _subscription = _source.listen(_deliver)
        ..onDone(() => _end(null, null))
        ..onError(_end)
        ..pause();
      // Standard input reports that it is taken or spent with a StateError,
      // which here is a reason to decline the question, not a bug.
      // ignore: avoid_catching_errors
    } on StateError catch (error) {
      return error.message;
    }
    return null;
  }

  /// Gives the input to [onData] until the returned subscription is
  /// cancelled. The bytes reach [onData] in the zone this is called from.
  @override
  StreamSubscription<List<int>> listen(void Function(List<int>) onData) {
    final subscription = _subscription;
    if (subscription == null || _reader != null) {
      throw StateError('The prompt session is not reading its input.');
    }
    late final StreamController<List<int>> reader;
    reader = StreamController<List<int>>(
      sync: true,
      onCancel: () {
        if (!identical(_reader, reader)) return;
        _reader = null;
        _subscription?.pause();
      },
    );
    _reader = reader;
    final listened = reader.stream.listen(onData);
    subscription.resume();
    return listened;
  }

  void _deliver(List<int> bytes) => _reader?.add(bytes);

  void _end(Object? error, StackTrace? stackTrace) {
    if (ended) return;
    ended = true;
    final subscription = _subscription;
    _subscription = null;
    if (error != null) {
      // A read error leaves the stream open; nothing more is wanted from it.
      subscription?.cancel().ignore();
    }
    onEnd?.call(error, stackTrace);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
  }
}

Stream<void> _terminalResizes() => io.Platform.isWindows
    ? Stream<void>.periodic(const Duration(milliseconds: 100))
    : io.ProcessSignal.sigwinch.watch().map((_) {});

// ---------------------------------------------------------------------------
// Open questions: the lifecycle shared by both modes.
// ---------------------------------------------------------------------------

abstract base class _OpenQuestion<T> {
  _OpenQuestion(this.session);

  final PromptSession session;
  final Completer<PromptResult<T>> _completer = Completer<PromptResult<T>>();
  // Cancelled when the question releases the terminal.
  // ignore: cancel_subscriptions
  StreamSubscription<void>? _interrupts;
  bool _done = false;

  Future<PromptResult<T>> get result => _completer.future;

  /// Acquires the terminal and shows the question. A failure here is passed
  /// to [fail], which releases whatever was acquired.
  void start() {
    session._input.onEnd = _handleInputEnd;
    _interrupts = session._interrupts().listen(
      (_) => finish(PromptCancelled<T>(PromptCancelReason.interrupt)),
      onError: (Object _) {},
    );
  }

  /// Releases everything the question holds and writes [receipt] in place
  /// of its rows. Every step is attempted; the first failure is returned,
  /// apart from a failure to write to the output, which is ignored.
  FirstErrorRecorder release({required String? receipt});

  /// Writes [text] to the output as the question ends, when a failure can
  /// no longer be shown anywhere.
  void writeFinally(String text) {
    try {
      session._output.write(text);
    } on Object {
      // The output is gone; the outcome stands.
    }
  }

  /// Ends the question with [outcome], once.
  ///
  /// The receipt is written on a best-effort basis: an output that can no
  /// longer be written to does not take back an answer already given. A
  /// failure to restore the terminal's input modes or to release the
  /// question's resources does, since the program has to know of it.
  void finish(PromptResult<T> outcome) {
    if (_done) return;
    _done = true;
    String? receipt;
    try {
      receipt = receiptFor(outcome);
    } on Object {
      // The rows are erased without a receipt.
    }
    final failures = _releaseAll(receipt: receipt);
    try {
      failures.rethrowFirst();
    } on Object catch (error, stackTrace) {
      _completer.completeError(error, stackTrace);
      return;
    }
    _completer.complete(outcome);
  }

  /// Ends the question with [error], once, after releasing the terminal.
  void fail(Object error, StackTrace stackTrace) {
    if (_done) return;
    _done = true;
    _releaseAll(receipt: null);
    _completer.completeError(error, stackTrace);
  }

  /// Ends the question for [PromptSession.close], erasing its rows, with
  /// [PromptUnavailable] for [reason]. Returns the failures of releasing
  /// the terminal, for the session to report; the question's outcome
  /// stands either way.
  FirstErrorRecorder? abandon(String reason) {
    if (_done) return null;
    _done = true;
    final failures = _releaseAll(receipt: null);
    _completer.complete(PromptUnavailable<T>(reason));
    return failures;
  }

  FirstErrorRecorder _releaseAll({required String? receipt}) {
    session._release(this);
    if (session._input.onEnd == _handleInputEnd) {
      session._input.onEnd = null;
    }
    final interrupts = _interrupts;
    _interrupts = null;
    final failures = release(receipt: receipt)
      ..attempt(() => interrupts?.cancel().ignore());
    return failures;
  }

  void _handleInputEnd(Object? error, StackTrace? stackTrace) {
    if (error != null) {
      fail(error, stackTrace ?? StackTrace.empty);
    } else {
      finish(PromptCancelled<T>(PromptCancelReason.endOfInput));
    }
  }

  /// The line left in the scrollback for [outcome].
  String receiptFor(PromptResult<T> outcome);
}

// ---------------------------------------------------------------------------
// Interactive questions.
// ---------------------------------------------------------------------------

const _eraseToEnd = '\x1b[K';
const _eraseBelow = '\x1b[J';
const _hideCursor = '\x1b[?25l';
const _showCursor = '\x1b[?25h';
const _pasteOn = '\x1b[?2004h';
const _pasteOff = '\x1b[?2004l';

/// The colors a question is drawn in.
///
/// A question is drawn on the user's terminal, among the program's own
/// output, on a background the program does not know. So its colors are
/// the terminal's own cyan, green, yellow, and red, written by their SGR
/// codes through [_terminalColors], and the terminal's theme picks shades
/// that read on its background, light or dark. Each is painted here as the
/// xterm value of that color, which only stands in for it. Secondary text
/// is dim rather than gray for the same reason, and text with no color
/// keeps the terminal's own.
abstract final class _Tone {
  /// The open question's symbol and highlighted choice: cyan.
  static const Color active = Color(0, 205 / 255, 205 / 255);

  /// A rejected answer's symbol and message: yellow.
  static const Color attention = Color(205 / 255, 205 / 255, 0);
}

/// The SGR codes the stand-ins of [_Tone] are written as.
const Map<SgrColor, int> _terminalColors = <SgrColor, int>{
  (red: 0, green: 205, blue: 205): _cyan,
  (red: 205, green: 205, blue: 0): _yellow,
};

const int _red = 31;
const int _green = 32;
const int _yellow = 33;
const int _cyan = 36;

/// Secondary text: hints, notes, and the choices not highlighted.
const TextStyle _muted = TextStyle(fontWeight: FontWeight.dim);

/// What a question shows and how it reacts to keys, apart from the keys every
/// question shares.
abstract base class _InteractiveQuestion<T> extends ChangeNotifier {
  _InteractiveQuestion(this.message);

  /// The question, shown on its first row.
  final String message;

  /// Rows the question takes, as of the last [measure].
  int get rows;

  /// Reads what the question's size depends on, such as the terminal's
  /// height, before a frame is laid out.
  void measure() {}

  /// Whether the question shows a text cursor.
  bool get editsText => false;

  /// Whether the question shows a validation message.
  bool get rejected => false;

  /// The answer Enter gives, or null when Enter rejects the current input.
  PromptAnswered<T>? submit();

  /// Handles a key no question shares. Returns the answer it gives, if any.
  PromptAnswered<T>? handleKey(KeyEvent event) => null;

  /// Takes pasted [text]. Only a text question has a use for it.
  void paste(String text) {}

  /// The answer as the receipt shows it.
  String describe(T value);

  Widget build(BuildContext context);
}

final class _InteractiveOpenQuestion<T> extends _OpenQuestion<T> {
  _InteractiveOpenQuestion(super.session, this.question);

  final _InteractiveQuestion<T> question;
  Renderer? _renderer;
  TuiBinding? _binding;
  StdinInputDriver? _driver;
  // Cancelled when the question releases the terminal.
  // ignore: cancel_subscriptions
  StreamSubscription<void>? _resizeSubscription;
  final _Region _region = _Region();
  bool _modesWritten = false;

  /// Width the rows are laid out at: one column narrower than the terminal,
  /// so a full row never wraps.
  int _width = 1;
  int _rows = 1;

  /// Whether the terminal is too narrow to show anything: a single column
  /// is left blank, since writing into it would wrap the line.
  bool _blank = false;

  /// The last frame, encoded for the terminal.
  List<String> _lines = const [];
  ({int x, int y})? _caret;

  void _readWidth() {
    final columns = session._readColumns();
    _blank = columns < 2;
    _width = _rowWidth(columns);
  }

  @override
  void start() {
    super.start();
    _readWidth();
    question.measure();
    _rows = question.rows;
    final renderer = Renderer.create(_width, _rows, testing: true);
    _renderer = renderer;
    final binding = createInlineTuiBinding(
      width: _width,
      height: _rows,
      renderer: renderer,
      beginFrame: _beginFrame,
      endFrame: _endFrame,
    );
    _binding = binding;
    binding.inputManager
      ..onKey(_handleKey, priority: InputPriority.app)
      ..onPaste(_handlePaste, priority: InputPriority.app);
    binding.runApp(_QuestionView(question: question));
    session._output.write(_pasteOn);
    _modesWritten = true;
    final driver = StdinInputDriver(
      binding.inputManager.dispatcher,
      source: session._input,
    );
    _driver = driver;
    if (!driver.start()) {
      _driver = null;
      finish(PromptUnavailable<T>('Standard input is no longer a terminal.'));
      return;
    }
    try {
      _resizeSubscription = session._resizes().listen(
        (_) => _handleResize(),
        // A watcher that fails leaves the question at its last size.
        onError: (Object _) {},
      );
    } on Object {
      // Some runtimes cannot watch terminal resize notifications.
    }
  }

  void _handleKey(KeyEvent event) {
    // Keys read in the same chunk as the answer arrive after it; they are
    // dropped here, so they cannot answer the next question as well.
    if (_done || !event.isPress) return;
    try {
      final key = event.logicalKey;
      if (event.isControlPressed && key == LogicalKeyboardKey.keyC) {
        event.consume();
        finish(PromptCancelled<T>(PromptCancelReason.interrupt));
        return;
      }
      if (key == LogicalKeyboardKey.escape) {
        event.consume();
        finish(PromptCancelled<T>(PromptCancelReason.escape));
        return;
      }
      if (key == LogicalKeyboardKey.enter) {
        event.consume();
        final answer = question.submit();
        if (answer != null) finish(answer);
        return;
      }
      final answer = question.handleKey(event);
      if (event.isConsumed && answer != null) finish(answer);
    } on Object catch (error, stackTrace) {
      fail(error, stackTrace);
    }
  }

  void _handlePaste(PasteEvent event) {
    if (_done) return;
    event.consume();
    try {
      question.paste(event.text);
    } on Object catch (error, stackTrace) {
      fail(error, stackTrace);
    }
  }

  /// Draws the question again after a resize notification.
  ///
  /// A notification is word that the terminal changed even when it reports
  /// the size it had: it may have gone to another size and back and cleared
  /// or re-wrapped the rows. On Windows the notification is a poll, so a
  /// size that has not changed asks for nothing.
  void _handleResize() {
    if (_done) return;
    final binding = _binding;
    if (binding == null || binding.isWalkingTree) return;
    try {
      final width = _width;
      final blank = _blank;
      _readWidth();
      question.measure();
      final rows = question.rows;
      final resized = width != _width || rows != _rows;
      if (!resized && blank == _blank && session._resizesArePolls) return;
      _rows = rows;
      _region.invalidate();
      if (resized) {
        binding.handleResize(_width, _rows);
      } else {
        _present();
      }
    } on Object catch (error, stackTrace) {
      fail(error, stackTrace);
    }
  }

  void _beginFrame() {
    if (_done) return;
    try {
      question.measure();
      final rows = question.rows;
      if (rows != _rows) {
        _rows = rows;
        _binding?.handleResize(_width, _rows);
      }
    } on Object catch (error, stackTrace) {
      fail(error, stackTrace);
    }
  }

  void _endFrame(Buffer? painted) {
    if (_done || painted == null) return;
    try {
      _lines = <String>[
        for (var y = 0; y < painted.height; y++)
          encodeAnsiRow(
            readBufferRow(painted, y),
            colors: session._colors,
            terminalColors: _terminalColors,
          ),
      ];
      final cursor = _binding!.buildOwner.cursorController;
      _caret = question.editsText && cursor.isVisible
          ? (x: cursor.x, y: cursor.y)
          : null;
    } on Object catch (error, stackTrace) {
      fail(error, stackTrace);
      return;
    }
    _present();
  }

  /// Shows the last frame, or blank rows on a terminal too narrow for it.
  void _present() {
    try {
      final frame = _blank
          ? _region.draw(List<String>.filled(_lines.length, ''), null)
          : _region.draw(_lines, _caret);
      if (frame != null) session._output.write(frame);
    } on Object catch (error, stackTrace) {
      // The sink failed: nothing more can be shown.
      _region.invalidate();
      fail(error, stackTrace);
    }
  }

  @override
  FirstErrorRecorder release({required String? receipt}) {
    final failures = FirstErrorRecorder();
    final driver = _driver;
    _driver = null;
    if (driver != null) failures.attempt(driver.stop);
    final resizes = _resizeSubscription;
    _resizeSubscription = null;
    failures.attempt(() => resizes?.cancel().ignore());
    if (_modesWritten) {
      _modesWritten = false;
      writeFinally(
        '${_region.clear()}'
        '${receipt == null || receipt.isEmpty ? '' : '$receipt\n'}'
        '$_showCursor$_pasteOff',
      );
    }
    final binding = _binding;
    _binding = null;
    if (binding != null) failures.attempt(binding.dispose);
    final renderer = _renderer;
    _renderer = null;
    if (renderer != null) failures.attempt(renderer.dispose);
    failures.attempt(question.dispose);
    return failures;
  }

  @override
  String receiptFor(PromptResult<T> outcome) {
    final colors = session._colors;
    String paint(String text, {int? color, int attributes = 0}) {
      final code = colors ? color : null;
      if (code == null && attributes == 0) return text;
      return '${sgrSequence(attributes: attributes, foregroundCode: code)}'
          '$text${sgrSequence(attributes: 0)}';
    }

    final message = (
      text: ' ${_plainText(question.message)} ',
      color: null,
      attributes: 0,
    );
    final parts = switch (outcome) {
      PromptAnswered(:final value) => <_ReceiptPart>[
        (text: '◇', color: _green, attributes: 0),
        message,
        (
          text: _plainText(question.describe(value)),
          color: null,
          attributes: Attr.dim,
        ),
      ],
      PromptCancelled(:final reason) => <_ReceiptPart>[
        (text: '■', color: _red, attributes: 0),
        message,
        (text: _cancelWord(reason), color: null, attributes: Attr.dim),
      ],
      PromptUnavailable() => null,
    };
    if (parts == null) return '';
    try {
      _readWidth();
    } on Object {
      // Keep the last layout width if the terminal no longer reports a size.
    }
    if (_blank) return '';
    return _fitReceipt(parts, _width)
        .map(
          (part) =>
              paint(part.text, color: part.color, attributes: part.attributes),
        )
        .join();
  }
}

typedef _ReceiptPart = ({String text, int? color, int attributes});

/// Fits the plain text to one row before any styling is encoded.
List<_ReceiptPart> _fitReceipt(List<_ReceiptPart> parts, int width) {
  final plain = parts.map((part) => part.text).join();
  if (terminalStringWidth(plain) <= width) return parts;

  final dots = math.min(3, width);
  var budget = width - dots;
  final fitted = <_ReceiptPart>[];
  final clusters = plain.characters.iterator;
  var clusterStart = 0;
  var partEnd = 0;
  for (final (:text, :color, :attributes) in parts) {
    partEnd += text.length;
    final kept = StringBuffer();
    // Like text layout, a cluster uses the style of the part where it starts.
    while (clusterStart < partEnd) {
      clusters.moveNext();
      final cluster = clusters.current;
      final cells = terminalCellWidth(cluster);
      if (cells > budget) {
        final tail = kept.isEmpty && fitted.isNotEmpty
            ? fitted.removeLast()
            : (text: kept.toString(), color: color, attributes: attributes);
        fitted.add((
          text: '${tail.text}${'.' * dots}',
          color: tail.color,
          attributes: tail.attributes,
        ));
        return fitted;
      }
      kept.write(cluster);
      clusterStart += cluster.length;
      budget -= cells;
    }
    if (kept.isNotEmpty) {
      fitted.add((text: kept.toString(), color: color, attributes: attributes));
    }
  }
  return fitted;
}

String _cancelWord(PromptCancelReason reason) => switch (reason) {
  PromptCancelReason.escape => 'cancelled',
  PromptCancelReason.interrupt => 'interrupted',
  PromptCancelReason.endOfInput => 'no input',
};

/// [text] with every control character replaced by a space, so a message
/// written outside the widget tree cannot move the cursor or restyle the
/// terminal.
String _plainText(String text) => String.fromCharCodes([
  for (final rune in text.runes)
    if (_isControl(rune)) 0x20 else rune,
]);

/// A CSI sequence, such as a color, or an OSC sequence, such as a title or
/// a link, as terminal output carries them.
final RegExp _escapeSequence = RegExp(
  r'\x1b\[[0-?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)?',
);

/// Whether [rune] is a C0 or C1 control character, or delete.
bool _isControl(int rune) => rune < 0x20 || (rune >= 0x7f && rune < 0xa0);

int _rowWidth(int columns) => columns < 2 ? 1 : columns - 1;

/// The rows a question occupies below the cursor, redrawn in place.
///
/// Each frame returns to the first row, rewrites every row, and erases what
/// is left below, so a question that grows or shrinks leaves nothing behind.
/// The terminal cursor rests on the last row, or on the text caret when the
/// question edits text.
final class _Region {
  /// Row of the region the terminal cursor is on, counted from its top.
  int _cursorRow = 0;
  String? _shown;

  /// The text that returns the cursor to the start of the first row.
  String _toTop() => _cursorRow > 0 ? '\r\x1b[${_cursorRow}A' : '\r';

  /// Text that draws [rows], or null when they are already on screen.
  String? draw(List<String> rows, ({int x, int y})? caret) {
    final frame = StringBuffer();
    for (var i = 0; i < rows.length; i++) {
      if (i > 0) frame.write('\n');
      frame
        ..write(rows[i])
        ..write(_eraseToEnd);
    }
    frame.write(_eraseBelow);
    var cursorRow = rows.length - 1;
    if (caret != null && caret.y >= 0 && caret.y < rows.length) {
      final up = rows.length - 1 - caret.y;
      if (up > 0) frame.write('\x1b[${up}A');
      frame.write('\r');
      if (caret.x > 0) frame.write('\x1b[${caret.x}C');
      frame.write(_showCursor);
      cursorRow = caret.y;
    } else {
      frame.write(_hideCursor);
    }
    final text = frame.toString();
    if (text == _shown) return null;
    final output = '${_toTop()}$text';
    _shown = text;
    _cursorRow = cursorRow;
    return output;
  }

  /// Forgets what is on screen, so the next frame is drawn in full.
  void invalidate() => _shown = null;

  /// Text that erases the region and leaves the cursor at its first column.
  String clear() {
    final text = '${_toTop()}$_eraseBelow';
    _cursorRow = 0;
    _shown = null;
    return text;
  }
}

/// Rebuilds the question's widgets whenever the question changes.
final class _QuestionView extends StatefulWidget {
  const _QuestionView({required this.question});

  final _InteractiveQuestion<Object?> question;

  @override
  State<_QuestionView> createState() => _QuestionViewState();
}

final class _QuestionViewState extends State<_QuestionView> {
  @override
  void initState() {
    super.initState();
    widget.question.addListener(_rebuild);
  }

  void _rebuild() => setState(() {});

  @override
  void dispose() {
    widget.question.removeListener(_rebuild);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.question.build(context);
}

/// The question's first row: a state symbol, the message, and an optional
/// muted note.
Widget _header(String message, {required bool rejected, String? note}) =>
    Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: rejected ? '▲ ' : '◆ ',
            style: TextStyle(color: rejected ? _Tone.attention : _Tone.active),
          ),
          TextSpan(text: message),
          if (note != null) TextSpan(text: '  $note', style: _muted),
        ],
      ),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
    );

final class _ConfirmQuestion extends _InteractiveQuestion<bool> {
  _ConfirmQuestion(super.message, {required this.value});

  bool value;

  @override
  int get rows => 2;

  @override
  PromptAnswered<bool> submit() => PromptAnswered(value);

  @override
  PromptAnswered<bool>? handleKey(KeyEvent event) {
    final key = event.logicalKey;
    if (event.isControlPressed || event.isAltPressed) return null;
    if (key == LogicalKeyboardKey.keyY) {
      event.consume();
      return const PromptAnswered(true);
    }
    if (key == LogicalKeyboardKey.keyN) {
      event.consume();
      return const PromptAnswered(false);
    }
    final next = switch (key) {
      LogicalKeyboardKey.arrowLeft || LogicalKeyboardKey.keyH => true,
      LogicalKeyboardKey.arrowRight || LogicalKeyboardKey.keyL => false,
      LogicalKeyboardKey.tab ||
      LogicalKeyboardKey.arrowUp ||
      LogicalKeyboardKey.arrowDown => !value,
      _ => null as bool?,
    };
    if (next == null) return null;
    event.consume();
    if (next != value) {
      value = next;
      notifyListeners();
    }
    return null;
  }

  @override
  String describe(bool value) => value ? 'Yes' : 'No';

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _header(message, rejected: false),
      LayoutBuilder(
        builder: (context, constraints) => Text.rich(
          TextSpan(children: _choices(value, constraints.maxWidth)),
          maxLines: 1,
          softWrap: false,
        ),
      ),
    ],
  );

  /// The choice row, as wide as [width] allows.
  ///
  /// The current choice, the answer Enter gives, is always shown, so a
  /// narrow terminal never hides it behind the other: the row first drops
  /// its indent, then its spacing, then the other choice, and at the
  /// narrowest shows the current choice's initial.
  static List<TextSpan> _choices(bool value, int? width) {
    const chosenStyle = TextStyle(
      color: _Tone.active,
      fontWeight: FontWeight.bold,
    );
    TextSpan choice(String label, {required bool chosen, String gap = ' '}) =>
        TextSpan(
          text: '${chosen ? '●' : '○'}$gap$label',
          style: chosen ? chosenStyle : _muted,
        );
    final current = value ? 'Yes' : 'No';
    final forms = <List<TextSpan>>[
      [
        const TextSpan(text: '  '),
        choice('Yes', chosen: value),
        const TextSpan(text: ' / ', style: _muted),
        choice('No', chosen: !value),
      ],
      [
        choice('Yes', chosen: value),
        const TextSpan(text: ' / ', style: _muted),
        choice('No', chosen: !value),
      ],
      [
        choice('Yes', chosen: value, gap: ''),
        const TextSpan(text: ' '),
        choice('No', chosen: !value, gap: ''),
      ],
      [choice(current, chosen: true)],
      [choice(current[0], chosen: true, gap: '')],
      [TextSpan(text: current[0], style: chosenStyle)],
    ];
    if (width == null) return forms.first;
    for (final form in forms) {
      final cells = form.fold<int>(
        0,
        (sum, span) => sum + terminalStringWidth(span.text ?? ''),
      );
      if (cells <= width) return form;
    }
    return forms.last;
  }
}

final class _SelectQuestion<T> extends _InteractiveQuestion<T> {
  _SelectQuestion(
    super.message,
    this.options,
    this.index,
    this.maxVisible,
    this.readLines,
  );

  final List<PromptOption<T>> options;
  final int maxVisible;
  final int Function() readLines;
  int index;

  /// Options shown at once, as of the last [measure].
  int _window = 1;

  /// Index of the first option shown.
  int _offset = 0;

  @override
  int get rows => 1 + _window;

  /// Shows [maxVisible] options at most, and never so many that the
  /// question and the line above it could not both stay on screen.
  @override
  void measure() {
    var lines = 24;
    try {
      lines = readLines();
    } on Object {
      // The height is unknown; a classic terminal is assumed.
    }
    final fits = lines - 2;
    var window = maxVisible < options.length ? maxVisible : options.length;
    if (fits < window) window = fits < 1 ? 1 : fits;
    _window = window;
    _scroll();
  }

  /// Moves the window the least that keeps the highlighted option in it.
  void _scroll() {
    if (index < _offset) _offset = index;
    if (index >= _offset + _window) _offset = index - _window + 1;
    if (_offset > options.length - _window) _offset = options.length - _window;
    if (_offset < 0) _offset = 0;
  }

  void _move(int next) {
    final clamped = next < 0
        ? 0
        : next >= options.length
        ? options.length - 1
        : next;
    if (clamped == index) return;
    index = clamped;
    _scroll();
    notifyListeners();
  }

  @override
  PromptAnswered<T> submit() => PromptAnswered(options[index].value);

  @override
  PromptAnswered<T>? handleKey(KeyEvent event) {
    if (event.isControlPressed || event.isAltPressed) return null;
    final page = _window;
    final next = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp || LogicalKeyboardKey.keyK => index - 1,
      LogicalKeyboardKey.arrowDown || LogicalKeyboardKey.keyJ => index + 1,
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => options.length - 1,
      LogicalKeyboardKey.pageUp => index - page,
      LogicalKeyboardKey.pageDown => index + page,
      _ => null as int?,
    };
    if (next == null) return null;
    event.consume();
    _move(next);
    return null;
  }

  @override
  String describe(T value) => options[index].label;

  @override
  Widget build(BuildContext context) {
    final window = _window;
    final windowed = window < options.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(
          message,
          rejected: false,
          note: windowed ? '${index + 1}/${options.length}' : null,
        ),
        for (var i = _offset; i < _offset + window; i++)
          _optionRow(options[i], highlighted: i == index),
      ],
    );
  }

  Widget _optionRow(PromptOption<T> option, {required bool highlighted}) {
    final hint = option.hint;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: highlighted ? '  ● ' : '  ○ ',
            style: highlighted ? const TextStyle(color: _Tone.active) : _muted,
          ),
          TextSpan(
            text: option.label,
            style: highlighted
                ? const TextStyle(fontWeight: FontWeight.bold)
                : _muted,
          ),
          if (highlighted && hint != null)
            TextSpan(text: '  $hint', style: _muted),
        ],
      ),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
    );
  }
}

final class _TextQuestion extends _InteractiveQuestion<String> {
  _TextQuestion(
    super.message,
    String initialValue,
    this.placeholder,
    this.validator, {
    required this.sensitive,
  }) : controller = TextEditingController(text: initialValue) {
    controller.addListener(_clearError);
  }

  final TextEditingController controller;
  final String? placeholder;
  final String? Function(String value)? validator;
  final bool sensitive;
  String? _error;
  String _lastText = '';
  late bool _empty = controller.text.isEmpty;

  @override
  bool get editsText => true;

  @override
  bool get rejected => _error != null;

  @override
  int get rows => _error == null ? 2 : 3;

  void _clearError() {
    final text = controller.text;
    if (text == _lastText) return;
    _lastText = text;
    final empty = text.isEmpty;
    if (_error != null || empty != _empty) {
      _error = null;
      _empty = empty;
      notifyListeners();
    }
  }

  @override
  PromptAnswered<String>? submit() {
    final text = controller.text;
    final error = validator?.call(text);
    if (error != null) {
      _lastText = text;
      _error = error;
      notifyListeners();
      return null;
    }
    return PromptAnswered(text);
  }

  @override
  String describe(String value) => sensitive ? '(hidden)' : value;

  /// Inserts [text] as one line: a token copied with its line break keeps
  /// working, the breaks and tabs inside a longer paste become spaces, and
  /// escape sequences, such as colors copied from a log, and any other
  /// control character are left out.
  @override
  void paste(String text) {
    final spaced = text
        .replaceAll(_escapeSequence, '')
        .replaceFirst(RegExp(r'[\r\n]+$'), '')
        .replaceAll(RegExp(r'\r\n|[\r\n\t]'), ' ');
    final line = String.fromCharCodes(
      spaced.runes.where((rune) => !_isControl(rune)),
    );
    controller.insert(line, allowNewline: false);
  }

  @override
  void dispose() {
    controller
      ..removeListener(_clearError)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(message, rejected: error != null),
        Row(
          children: [
            const SizedBox(width: 2, height: 1),
            Expanded(
              // The placeholder shows through the empty field, dim, so it
              // reads as a hint in any theme and without color.
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (placeholder case final hint? when _empty)
                    Text(
                      hint,
                      style: _muted,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  TextInput(
                    controller: controller,
                    backgroundColor: Color.transparent,
                    obscureText: sensitive,
                    obscuringCharacter: '•',
                    maxLength: 1 << 16,
                    autofocus: true,
                  ),
                ],
              ),
            ),
          ],
        ),
        if (error != null)
          Text(
            '  $error',
            style: const TextStyle(color: _Tone.attention),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Accessible mode: plain lines, read with the terminal's own line editing.
// ---------------------------------------------------------------------------

/// A question asked in plain lines.
abstract base class _PlainQuestion<T> {
  _PlainQuestion(this.message);

  final String message;

  /// Whether typed text is hidden while it is entered.
  bool get sensitive => false;

  /// The text that asks the question, without a trailing line break.
  ///
  /// Every part that comes from the caller passes through [_plainText], so
  /// it cannot move the cursor or restyle the terminal.
  String ask();

  /// The answer [line], as typed, gives, or the message that says why it
  /// does not.
  ({PromptAnswered<T>? answer, String? error}) read(String line);

  /// The answer as the receipt shows it.
  String describe(T value);
}

final class _PlainOpenQuestion<T> extends _OpenQuestion<T> {
  _PlainOpenQuestion(super.session, this.question);

  final _PlainQuestion<T> question;
  // Cancelled when the question releases the terminal.
  // ignore: cancel_subscriptions
  StreamSubscription<List<int>>? _subscription;
  bool? _savedEcho;

  @override
  void start() {
    super.start();
    final input = session._input;
    if (question.sensitive) {
      _savedEcho = input.echoMode;
      input.echoMode = false;
    }
    session._output.write(question.ask());
    session._lines.onLine = _handleLine;
    _subscription = input.listen(session._lines.add);
    // Lines typed ahead of this question answer it first.
    session._lines.drain();
  }

  void _handleLine(String line) {
    try {
      if (question.sensitive) session._output.write('\n');
      final read = question.read(line);
      final answer = read.answer;
      if (answer != null) {
        finish(answer);
        return;
      }
      session._output.write(
        '${_plainText(read.error ?? 'Try again.')}\n${question.ask()}',
      );
    } on Object catch (error, stackTrace) {
      fail(error, stackTrace);
    }
  }

  @override
  FirstErrorRecorder release({required String? receipt}) {
    final failures = FirstErrorRecorder();
    if (session._lines.onLine == _handleLine) session._lines.onLine = null;
    final subscription = _subscription;
    _subscription = null;
    failures.attempt(() => subscription?.cancel().ignore());
    final savedEcho = _savedEcho;
    _savedEcho = null;
    if (savedEcho != null) {
      failures.attempt(() => session._input.echoMode = savedEcho);
    }
    if (receipt != null && receipt.isNotEmpty) writeFinally('$receipt\n');
    return failures;
  }

  @override
  String receiptFor(PromptResult<T> outcome) => switch (outcome) {
    // The typed line is already on screen; repeat it only when it was not.
    PromptAnswered(:final value) =>
      question.sensitive
          ? ''
          : 'Answer: ${_plainText(question.describe(value))}',
    PromptCancelled(:final reason) => '\n${_cancelWord(reason)}',
    PromptUnavailable() => '',
  };
}

/// The lines typed in accessible mode, kept across questions.
///
/// A line typed before the question it answers is asked, or several lines
/// read at once, wait here for the next question instead of being lost, and
/// a character split across two reads is decoded whole.
final class _TypedLines {
  final StringBuffer _pending = StringBuffer();

  // Decodes for the life of the session; a partial line is never an answer,
  // so nothing is left to flush when it ends.
  // ignore: close_sinks
  late final ByteConversionSink _decoder = utf8.decoder.startChunkedConversion(
    _TextSink(_receive),
  );

  /// Receives each complete line, without its line break, while a question
  /// is open.
  void Function(String line)? onLine;

  /// Decodes [bytes] read from the input.
  void add(List<int> bytes) => _decoder.add(bytes);

  void _receive(String text) {
    _pending.write(text);
    drain();
  }

  /// Hands complete lines to [onLine] until it is cleared or none is left.
  void drain() {
    while (true) {
      final handler = onLine;
      if (handler == null) return;
      final text = _pending.toString();
      final end = text.indexOf('\n');
      if (end < 0) return;
      _pending
        ..clear()
        ..write(text.substring(end + 1));
      final line = text.substring(0, end);
      handler(line.endsWith('\r') ? line.substring(0, line.length - 1) : line);
    }
  }
}

final class _TextSink implements Sink<String> {
  _TextSink(this._onText);

  final void Function(String text) _onText;

  @override
  void add(String data) => _onText(data);

  @override
  void close() {}
}

final class _PlainConfirm extends _PlainQuestion<bool> {
  _PlainConfirm(super.message, {required this.initialValue});

  final bool initialValue;

  @override
  String ask() => '${_plainText(message)} ${initialValue ? '[Y/n]' : '[y/N]'} ';

  @override
  ({PromptAnswered<bool>? answer, String? error}) read(String line) =>
      switch (line.trim().toLowerCase()) {
        '' => (answer: PromptAnswered(initialValue), error: null),
        'y' || 'yes' => (answer: const PromptAnswered(true), error: null),
        'n' || 'no' => (answer: const PromptAnswered(false), error: null),
        _ => (answer: null, error: 'Answer y for yes or n for no.'),
      };

  @override
  String describe(bool value) => value ? 'Yes' : 'No';
}

final class _PlainSelect<T> extends _PlainQuestion<T> {
  _PlainSelect(super.message, this.options, this.initialIndex);

  final List<PromptOption<T>> options;
  final int initialIndex;
  int _chosen = 0;

  @override
  String ask() {
    final text = StringBuffer('${_plainText(message)}\n');
    for (var i = 0; i < options.length; i++) {
      final hint = options[i].hint;
      text.write('  ${i + 1}. ${_plainText(options[i].label)}');
      if (hint != null) text.write(' - ${_plainText(hint)}');
      text.write('\n');
    }
    text.write('Choose 1-${options.length} [${initialIndex + 1}]: ');
    return text.toString();
  }

  @override
  ({PromptAnswered<T>? answer, String? error}) read(String line) {
    final choice = line.trim();
    final number = choice.isEmpty ? initialIndex + 1 : int.tryParse(choice);
    if (number == null || number < 1 || number > options.length) {
      return (
        answer: null,
        error: 'Enter a number from 1 to ${options.length}.',
      );
    }
    _chosen = number - 1;
    return (answer: PromptAnswered(options[_chosen].value), error: null);
  }

  @override
  String describe(T value) => options[_chosen].label;
}

final class _PlainText extends _PlainQuestion<String> {
  _PlainText(
    super.message,
    this.initialValue,
    this.validator, {
    required this.sensitive,
  });

  final String initialValue;
  final String? Function(String value)? validator;

  @override
  final bool sensitive;

  @override
  String ask() => initialValue.isEmpty || sensitive
      ? '${_plainText(message)}: '
      : '${_plainText(message)} [${_plainText(initialValue)}]: ';

  @override
  ({PromptAnswered<String>? answer, String? error}) read(String line) {
    final value = line.isEmpty ? initialValue : line;
    final error = validator?.call(value);
    if (error != null) return (answer: null, error: error);
    return (answer: PromptAnswered(value), error: null);
  }

  @override
  String describe(String value) => sensitive ? '(hidden)' : value;
}
