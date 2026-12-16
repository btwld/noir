import 'package:noir/noir.dart';
import 'package:noir/noir_low_level.dart';
import 'package:test/test.dart';

import '../helpers/buffer_capture.dart';
import '../helpers/test_element_host.dart';

void main() {
  group('Spinner', () {
    test(
      'nonpositive intervals are rejected before a repeating run starts',
      () {
        for (final interval in [
          Duration.zero,
          const Duration(microseconds: -1),
        ]) {
          final owner = BuildOwner();
          addTearDown(owner.dispose);
          expect(
            () =>
                Spinner(interval: interval).createElement().mount(null, owner),
            throwsArgumentError,
          );
        }
      },
    );

    test('a rejected interval update leaves active timing unchanged', () {
      final owner = BuildOwner()..setFrameCallback(() {});
      addTearDown(owner.dispose);
      final element = const Spinner(
        interval: Duration(milliseconds: 100),
        frames: SpinnerFrames.line,
      ).createElement()..mount(null, owner);
      addTearDown(element.unmount);
      owner.handleBeginFrame(Duration.zero);

      expect(
        () => element.update(
          const Spinner(interval: Duration.zero, frames: SpinnerFrames.line),
        ),
        throwsArgumentError,
      );
      owner.handleBeginFrame(const Duration(milliseconds: 100));
      owner.buildScope();
      expect(
        (element.children.single.widget as Text).data,
        SpinnerFrames.line[1],
      );
    });

    test('advances one frame per interval and wraps around', () {
      final owner = BuildOwner();
      owner.setFrameCallback(() {});
      final element = const Spinner(
        interval: Duration(milliseconds: 100),
        frames: SpinnerFrames.line,
      ).createElement();
      element.mount(null, owner);

      String frame() => (element.children.single.widget as Text).data!;

      expect(frame(), SpinnerFrames.line[0]);

      // The controller spans the frame-index range, so one interval of elapsed
      // time is exactly one frame.
      owner.handleBeginFrame(Duration.zero);
      owner.handleBeginFrame(const Duration(milliseconds: 100));
      owner.buildScope();
      expect(frame(), SpinnerFrames.line[1]);

      owner.handleBeginFrame(const Duration(milliseconds: 250));
      owner.buildScope();
      expect(frame(), SpinnerFrames.line[2]);

      // Completing the last frame restarts the run rather than sticking.
      owner.handleBeginFrame(const Duration(milliseconds: 400));
      owner.buildScope();
      owner.handleBeginFrame(const Duration(milliseconds: 401));
      owner.buildScope();
      expect(frame(), SpinnerFrames.line[0]);

      element.unmount();
    });

    test('the ticker is released on unmount', () {
      final owner = BuildOwner();
      owner.setFrameCallback(() {});
      final element = const Spinner().createElement();
      element.mount(null, owner);
      owner.handleBeginFrame(Duration.zero);

      element.unmount();

      // A frame after unmount must not drive a disposed controller.
      expect(
        () => owner.handleBeginFrame(const Duration(milliseconds: 100)),
        returnsNormally,
      );
    });

    test('a changed interval or frame count reuses the one ticker', () {
      // SingleTickerProviderStateMixin allows exactly one ticker per state, so
      // rebuilding with new timing must retune the controller rather than
      // replace it.
      final owner = BuildOwner();
      owner.setFrameCallback(() {});
      final element = const Spinner(
        interval: Duration(milliseconds: 100),
      ).createElement();
      element.mount(null, owner);

      expect(
        () => element.update(const Spinner(interval: Duration(seconds: 1))),
        returnsNormally,
      );
      expect(
        () => element.update(const Spinner(frames: SpinnerFrames.line)),
        returnsNormally,
      );

      owner.handleBeginFrame(Duration.zero);
      owner.handleBeginFrame(const Duration(milliseconds: 400));
      owner.buildScope();
      expect((element.children.single.widget as Text).data, isNotEmpty);

      element.unmount();
    });

    test('an empty frame list is rejected on mount and on update', () {
      final owner = BuildOwner();
      owner.setFrameCallback(() {});

      expect(
        () => const Spinner(frames: []).createElement().mount(null, owner),
        throwsArgumentError,
      );

      final element = const Spinner().createElement();
      element.mount(null, owner);
      expect(
        () => element.update(const Spinner(frames: [])),
        throwsArgumentError,
      );
    });

    test('frames that are not exactly one cell are rejected', () {
      for (final frames in <List<String>>[
        [''],
        ['ab'],
        ['|', '中'],
        ['😀'],
        ['\n'],
        ['\t'],
        ['é', '́'],
      ]) {
        final owner = BuildOwner()..setFrameCallback(() {});
        addTearDown(owner.dispose);
        expect(
          () => Spinner(frames: frames).createElement().mount(null, owner),
          throwsA(isA<ArgumentError>().having((e) => e.name, 'name', 'frames')),
          reason: 'frames: $frames',
        );
      }
    });

    test('one-cell graphemes, including combined ones, are accepted', () {
      final owner = BuildOwner()..setFrameCallback(() {});
      addTearDown(owner.dispose);
      final element = Spinner(frames: ['é', '⠋', 'x']).createElement()
        ..mount(null, owner);
      addTearDown(element.unmount);
      expect((element.children.single.widget as Text).data, 'é');
    });

    test('a rejected mount surfaces its ArgumentError through cleanup', () {
      // A caller that unmounts in `finally` must still see the primary
      // failure, not a secondary error from disposing a controller that the
      // failed initState never created.
      final owner = BuildOwner()..setFrameCallback(() {});
      addTearDown(owner.dispose);
      final element = const Spinner(frames: []).createElement();
      expect(() {
        try {
          element.mount(null, owner);
        } finally {
          element.unmount();
        }
      }, throwsArgumentError);
    });

    test('a multi-cell frame is rejected through a parent mount', () {
      final host = TestElementHost();
      expect(
        () => host.mount(
          const Padding(
            padding: EdgeInsets.zero,
            child: Spinner(frames: ['ab']),
          ),
        ),
        throwsArgumentError,
      );
    });

    test('a caller mutating its frame list cannot change the spinner', () {
      final owner = BuildOwner()..setFrameCallback(() {});
      addTearDown(owner.dispose);
      final frames = ['a', 'b', 'c', 'd'];
      final element = Spinner(
        frames: frames,
        interval: const Duration(milliseconds: 100),
      ).createElement()..mount(null, owner);
      addTearDown(element.unmount);
      String frame() => (element.children.single.widget as Text).data!;

      frames
        ..clear()
        ..add('wide 中');
      owner.handleBeginFrame(Duration.zero);
      owner.handleBeginFrame(const Duration(milliseconds: 100));
      owner.buildScope();
      expect(frame(), 'b');
      owner.handleBeginFrame(const Duration(milliseconds: 300));
      owner.buildScope();
      expect(frame(), 'd');
    });

    test('a rejected frame update leaves the running spinner intact', () {
      final tickers = _CountingTickerScheduler();
      final owner = BuildOwner(tickerScheduler: tickers)
        ..setFrameCallback(() {});
      addTearDown(owner.dispose);
      final element = const Spinner(
        interval: Duration(milliseconds: 100),
        frames: SpinnerFrames.line,
      ).createElement()..mount(null, owner);
      addTearDown(element.unmount);
      String frame() => (element.children.single.widget as Text).data!;
      owner.handleBeginFrame(Duration.zero);

      for (final invalid in <Spinner>[
        const Spinner(frames: [], interval: Duration(milliseconds: 100)),
        const Spinner(frames: ['ab'], interval: Duration(milliseconds: 100)),
        const Spinner(frames: ['|'], interval: Duration.zero),
      ]) {
        expect(() => element.update(invalid), throwsArgumentError);
      }

      // The ticker keeps driving the last valid configuration.
      owner.handleBeginFrame(const Duration(milliseconds: 100));
      owner.buildScope();
      expect(frame(), SpinnerFrames.line[1]);
      owner.handleBeginFrame(const Duration(milliseconds: 300));
      owner.buildScope();
      expect(frame(), SpinnerFrames.line[3]);
      expect(tickers.created, 1);
    });

    test('a new interval retimes the running spinner on its one ticker', () {
      final tickers = _CountingTickerScheduler();
      final owner = BuildOwner(tickerScheduler: tickers)
        ..setFrameCallback(() {});
      addTearDown(owner.dispose);
      final element = const Spinner(
        interval: Duration(milliseconds: 100),
        frames: SpinnerFrames.line,
      ).createElement()..mount(null, owner);
      addTearDown(element.unmount);
      String frame() => (element.children.single.widget as Text).data!;
      owner.handleBeginFrame(Duration.zero);
      owner.handleBeginFrame(const Duration(milliseconds: 100));
      owner.buildScope();
      expect(frame(), SpinnerFrames.line[1]);

      element.update(
        const Spinner(
          interval: Duration(seconds: 1),
          frames: SpinnerFrames.line,
        ),
      );
      owner.handleBeginFrame(const Duration(milliseconds: 101));
      owner.buildScope();
      expect(frame(), SpinnerFrames.line[1], reason: 'no jump on retime');

      // At the old pace this would be two frames later; at the new one it is
      // still the same frame until a full second has passed.
      owner.handleBeginFrame(const Duration(milliseconds: 300));
      owner.buildScope();
      expect(frame(), SpinnerFrames.line[1]);
      owner.handleBeginFrame(const Duration(milliseconds: 1102));
      owner.buildScope();
      expect(frame(), SpinnerFrames.line[2]);
      expect(tickers.created, 1);
    });

    test('a new frame count keeps one interval per frame', () {
      final tickers = _CountingTickerScheduler();
      final owner = BuildOwner(tickerScheduler: tickers)
        ..setFrameCallback(() {});
      addTearDown(owner.dispose);
      final element = const Spinner(
        interval: Duration(milliseconds: 100),
        frames: ['a', 'b'],
      ).createElement()..mount(null, owner);
      addTearDown(element.unmount);
      String frame() => (element.children.single.widget as Text).data!;
      owner.handleBeginFrame(Duration.zero);

      element.update(
        const Spinner(
          interval: Duration(milliseconds: 100),
          frames: ['1', '2', '3', '4', '5'],
        ),
      );
      owner.handleBeginFrame(const Duration(milliseconds: 1));
      owner.buildScope();
      expect(frame(), '1');

      // Five frames at 100ms each: a two-frame pace would already have
      // wrapped back to the first glyph by the third step.
      for (var step = 1; step < 5; step++) {
        owner.handleBeginFrame(Duration(milliseconds: 100 * step + 2));
        owner.buildScope();
        expect(frame(), '${step + 1}', reason: 'step $step');
      }
      owner.handleBeginFrame(const Duration(milliseconds: 502));
      owner.buildScope();
      owner.handleBeginFrame(const Duration(milliseconds: 503));
      owner.buildScope();
      expect(frame(), '1');
      expect(tickers.created, 1);
    });

    test('the glyph takes its color from the theme accent', () {
      final capture = BufferCapture(width: 4, height: 1);
      try {
        final frame = capture.capture(
          Theme(
            data: ThemeData.dark.copyWith(accent: Color.magenta),
            child: const Spinner(),
          ),
        );
        expect(frame, BufferMatchers.hasColorAt(0, 0, Color.magenta));
        expect(frame.toText(), startsWith(SpinnerFrames.dots.first));
      } finally {
        capture.dispose();
      }
    });
  });
}

/// Counts the tickers a spinner asks for, to prove updates reuse one.
final class _CountingTickerScheduler extends TickerScheduler {
  int created = 0;

  @override
  Ticker createTicker(
    TickerCallback onTick, {
    String? debugLabel,
    void Function(Ticker)? onDispose,
  }) {
    created++;
    return super.createTicker(
      onTick,
      debugLabel: debugLabel,
      onDispose: onDispose,
    );
  }
}
