import 'dart:async';

import 'package:meta/meta.dart';

import 'disposable.dart';
import 'listenable.dart';
import 'owned_callback.dart';

/// Default [Listenable] implementation backed by a listener list.
///
/// A listener belongs to the [Zone] it was added in, as a stream listener
/// does: it runs in that zone, and a failure it throws is reported to that
/// zone's error handler.
class ChangeNotifier implements Listenable, Disposable {
  final List<OwnedCallback<VoidCallback>> _listeners =
      <OwnedCallback<VoidCallback>>[];
  bool _disposed = false;

  /// Whether at least one listener is registered.
  bool get hasListeners => _listeners.isNotEmpty;

  @override
  void addListener(VoidCallback listener) {
    if (_disposed) {
      throw StateError('Cannot add a listener after dispose().');
    }
    _listeners.add(OwnedCallback<VoidCallback>(listener));
  }

  @override
  void removeListener(VoidCallback listener) {
    removeFirstOwnedCallback(_listeners, listener);
  }

  /// Notifies all registered listeners using a stable snapshot.
  ///
  /// Each listener runs in the [Zone] it was added in. A failure is reported
  /// with its original stack trace to that zone, and does not prevent later
  /// listeners that remain registered from running. A listener removed
  /// during the notification is skipped, and one added during it waits for
  /// the next notification.
  void notifyListeners() {
    if (_listeners.isEmpty) return;
    final snapshot = List<OwnedCallback<VoidCallback>>.of(_listeners);
    for (final registration in snapshot) {
      if (_listeners.contains(registration)) {
        registration.zone.runGuarded(registration.callback);
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _listeners.clear();
  }
}

/// Rejects an already-disposed notifier before a caller mutates related
/// ownership state.
@internal
void validateChangeNotifierNotDisposed(
  ChangeNotifier notifier, {
  String name = 'ChangeNotifier',
}) {
  if (notifier._disposed) {
    throw StateError('$name has already been disposed.');
  }
}
