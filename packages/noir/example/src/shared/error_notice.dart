/// Example-local presentation of a failure the user can act on.
library;

import 'package:noir/noir.dart';

/// A failure as the examples show it: a marked title, what went wrong, and
/// what to do next.
///
/// The title carries [Icons.close] as well as the theme's danger color, so
/// the notice still reads as an error without color. [detail] says what
/// went wrong in the body color, and [hint] gives the next step, muted. Both
/// line up under the title's text.
class ErrorNotice extends StatelessWidget {
  /// Shows [title] marked as an error, with an optional [detail] and [hint].
  const ErrorNotice(this.title, {this.detail, this.hint, super.key});

  /// What failed, in a few words.
  final String title;

  /// What went wrong, such as the error's message.
  final String? detail;

  /// The next step the user can take.
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final heading = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '${Icons.close} ',
            style: TextStyle(color: theme.danger),
          ),
          TextSpan(
            text: title,
            style: TextStyle(color: theme.danger, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
    final detail = this.detail;
    final hint = this.hint;
    if (detail == null && hint == null) return heading;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        heading,
        if (detail != null)
          Padding(padding: const EdgeInsets.only(left: 2), child: Text(detail)),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.only(left: 2),
            child: Text(hint, style: TextStyle(color: theme.textMuted)),
          ),
      ],
    );
  }
}
