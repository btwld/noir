import 'dart:async';

import 'package:meta/meta.dart';

/// A callback together with the [Zone] it was registered in.
///
/// Framework registries keep one per registration, so that a callback runs,
/// and reports its failures, in the zone of the code that registered it, as
/// a stream listener or a future callback does. Each registration is its own
/// object: identity, not the callback, tells two registrations apart.
@internal
final class OwnedCallback<T extends Function> {
  /// Captures [callback] with the current zone.
  OwnedCallback(this.callback) : zone = Zone.current;

  /// The registered callback.
  final T callback;

  /// The zone [callback] was registered in.
  final Zone zone;
}

/// Removes the first registration of [callback] from [registrations].
@internal
void removeFirstOwnedCallback<T extends Function>(
  List<OwnedCallback<T>> registrations,
  T callback,
) {
  final index = registrations.indexWhere(
    (registration) => registration.callback == callback,
  );
  if (index >= 0) {
    registrations.removeAt(index);
  }
}
