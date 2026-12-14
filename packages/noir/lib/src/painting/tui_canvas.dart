import 'package:characters/characters.dart';
import 'package:meta/meta.dart';

import '../core/buffer.dart';
import '../core/color.dart';
import '../core/grapheme_metrics.dart';
import '../core/terminal_image.dart';
import '../core/terminal_style.dart';
import '../render/geometry.dart';
import 'text_highlight.dart';
import 'text_layout.dart';

/// The supported terminal paint vocabulary.
///
/// Framework paint passes provide an implementation. Applications and custom
/// decorations can record paint operations but cannot finalize or commit a
/// frame themselves.
abstract interface class TuiCanvas {
  /// Save the current clip state.
  void save();

  /// Restore the last saved clip state.
  void restore();

  /// Intersect subsequent drawing with [rect].
  void clipRect(Rect rect);

  /// Fill [rect] with [color].
  void fillRect(Rect rect, Color color);

  /// Draw [text] at [offset].
  void drawText(
    String text,
    Offset offset,
    Color foreground, {
    Color? background,
    int attributes = 0,
  });

  /// Draw a bordered box.
  void drawBox(
    Rect rect,
    BoxOptions options,
    Color borderColor,
    Color backgroundColor,
  );

  /// Set a single terminal cell.
  void setCell(
    Offset offset,
    String char,
    Color foreground,
    Color background,
    int attributes,
  );

  /// Draw a laid-out text snapshot.
  void drawTextLayout(
    TextLayout layout,
    Offset offset, {
    Rect? sourceRect,
    TextHighlight? selection,
  });

  /// Draw [image] into [destination] terminal cells.
  ///
  /// [pixelWidth] and [pixelHeight] describe the destination's real pixel
  /// extent when measured; zero delegates to OpenTUI's nominal fallback.
  void drawImage(
    TerminalImage image,
    Rect destination, {
    int pixelWidth = 0,
    int pixelHeight = 0,
    Rect? sourceRect,
    ImageProtocol protocol = ImageProtocol.auto,
  });
}

/// Creates a canvas recorder for a framework-owned paint pass.
@internal
TuiCanvas createTuiCanvas() => _TuiCanvasRecorder();

/// Encodes and commits a framework-owned canvas recording into [buffer].
@internal
void commitTuiCanvas(Buffer buffer, TuiCanvas canvas) {
  final recorder = canvas;
  if (recorder is! _TuiCanvasRecorder) {
    throw ArgumentError.value(
      canvas,
      'canvas',
      'must be the recorder supplied by the Noir framework',
    );
  }
  _openTuiCompositor.commit(buffer, recorder._finish());
}

/// Whether a cell drawn at [cell] on [canvas] now would survive the clip
/// the canvas applies, so an editor publishes its terminal cursor only where
/// its own paint can show.
///
/// A canvas that is not the framework recorder reports no clip.
@internal
bool tuiCanvasClipContains(TuiCanvas canvas, Offset cell) {
  if (canvas is! _TuiCanvasRecorder) return true;
  final clip = canvas._clip;
  return clip == null ||
      (cell.dx >= clip.left &&
          cell.dx < clip.right &&
          cell.dy >= clip.top &&
          cell.dy < clip.bottom);
}

final _openTuiCompositor = _OpenTuiCompositor();

final class _TuiCanvasRecorder implements TuiCanvas {
  final List<_TuiDrawCommand> _commands = <_TuiDrawCommand>[];
  final List<Rect?> _clipStack = <Rect?>[];
  Rect? _clip;
  bool _finished = false;

  /// Save the current clip state.
  @override
  void save() {
    _ensureOpen();
    _clipStack.add(_clip);
  }

  /// Restore the last saved clip state.
  @override
  void restore() {
    _ensureOpen();
    if (_clipStack.isEmpty) {
      throw StateError('Cannot restore a TuiCanvas without a matching save().');
    }
    _clip = _clipStack.removeLast();
  }

  /// Intersect subsequent drawing with [rect].
  @override
  void clipRect(Rect rect) {
    _ensureOpen();
    _clip = _intersect(_clip, rect);
  }

  /// Fill [rect] with [color].
  @override
  void fillRect(Rect rect, Color color) {
    _ensureOpen();
    _commands.add(_FillRectCommand(rect, color, clip: _clip));
  }

  /// Draw [text] at [offset].
  @override
  void drawText(
    String text,
    Offset offset,
    Color foreground, {
    Color? background,
    int attributes = 0,
  }) {
    _ensureOpen();
    _commands.add(
      _DrawTextCommand(
        text,
        offset,
        foreground,
        background: background,
        attributes: attributes,
        clip: _clip,
      ),
    );
  }

  /// Draw a bordered box.
  @override
  void drawBox(
    Rect rect,
    BoxOptions options,
    Color borderColor,
    Color backgroundColor,
  ) {
    _ensureOpen();
    _commands.add(
      _DrawBoxCommand(rect, options, borderColor, backgroundColor, clip: _clip),
    );
  }

  /// Set a single terminal cell.
  @override
  void setCell(
    Offset offset,
    String char,
    Color foreground,
    Color background,
    int attributes,
  ) {
    _ensureOpen();
    _commands.add(
      _SetCellCommand(
        offset,
        char,
        foreground,
        background,
        attributes,
        clip: _clip,
      ),
    );
  }

  /// Draw a laid-out text snapshot.
  @override
  void drawTextLayout(
    TextLayout layout,
    Offset offset, {
    Rect? sourceRect,
    TextHighlight? selection,
  }) {
    _ensureOpen();
    _commands.add(
      _DrawTextLayoutCommand(
        layout,
        offset,
        sourceRect: sourceRect,
        selection: selection,
        clip: _clip,
      ),
    );
  }

  @override
  void drawImage(
    TerminalImage image,
    Rect destination, {
    int pixelWidth = 0,
    int pixelHeight = 0,
    Rect? sourceRect,
    ImageProtocol protocol = ImageProtocol.auto,
  }) {
    _ensureOpen();
    _commands.add(
      _DrawImageCommand(
        image,
        destination,
        pixelWidth: pixelWidth,
        pixelHeight: pixelHeight,
        sourceRect: sourceRect,
        protocol: protocol,
        clip: _clip,
      ),
    );
  }

  /// Finish recording and return an immutable display list.
  _TuiDisplayList _finish() {
    _ensureOpen();
    if (_clipStack.isNotEmpty) {
      throw StateError('Cannot finish a TuiCanvas with unbalanced save().');
    }
    _finished = true;
    return _TuiDisplayList(List<_TuiDrawCommand>.unmodifiable(_commands));
  }

  void _ensureOpen() {
    if (_finished) {
      throw StateError('Cannot record commands after a paint pass finishes.');
    }
  }
}

/// Immutable list of terminal draw commands.
final class _TuiDisplayList {
  /// Creates a display list.
  const _TuiDisplayList(this.commands);

  /// Recorded commands in paint order.
  final List<_TuiDrawCommand> commands;
}

/// A single recorded terminal draw operation.
sealed class _TuiDrawCommand {
  const _TuiDrawCommand({this.clip});

  /// Optional clip rectangle active when this command was recorded.
  final Rect? clip;
}

/// Fill-rectangle command.
final class _FillRectCommand extends _TuiDrawCommand {
  /// Creates a fill-rectangle command.
  const _FillRectCommand(this.rect, this.color, {super.clip});

  /// Destination rectangle.
  final Rect rect;

  /// Fill color.
  final Color color;
}

/// Draw-text command.
final class _DrawTextCommand extends _TuiDrawCommand {
  /// Creates a draw-text command.
  const _DrawTextCommand(
    this.text,
    this.offset,
    this.foreground, {
    this.background,
    this.attributes = 0,
    super.clip,
  });

  /// Text to draw.
  final String text;

  /// Destination offset.
  final Offset offset;

  /// Foreground color.
  final Color foreground;

  /// Optional background color.
  final Color? background;

  /// Text attributes.
  final int attributes;
}

/// Draw-box command.
final class _DrawBoxCommand extends _TuiDrawCommand {
  /// Creates a draw-box command.
  const _DrawBoxCommand(
    this.rect,
    this.options,
    this.borderColor,
    this.backgroundColor, {
    super.clip,
  });

  /// Destination rectangle.
  final Rect rect;

  /// Border options.
  final BoxOptions options;

  /// Border color.
  final Color borderColor;

  /// Background color.
  final Color backgroundColor;
}

/// Set-cell command.
final class _SetCellCommand extends _TuiDrawCommand {
  /// Creates a set-cell command.
  const _SetCellCommand(
    this.offset,
    this.char,
    this.foreground,
    this.background,
    this.attributes, {
    super.clip,
  });

  /// Destination offset.
  final Offset offset;

  /// Cell glyph.
  final String char;

  /// Foreground color.
  final Color foreground;

  /// Background color.
  final Color background;

  /// Text attributes.
  final int attributes;
}

/// Draw-laid-out-text command.
final class _DrawTextLayoutCommand extends _TuiDrawCommand {
  /// Creates a laid-out-text command.
  const _DrawTextLayoutCommand(
    this.layout,
    this.offset, {
    this.sourceRect,
    this.selection,
    super.clip,
  });

  /// Text layout to draw.
  final TextLayout layout;

  /// Destination offset.
  final Offset offset;

  /// Optional source rectangle within the laid-out text buffer.
  final Rect? sourceRect;

  /// Optional source-text highlight.
  final TextHighlight? selection;
}

/// Draw-image command. Holding [image] keeps the native owner alive to commit.
final class _DrawImageCommand extends _TuiDrawCommand {
  const _DrawImageCommand(
    this.image,
    this.destination, {
    required this.pixelWidth,
    required this.pixelHeight,
    required this.sourceRect,
    required this.protocol,
    super.clip,
  });

  final TerminalImage image;
  final Rect destination;
  final int pixelWidth;
  final int pixelHeight;
  final Rect? sourceRect;
  final ImageProtocol protocol;
}

final class _TextPaintRun {
  _TextPaintRun({
    required this.x,
    required this.endX,
    required this.text,
    required this.foreground,
    required this.background,
    required this.attributes,
  });

  final int x;
  int endX;
  final StringBuffer text;
  final Color foreground;
  final Color background;
  final int attributes;
}

/// Encodes a display list into the current OpenTUI [Buffer].
final class _DisplayListEncoder {
  /// Encode [displayList] into [buffer].
  void encode(Buffer buffer, _TuiDisplayList displayList) {
    for (final command in displayList.commands) {
      final target = _targetFor(buffer, command.clip);
      switch (command) {
        case _FillRectCommand():
          target.fillRect(
            command.rect.left,
            command.rect.top,
            command.rect.width,
            command.rect.height,
            command.color,
          );
        case _DrawTextCommand():
          target.drawText(
            command.text,
            command.offset.dx,
            command.offset.dy,
            command.foreground,
            bg: command.background,
            attributes: command.attributes,
          );
        case _DrawBoxCommand():
          target.drawBox(
            command.rect.left,
            command.rect.top,
            command.rect.width,
            command.rect.height,
            command.options,
            command.borderColor,
            command.backgroundColor,
          );
        case _SetCellCommand():
          target.setCell(
            command.offset.dx,
            command.offset.dy,
            command.char,
            command.foreground,
            command.background,
            command.attributes,
          );
        case _DrawTextLayoutCommand():
          final source = command.sourceRect;
          if (source != null) {
            final drawTarget = _sourceClipTarget(
              buffer,
              command.clip,
              command.offset,
              source,
            );
            _drawTextLayoutRuns(drawTarget, command, source);
          } else {
            _drawTextLayoutRuns(target, command, null);
          }
        case _DrawImageCommand():
          final source = command.sourceRect;
          final clip = command.clip;
          buffer.drawImage(
            command.image,
            x: command.destination.left,
            y: command.destination.top,
            width: command.destination.width,
            height: command.destination.height,
            pixelWidth: command.pixelWidth,
            pixelHeight: command.pixelHeight,
            sourceX: source?.left ?? 0,
            sourceY: source?.top ?? 0,
            sourceWidth: source?.width,
            sourceHeight: source?.height,
            protocol: command.protocol,
            clipX: clip?.left,
            clipY: clip?.top,
            clipWidth: clip?.width,
            clipHeight: clip?.height,
          );
      }
    }
  }

  void _drawTextLayoutRuns(
    Buffer target,
    _DrawTextLayoutCommand command,
    Rect? sourceRect,
  ) {
    final layout = command.layout;
    final source =
        sourceRect ??
        Rect.fromLTWH(0, 0, layout.maxLineWidth, layout.lines.length);
    if (source.width <= 0 || source.height <= 0) {
      return;
    }

    for (
      var lineIndex = source.top;
      lineIndex < source.bottom && lineIndex < layout.lines.length;
      lineIndex++
    ) {
      if (lineIndex < 0) {
        continue;
      }
      final line = layout.lines[lineIndex];
      final destinationY = command.offset.dy + lineIndex - source.top;
      var cell = 0;
      _TextPaintRun? pending;

      void flush() {
        final run = pending;
        if (run == null) {
          return;
        }
        target.drawText(
          run.text.toString(),
          run.x,
          destinationY,
          run.foreground,
          bg: run.background,
          attributes: run.attributes,
        );
        pending = null;
      }

      for (final run in line.runs) {
        var sourceOffset = run.sourceStart;
        final baseAttributes = run.style.computedAttributes;
        final uri = run.uri;
        int? linkedAttributes;
        for (final cluster in run.text.characters) {
          final width = terminalCellWidth(cluster);
          final nextCell = cell + width;
          final sourceEnd = sourceOffset + cluster.length;
          if (cell >= source.left && nextCell <= source.right) {
            final x = command.offset.dx + cell - source.left;
            final foreground = _foregroundForCluster(
              command,
              run,
              sourceOffset,
              sourceEnd,
            );
            final background = _backgroundForCluster(
              command,
              run,
              sourceOffset,
              sourceEnd,
            );
            final attributes =
                uri == null ||
                    !target.acceptsTextCluster(x, destinationY, width)
                ? baseAttributes
                : linkedAttributes ??= target.attributesWithLink(
                    baseAttributes,
                    uri,
                  );
            final current = pending;
            if (current != null &&
                current.endX == x &&
                current.foreground == foreground &&
                current.background == background &&
                current.attributes == attributes) {
              current
                ..text.write(cluster)
                ..endX = x + width;
            } else {
              flush();
              pending = _TextPaintRun(
                x: x,
                endX: x + width,
                text: StringBuffer(cluster),
                foreground: foreground,
                background: background,
                attributes: attributes,
              );
            }
          } else {
            flush();
          }
          cell = nextCell;
          sourceOffset = sourceEnd;
          if (cell >= source.right) {
            break;
          }
        }
      }
      flush();
    }
  }

  Color _foregroundForCluster(
    _DrawTextLayoutCommand command,
    TextLayoutRun run,
    int sourceStart,
    int sourceEnd,
  ) {
    final selection = command.selection;
    if (selection != null &&
        _selectionIntersects(selection, sourceStart, sourceEnd)) {
      return selection.foregroundColor ?? run.style.color;
    }
    return run.style.color;
  }

  Color _backgroundForCluster(
    _DrawTextLayoutCommand command,
    TextLayoutRun run,
    int sourceStart,
    int sourceEnd,
  ) {
    final selection = command.selection;
    if (selection != null &&
        _selectionIntersects(selection, sourceStart, sourceEnd)) {
      return selection.backgroundColor ?? const Color(0.3, 0.5, 0.9, 0.5);
    }
    return run.style.backgroundColor ?? Color.transparent;
  }

  /// Whether the half-open selection covers any unit of a cluster's source
  /// range. An empty selection covers nothing, even inside a cluster.
  bool _selectionIntersects(
    TextHighlight selection,
    int sourceStart,
    int sourceEnd,
  ) =>
      selection.start < selection.end &&
      sourceStart < selection.end &&
      sourceEnd > selection.start;

  Buffer _targetFor(Buffer buffer, Rect? clip) {
    final bufferClip = Rect.fromLTWH(0, 0, buffer.width, buffer.height);
    final effectiveClip = clip == null
        ? bufferClip
        : _intersect(bufferClip, clip);
    return buffer.clipped(
      clipX: effectiveClip.left,
      clipY: effectiveClip.top,
      clipWidth: effectiveClip.width,
      clipHeight: effectiveClip.height,
    );
  }

  Buffer _sourceClipTarget(
    Buffer buffer,
    Rect? commandClip,
    Offset offset,
    Rect source,
  ) {
    final bufferClip = Rect.fromLTWH(0, 0, buffer.width, buffer.height);
    final destinationClip = Rect.fromLTWH(
      offset.dx,
      offset.dy,
      source.width,
      source.height,
    );
    var effectiveClip = _intersect(bufferClip, destinationClip);
    if (commandClip != null) {
      effectiveClip = _intersect(effectiveClip, commandClip);
    }
    return buffer.clipped(
      clipX: effectiveClip.left,
      clipY: effectiveClip.top,
      clipWidth: effectiveClip.width,
      clipHeight: effectiveClip.height,
    );
  }
}

/// Compositor that applies a recorded display list to OpenTUI.
final class _OpenTuiCompositor {
  final _DisplayListEncoder _encoder = _DisplayListEncoder();

  /// Commit [displayList] to the current frame [buffer].
  void commit(Buffer buffer, _TuiDisplayList displayList) {
    _encoder.encode(buffer, displayList);
  }
}

Rect _intersect(Rect? a, Rect b) {
  if (a == null) {
    return b;
  }
  final left = a.left > b.left ? a.left : b.left;
  final top = a.top > b.top ? a.top : b.top;
  final right = a.right < b.right ? a.right : b.right;
  final bottom = a.bottom < b.bottom ? a.bottom : b.bottom;
  if (right <= left || bottom <= top) {
    return Rect.fromLTWH(left, top, 0, 0);
  }
  return Rect.fromLTRB(left, top, right, bottom);
}
