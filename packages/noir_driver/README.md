# noir_driver

Drive a [Noir](https://pub.dev/packages/noir) terminal app headlessly, as a
real process, and read back what it actually painted.

No TTY. No raw mode. No change to the app's own `main()`.

## How it works

`package:noir` ships drive mode: with `NOIR_DRIVE=1` in its environment,
`runTuiApp` mounts the app into a headless binding that paints into OpenTUI's
non-terminal testing renderer and publishes an `ext.noir.driver.*` VM-service
surface. This package is the client on the other end.

Keys and mouse reports are encoded to escape bytes here and injected through
the app's production ANSI parser, and locator clicks resolve through the
production render tree's hit testing — so a driven interaction takes the path
a real terminal would.

The app's stdin is a pipe the driver holds open and never writes to. If the
driving process ends without quitting the app, the pipe closes and the app
shuts itself down. An app started with `NOIR_DRIVE=1` by anything else never
reads its stdin.

## Install

```sh
dart pub add --dev noir_driver
```

## Use it from a test

[Drive the tutorial counter](https://btwld.github.io/noir/docs/testing/#drive-the-whole-app)
using its unchanged `bin/noir_demo.dart` entry point. The test registers
`driver.quit` for teardown, sends Space and checks the new count. A failed
`DriverFrameMatchers.containsText` assertion includes the captured rows.

Use `captureCells()` for color, attributes and trailing spaces. A normal
`capture()` trims trailing spaces on each line.

## Starting without a build step

The `build` option requires `noir_driver` 0.0.5 or later.
Keep the default for the tutorial and for normal application testing.

`launch` starts the app with `dart run`, which runs the app's build hooks
before the program starts. Pass `build: false` to skip that step for an app in
the package under test:

```dart
final driver = await NoirDriver.launch('bin/noir_demo.dart', build: false);
```

The app then starts as `dart bin/noir_demo.dart` does, with the entry point as an
absolute path, so that a file named like a `dart` command, such as `info`,
still runs as a file. It loads native assets through
`.dart_tool/native_assets.yaml`, the mapping that the package's last `dart run`
or `dart test` wrote, so the files that mapping names must still exist when the
app loads them:

- From Dart 3.14, each `dart run` and `dart test` stages its native assets in a
  temporary folder and deletes that folder when it exits. An app started with
  `build: false` after another run has replaced the mapping and exited cannot
  load them. Keep the default whenever another run can replace the mapping,
  such as another launch with the default in the same package.
- Before Dart 3.14, `dart run` copies native libraries to the same paths in
  `.dart_tool` each time. On Windows that copy fails once the test process has
  loaded one of those libraries, because Windows does not replace a loaded
  file. That is the case `build: false` is for.

## Locators

`DriverLocator.byKey`, `.byType`, `.byText`, and `.focused` match exactly and
case-sensitively against a freshly fetched tree. `find` is strict: it rejects
both zero matches and ambiguity, and a miss lists what the tree does contain.

When two nodes legitimately share a key, narrow instead of guessing:

```dart
DriverLocator.byKey('confirm').descendantOf(DriverLocator.byKey('dialog-b'))
DriverLocator.byType('Button').at(1)
```

An ancestor must resolve uniquely. Ambiguous ancestry throws from lookups and
waits, including `waitForAbsent`; it never counts as a missing target.

Only `ValueKey<String>` is a key locator. Text locators read `Text` and
`RichText` source, not painted cells — `waitForText` is the painted-cell wait.
Type locators are `runtimeType` strings, so `Select<String>` matches and
`Select` does not.

A locator click uses the match's own visible pointer route and never borrows an
ancestor's or descendant's. It does not auto-scroll: an offscreen, fully
obscured, or non-pointer target fails clearly rather than passing on a cell a
user could not reach.

## Waiting

Input waits for the app to paint before returning, capped short so a key the
app ignores does not cost a full timeout:

```dart
final painted = await driver.sendKey('enter');            // default window
await driver.sendKey('enter', settle: Duration(seconds: 2));
```

A `false` return means no frame arrived in time — which covers both an ignored
input and one the app is still working on — so a following `capture` may show
the pre-input frame. When an app can be slow, raise `settle` or assert through
`waitForText` or `waitFor`.

A settle window and the `timeout` of `waitForText`, `waitFor`, and
`waitForAbsent` each bound the whole wait, including a response the app never
sends. When one runs out the driver stops polling and ignores a late reply; it
does not cancel the request it gave up on. A timeout stays distinguishable: a
settle returns `false`, the waits throw `StateError` naming the last frame or
tree they saw (or that none arrived), and a service error propagates as
itself. A response without the shape its method promises throws
`FormatException` naming the method, and an error thrown by a callback passed
to a wait ends that wait as itself. Budgets run on a monotonic clock. The first
probe always goes out, so a zero timeout accepts only a response that is
already available.

Launching, the input request itself, and shutdown have budgets of their own,
and each throws `TimeoutException` when it runs out. The `timeout` of `launch`
bounds starting the app, connecting, and its first frame. `requestTimeout`
bounds each later service request, an input request included. `quit`, `kill`,
and `waitForExit` each take a `timeout` that bounds the exit and the release
of the connection and temporary files; when it runs out the app is killed.

## From the command line

From the [tutorial project](https://btwld.github.io/noir/docs/getting-started/),
run the counter and capture it before and after pressing Space.

```sh
printf 'capture --plain\nkey space\ncapture --plain\nquit\n' |
  dart run --verbosity=error noir_driver:drive bin/noir_demo.dart --size 80x24 --json
```

The driver writes frames to stdout and status to stderr. **Dart 3.10** can
prepend build-hook messages to stdout even with `--verbosity=error`, so the
first line may fail JSON parsing despite a successful exit. The Dart test
client avoids parsing the launcher's output.

For strict JSON on Dart 3.10, use the [sibling source checkout](https://btwld.github.io/noir/docs/installation/)
with both packages resolved from that checkout. From the application folder
after `dart pub get`, run the driver script with the app's package configuration.

```sh
printf 'capture --plain\nkey space\ncapture --plain\nquit\n' |
  dart --packages=.dart_tool/package_config.json ../noir/packages/noir_driver/bin/drive.dart bin/noir_demo.dart --size 80x24 --json
```

This skips the outer launcher only. The driver still builds the child app.
Expect two JSON lines containing `Count: 0` and `Count: 1` before the tutorial
label edit. For interactive commands, run `dart run noir_driver:drive bin/noir_demo.dart`.
Use `capture --cells`, `tree`, `find`, `wait`, `key`, `type`, `click`, `scroll`,
`resize`, `reload`, `watch on|off` and `quit`.

## What a capture proves

A capture shows a live app's output in OpenTUI's non-terminal renderer.
Verify raw-mode cleanup, Kitty, Sixel and OSC52 in the target terminal.

Known limits: a continuously animating app never reports `stable: true`, and
capture keeps working anyway; an app whose own quit path calls `exit` ends the
session; `reload` inherits `reassemble()`'s limits, so `main()` and `initState`
bodies still need a restart; and `DriverFrame.lines` is right-trimmed, so
trailing-space bugs need `captureCells`.

## License

BSD-3-Clause. See [LICENSE](LICENSE).
