/// Example-local page chrome, with colors from `Theme.of`.
library;

import 'package:noir/noir.dart';

/// One entry of a [DemoScaffold] help row: the [key] to press and the
/// [action] it performs.
typedef DemoShortcut = ({String key, String action});

/// The standard demo frame: themed surface, bold title, muted hint, body.
class DemoScaffold extends StatelessWidget {
  /// Frames [child] under a bold [title], an optional muted [hint] or help
  /// row of [shortcuts], and any [titleTrailing] widgets laid on the title
  /// row.
  const DemoScaffold({
    required this.title,
    required this.child,
    this.hint,
    this.shortcuts = const [],
    this.titleTrailing = const [],
    super.key,
  });

  /// Bold heading on the first row.
  final String title;

  /// Muted instruction line under the title; omitted when null.
  ///
  /// The line never wraps: text that does not fit ends in an ellipsis
  /// rather than leaving its last words alone on a row of their own.
  final String? hint;

  /// Keys the demo answers to, shown as one help row under the title.
  ///
  /// Each key is followed by its muted action, and entries are separated by
  /// a dot, as terminal help rows conventionally are. List the essential
  /// keys first: a row too wide for the terminal ends in an ellipsis.
  final List<DemoShortcut> shortcuts;

  /// Widgets laid after the title on the same row — a badge, a spinner.
  final List<Widget> titleTrailing;

  /// Demo body below the header.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hint = this.hint;
    return Container(
      color: theme.surface,
      alignment: Alignment.topLeft,
      padding: const EdgeInsets(left: 2, top: 1, right: 2, bottom: 1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            spacing: 1,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: theme.text,
                  fontWeight: FontWeight.bold,
                ),
              ),
              ...titleTrailing,
            ],
          ),
          if (hint != null)
            Text(
              hint,
              style: TextStyle(color: theme.textMuted),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
            ),
          if (shortcuts.isNotEmpty)
            Text.rich(
              TextSpan(
                children: [
                  for (var i = 0; i < shortcuts.length; i++) ...[
                    if (i > 0)
                      TextSpan(
                        text: ' · ',
                        style: TextStyle(color: theme.border),
                      ),
                    TextSpan(
                      text: shortcuts[i].key,
                      style: TextStyle(color: theme.text),
                    ),
                    TextSpan(
                      text: ' ${shortcuts[i].action}',
                      style: TextStyle(color: theme.textMuted),
                    ),
                  ],
                ],
              ),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
            ),
          const SizedBox(height: 1),
          child,
        ],
      ),
    );
  }
}
