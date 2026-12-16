import 'dart:async';

import 'package:noir/src/animation/animation.dart';
import 'package:noir/src/animation/animation_controller.dart';
import 'package:noir/src/animation/ticker.dart';
import 'package:noir/src/foundation/change_notifier.dart';
import 'package:test/test.dart';

/// A callback a caller registers belongs to the zone it was registered in,
/// as a stream listener does: it runs there, and its failure is reported
/// there, while the other callbacks still run.
void main() {
  test('a listener runs and fails in the zone that registered it', () {
    final notifier = ChangeNotifier();
    final owner = _ReportingZone('owner');
    final dispatcher = _ReportingZone('dispatcher');
    final error = StateError('listener failed');
    final log = <String>[];

    owner.zone.run(
      () => notifier.addListener(() {
        log.add('owner in ${Zone.current[#name]}');
        throw error;
      }),
    );
    dispatcher.zone.run(
      () => notifier.addListener(
        () => log.add('sibling in ${Zone.current[#name]}'),
      ),
    );
    dispatcher.zone.runGuarded(notifier.notifyListeners);

    expect(log, <String>['owner in owner', 'sibling in dispatcher']);
    expect(owner.errors, <Object>[same(error)]);
    expect(dispatcher.errors, isEmpty);
  });

  test('a status listener fails in the zone that registered it', () {
    final scheduler = TickerScheduler();
    final controller = AnimationController(
      vsync: _Provider(scheduler),
      duration: const Duration(milliseconds: 10),
    );
    addTearDown(controller.dispose);
    final owner = _ReportingZone('owner');
    final dispatcher = _ReportingZone('dispatcher');
    final error = StateError('status listener failed');
    final log = <String>[];

    owner.zone.run(
      () => controller.addStatusListener((status) {
        if (status != AnimationStatus.forward) return;
        log.add('owner in ${Zone.current[#name]}');
        throw error;
      }),
    );
    controller.addStatusListener((status) {
      if (status == AnimationStatus.forward) log.add('sibling');
    });
    dispatcher.zone.runGuarded(controller.forward);

    expect(log, <String>['owner in owner', 'sibling']);
    expect(owner.errors, <Object>[same(error)]);
    expect(dispatcher.errors, isEmpty);
  });

  test('a ticker callback fails in the zone that created the ticker', () {
    final scheduler = TickerScheduler();
    var frames = 0;
    scheduler.setFrameCallback(() => frames++);
    final owner = _ReportingZone('owner');
    final frame = _ReportingZone('frame');
    final error = StateError('tick failed');
    final log = <String>[];

    final failing = owner.zone.run(
      () => scheduler.createTicker((_) {
        log.add('owner in ${Zone.current[#name]}');
        throw error;
      }),
    );
    final sibling = scheduler.createTicker((_) => log.add('sibling'));
    addTearDown(failing.dispose);
    addTearDown(sibling.dispose);
    failing.start();
    sibling.start();
    frames = 0;

    frame.zone.runGuarded(() => scheduler.handleFrame(Duration.zero));

    expect(log, <String>['owner in owner', 'sibling']);
    expect(owner.errors, <Object>[same(error)]);
    expect(frame.errors, isEmpty);
    expect(frames, 1, reason: 'active work still asks for the next frame');
  });
}

final class _ReportingZone {
  _ReportingZone(String name) {
    zone = Zone.current.fork(
      zoneValues: <Object?, Object?>{#name: name},
      specification: ZoneSpecification(
        handleUncaughtError: (_, _, _, error, _) => errors.add(error),
      ),
    );
  }

  late final Zone zone;
  final List<Object> errors = <Object>[];
}

final class _Provider implements TickerProvider {
  _Provider(this.scheduler);

  final TickerScheduler scheduler;

  @override
  Ticker createTicker(TickerCallback onTick, {String? debugLabel}) =>
      scheduler.createTicker(onTick, debugLabel: debugLabel);
}
