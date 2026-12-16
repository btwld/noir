# Migrate to Noir 0.1.0

If you use `noir_driver` or `noir_signals`, upgrade Noir and the companions
you use together. The 0.1.0 companions require `noir: ^0.1.0`. Keep
`noir_driver` in your application's `dev_dependencies`.

## Remove renderer auto-flush controls

If you import `package:noir/noir_low_level.dart`, delete calls to
`Renderer.setAutoFlush`, reads of `Renderer.autoFlush`, and the
`autoFlush:` named argument to `Renderer.render`. A frame is written and
flushed by OpenTUI. Keep any other arguments your render call needs.

### Before

```dart
renderer.setAutoFlush(false);
renderer.render(force: true, autoFlush: renderer.autoFlush);
```

### After

```dart
renderer.render(force: true);
```

## Use one cell per spinner frame

Each custom `Spinner` frame must be one grapheme cluster that fits in one
terminal cell. Replace multi-character frames such as `'..'` and wide
glyphs such as `'😀'` with one-cell frames. The built-in frame sets already
fit.

```dart
const Spinner(frames: SpinnerFrames.line)
```

Noir throws `ArgumentError` when a spinner with an invalid frame mounts
or updates, including in release builds. An existing spinner keeps running
with its last accepted frames after a rejected update.

## Correct invalid arguments in release builds

These inputs were already rejected by debug assertions. Release builds now
reject them with `ArgumentError` as well.

- Give `ProgressBar` a non-negative width and `DiffView` a positive split
  column width.
- Give `TextInput` and `TextArea` at most one of `controller` and `value`.
  Both are optional.
- Keep `ListView`'s item count and height non-negative and its item extent
  at least one.
- Keep `DataTable`'s row count non-negative and leave room for a body row
  when you set its height.

See the [0.1.0 changelog](CHANGELOG.md#010) for the complete behavior changes.
