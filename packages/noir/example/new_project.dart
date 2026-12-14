// New project: three questions between lines of ordinary output.
//
//   dart run example/new_project.dart
//   dart run example/new_project.dart --accessible
//   dart run example/new_project.dart < /dev/null
//
// Each question is drawn on stderr below the cursor and leaves a one-line
// receipt once it is answered. The plan goes to stdout. Escape cancels and
// Ctrl+C interrupts; either ends the program without creating anything.
// Without a terminal on stdin and stderr nothing is asked, and the plan uses
// the defaults. `--accessible` asks in plain lines instead.
import 'dart:io';

import 'package:noir/noir.dart';

/// What the wizard decided.
typedef ProjectPlan = ({String name, String template, bool git});

/// The plan used for every question that cannot be asked.
const ProjectPlan defaultPlan = (
  name: 'my_app',
  template: 'console',
  git: true,
);

/// The project templates on offer.
const templates = <PromptOption<String>>[
  PromptOption(value: 'console', label: 'Console app', hint: 'a CLI program'),
  PromptOption(value: 'package', label: 'Package', hint: 'a reusable library'),
  PromptOption(value: 'tui', label: 'Terminal UI', hint: 'a full-screen app'),
];

/// Says what is wrong with a package name, or returns null for a valid one.
String? validateName(String value) {
  if (value.isEmpty) return 'Enter a name.';
  if (!RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(value)) {
    return 'Use lowercase letters, digits, and underscores.';
  }
  return null;
}

/// How the wizard ended: with a plan, or with the exit code to stop with.
typedef WizardOutcome = ({ProjectPlan? plan, int exitCode});

/// Asks for the project's name, template, and whether to use Git.
///
/// A question the session cannot ask keeps its default. A cancelled one
/// ends the wizard: exit code 130 after Ctrl+C, 1 otherwise.
Future<WizardOutcome> askProject(PromptSession prompts) async {
  T? answerOr<T>(PromptResult<T> result, T fallback) => switch (result) {
    PromptAnswered(:final value) => value,
    PromptUnavailable() => fallback,
    PromptCancelled() => null,
  };
  int stopCode(PromptResult<Object?> result) => switch (result) {
    PromptCancelled(reason: PromptCancelReason.interrupt) => 130,
    _ => 1,
  };

  final nameResult = await prompts.text(
    'Project name',
    placeholder: defaultPlan.name,
    validator: validateName,
  );
  final name = answerOr(nameResult, defaultPlan.name);
  if (name == null) return (plan: null, exitCode: stopCode(nameResult));

  final templateResult = await prompts.select('Template', options: templates);
  final template = answerOr(templateResult, defaultPlan.template);
  if (template == null) return (plan: null, exitCode: stopCode(templateResult));

  final gitResult = await prompts.confirm(
    'Initialize a Git repository?',
    initialValue: defaultPlan.git,
  );
  final git = answerOr(gitResult, defaultPlan.git);
  if (git == null) return (plan: null, exitCode: stopCode(gitResult));

  return (plan: (name: name, template: template, git: git), exitCode: 0);
}

Future<void> main(List<String> arguments) async {
  final prompts = PromptSession(
    accessible: arguments.contains('--accessible'),
    colors: (Platform.environment['NO_COLOR'] ?? '').isEmpty,
  );
  final WizardOutcome outcome;
  try {
    outcome = await askProject(prompts);
  } finally {
    await prompts.close();
  }
  final plan = outcome.plan;
  if (plan == null) {
    stderr.writeln('Nothing was created.');
    exitCode = outcome.exitCode;
    return;
  }
  stdout
    ..writeln('name: ${plan.name}')
    ..writeln('template: ${plan.template}')
    ..writeln('git: ${plan.git}');
}
