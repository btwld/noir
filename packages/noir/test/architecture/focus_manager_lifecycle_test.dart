import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('FocusManager key subscription is disposed by BuildOwner', () {
    final focusManagerSource = File(
      'lib/src/framework/focus_manager.dart',
    ).readAsStringSync();
    final buildOwnerSource = File(
      'lib/src/framework/owner.dart',
    ).readAsStringSync();

    // test/framework/focus_transition_test.dart holds that a disposed
    // FocusManager stops routing keys.
    expect(focusManagerSource, contains('InputSubscription'));
    expect(
      buildOwnerSource,
      contains('attempt(focusManager.dispose)'),
      reason:
          'BuildOwner must attempt FocusManager disposal even when an '
          'earlier owned cleanup fails.',
    );
  });

  test('FocusNode child membership has one identity store and cached read-only '
      'view', () {
    final file = File('lib/src/framework/focus_manager.dart');
    final fileSource = file.readAsStringSync();
    // FocusManager also owns a notification queue. The one-store invariant
    // concerns FocusNode's child membership, not every set in the library.
    final source = fileSource.substring(
      fileSource.indexOf('class FocusNode '),
      fileSource.indexOf('class FocusScopeNode '),
    );
    // test/framework/framework_identity_collections_test.dart holds the
    // view's behavior; this holds that nothing else stores or writes it.
    expect(
      RegExp(r'Set<FocusNode>\.identity\(\)').allMatches(source),
      hasLength(1),
    );
    final stores = RegExp(
      r'final Set<FocusNode> (\w+) = Set<FocusNode>\.identity\(\);',
    ).allMatches(source).toList();
    expect(stores, hasLength(1));
    final store = stores.single.group(1)!;
    final views = RegExp(
      r'late final Set<FocusNode> (\w+) =\s*'
      r'UnmodifiableSetView<FocusNode>\(\s*(\w+),?\s*\)',
    ).allMatches(source).toList();
    expect(views, hasLength(1));
    expect(views.single.group(2), store, reason: 'the view wraps the store');
    final view = views.single.group(1)!;
    expect(source, contains('Iterable<FocusNode> get children => $view;'));
    expect(
      RegExp(
        '${RegExp.escape(store)}\\.(add|addAll|clear|remove|removeAll|'
        r'removeWhere|retainAll|retainWhere)\(',
      ).allMatches(source).map((match) => match.group(1)),
      ['add', 'remove'],
    );
  });
}
