# Changelog

## 0.1.0

Pairs this companion with Noir 0.1.0.

### Changed

- Requires `noir: ^0.1.0`.

### Fixed

- `useDisposable` and the hooks built on it, and `useAnimationController`,
  now dispose a controller retired by a key change after the host updates
  its descendants, as `useSignal` already did, rather than while children
  built from the previous configuration still hold it. Teardown still
  disposes at once.

## 0.0.5

### Changed

- Requires `noir: ^0.0.9` to match the framework used to test the companion.
  The public hooks API is unchanged.

## 0.0.4

Pairs this companion with Noir 0.0.8. The public hook surface is unchanged
from 0.0.3.

### Changed

- Requires `noir: ^0.0.8`, narrowed from `^0.0.7`, to name the Noir this
  companion is built and tested against.

## 0.0.3

Pairs this companion with Noir 0.0.7. The public hook surface is unchanged
from 0.0.2.

### Changed

- Requires `noir: ^0.0.7`, narrowed from `^0.0.6`, to name the Noir this
  companion is built and tested against.

## 0.0.2

Pairs this companion with Noir 0.0.6. The public hook surface is unchanged
from 0.0.1. When a `useEffect` cleanup and the effect that follows it both
throw, both still run and the first error is still the one reported.

### Changed

- Requires `noir: ^0.0.6`, narrowed from `^0.0.5`, to name the Noir this
  companion is built and tested against.

## 0.0.1

First stable release of `noir_signals`. It requires `noir: ^0.0.5`, the
version this companion is built and tested against. The library, public API,
and behavior are unchanged from 0.0.1-alpha.1.

## 0.0.1-alpha.1

This release pairs the companion with the next Noir candidate. The library,
its public API, and its behavior are unchanged from 0.0.1-alpha.0.

### Changed

- `noir: ^0.0.3`, narrowed from `^0.0.2` to name the Noir this release is
  built and tested against. The previous constraint still resolved — Dart's
  caret raises the minor for a `0.0.x` version, so `^0.0.2` means
  `>=0.0.2 <0.1.0` — but it also claimed support for a Noir this companion
  was never verified against.

## 0.0.1-alpha.0

First prerelease of the optional companion package for
[Noir](https://pub.dev/packages/noir).

### Added

- Added the widget lifecycle hook runtime and the built-in hooks, moved
  from Noir's `package:noir/hooks.dart` library: `SignalWidget`,
  `SignalBuilder`, `Hook`, `HookState`, `use`, `useContext`, `useTickerProvider`,
  the state and effect primitives, the listenable and asynchronous hooks, and
  the controller and animation hooks. The hosts are renamed from `HookWidget`
  and `HookBuilder`; `HookWidgetBuilder` becomes `SignalWidgetBuilder`. Hook
  functions, return types, and lifecycle rules are unchanged. `useState` returns a `ValueNotifier` and
  `useTextEditingController` returns a `TextEditingController`.
- Added the Signals integration: `useSignal` and `useComputed` own and observe
  the upstream object they create, `useSignalValue` observes a borrowed source,
  `useSignalEffect` owns a reactive effect and its cleanup, and
  `SignalValueBuilder` rebuilds only its own subtree. `useComputed` and
  `useSignalEffect` run the latest callback on the next reactive evaluation;
  `keys` recreate the slot and are not a list of tracked signals. Hook-owned
  signals reject `autoDispose: true`, and a key change hands the retired signal
  to Noir's `State.deferDispose` so a child observer never reads a signal
  released too early. Automatic whole-build tracking is not part of this
  release.
- Added `package:noir_signals/noir_signals.dart` as the one authoring
  entrypoint. It also re-exports the `signals_core` primitives an application
  needs to declare a model. Noir's hook `Effect` typedef keeps its name; the
  upstream class of the same name is excluded from the re-export.
