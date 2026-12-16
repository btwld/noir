// Cell builders take the highlighted flag positionally, as the list, table,
// tree, and autocomplete builders do.
// ignore_for_file: avoid_positional_boolean_parameters

import 'package:noir/noir.dart';
import 'package:test/test.dart';

import '../helpers/test_element_host.dart';

/// A state that replaces a resource and retires the old one with
/// [State.deferDispose] releases it only after every descendant that read it
/// has moved to the replacement, including descendants that a
/// [LayoutBuilder] reconciles during layout rather than during the build.
void main() {
  final containers = <String, _Container>{
    'a ListView': (cell, scope) => ListView(
      itemCount: 2,
      height: 2,
      controller: scope.viewport,
      itemBuilder: (context, index, selected) => cell,
    ),
    'a LayoutBuilder': (cell, scope) =>
        LayoutBuilder(builder: (context, constraints) => cell),
    'a DataTable': (cell, scope) => DataTable(
      columns: const [DataColumn(label: 'a')],
      rowCount: 2,
      height: 3,
      controller: scope.viewport,
      cellBuilder: (context, row, column) => cell,
    ),
    'a TreeView': (cell, scope) => TreeView<String>(
      controller: scope.tree,
      height: 2,
      viewportController: scope.viewport,
      itemBuilder: (context, node, selected) => cell,
    ),
    'an Autocomplete': (cell, scope) => Autocomplete<String>(
      controller: scope.text,
      options: const ['a', 'b'],
      status: AutocompleteStatus.ready,
      optionBuilder: (context, option, highlighted) => cell,
      onChanged: (_) {},
      onSelected: (_) {},
      onDismiss: () {},
    ),
  };

  for (final MapEntry(key: name, value: container) in containers.entries) {
    test('$name moves its descendants off a retired resource before it '
        'is released', () {
      final log = <String>[];
      final tree = TreeViewController<String>(
        roots: [
          TreeNode.leaf(id: 'a', value: 'a'),
          TreeNode.leaf(id: 'b', value: 'b'),
        ],
      );
      addTearDown(tree.dispose);
      final host = TestElementHost()
        ..mount(_Host(generation: 1, log: log, tree: tree, build: container))
        ..pumpFrame(constraints: _space);
      expect(log, isNotEmpty);
      expect(log.where((entry) => entry.startsWith('cell-mount:')), isNotEmpty);
      log.clear();

      host
        ..update(_Host(generation: 2, log: log, tree: tree, build: container))
        ..pumpFrame(constraints: _space);

      expect(
        log.where((entry) => entry.contains('released')),
        isEmpty,
        reason: 'a descendant read a retired resource after its release: $log',
      );
      final moves = log.indexWhere((e) => e.startsWith('cell-move:'));
      final release = log.indexOf('release:resource-1');
      expect(moves, isNot(-1), reason: '$log');
      expect(release, greaterThan(moves), reason: '$log');
      expect(log.where((entry) => entry == 'release:resource-1'), hasLength(1));
      expect(log, contains('release:viewport-1'));
      expect(log, contains('release:text-1'));

      host.dispose();
      expect(log.where((e) => e.startsWith('release:')).toList()..sort(), [
        'release:resource-1',
        'release:resource-2',
        'release:text-1',
        'release:text-2',
        'release:viewport-1',
        'release:viewport-2',
      ]);
    });
  }

  test('a retired resource waits for a layout build that failed', () {
    final log = <String>[];
    var failBuild = false;
    final tree = TreeViewController<String>(roots: const []);
    addTearDown(tree.dispose);
    Widget failing(Widget cell, _Scope scope) => LayoutBuilder(
      builder: (context, constraints) {
        if (failBuild) throw StateError('builder failed');
        return cell;
      },
    );
    final host = TestElementHost()
      ..mount(_Host(generation: 1, log: log, tree: tree, build: failing))
      ..pumpFrame(constraints: _space);
    log.clear();

    failBuild = true;
    host.update(_Host(generation: 2, log: log, tree: tree, build: failing));
    expect(() => host.pumpFrame(constraints: _space), throwsStateError);
    expect(log, isNot(contains('release:resource-1')));

    failBuild = false;
    host.pumpFrame(constraints: _space);
    final moves = log.indexWhere((e) => e.startsWith('cell-move:'));
    expect(moves, isNot(-1), reason: '$log');
    expect(log.indexOf('release:resource-1'), greaterThan(moves));
    expect(log.where((e) => e.contains('released')), isEmpty, reason: '$log');
    host.dispose();
  });

  test('a retired resource is released when its pending layout build is '
      'torn down instead', () {
    final log = <String>[];
    final tree = TreeViewController<String>(roots: const []);
    addTearDown(tree.dispose);
    Widget plain(Widget cell, _Scope scope) =>
        LayoutBuilder(builder: (context, constraints) => cell);
    final host = TestElementHost()
      ..mount(_Host(generation: 1, log: log, tree: tree, build: plain))
      ..pumpFrame(constraints: _space)
      ..update(_Host(generation: 2, log: log, tree: tree, build: plain));
    log.clear();

    host.dispose();
    expect(log.where((e) => e.contains('released')), isEmpty, reason: '$log');
    expect(log.where((e) => e == 'release:resource-1'), hasLength(1));
    expect(
      log.indexOf('release:resource-1'),
      greaterThan(log.indexWhere((e) => e.startsWith('cell-dispose:'))),
      reason: '$log',
    );
  });
}

const _space = BoxConstraints(maxWidth: 20, maxHeight: 6);

typedef _Container = Widget Function(Widget cell, _Scope scope);

/// The caller-owned objects a container borrows from [_Host].
final class _Scope {
  _Scope(this.generation, this.log, this.tree)
    : resource = _Resource('resource-$generation', log),
      viewport = _TrackedViewport('viewport-$generation', log),
      text = _TrackedText('text-$generation', log);

  final int generation;
  final List<String> log;
  final TreeViewController<String> tree;
  final _Resource resource;
  final _TrackedViewport viewport;
  final _TrackedText text;

  void release() {
    resource.release();
    viewport.dispose();
    text.dispose();
  }
}

class _Host extends StatefulWidget {
  const _Host({
    required this.generation,
    required this.log,
    required this.tree,
    required this.build,
  });

  final int generation;
  final List<String> log;
  final TreeViewController<String> tree;
  final _Container build;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late _Scope _scope = _Scope(widget.generation, widget.log, widget.tree);

  @override
  void didUpdateWidget(_Host oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.generation == widget.generation) return;
    final retired = _scope;
    _scope = _Scope(widget.generation, widget.log, widget.tree);
    deferDispose(retired.release);
  }

  @override
  void dispose() {
    _scope.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.build(_Cell(_scope.resource), _scope);
}

/// Reads its resource when it mounts, moves, and unmounts.
class _Cell extends StatefulWidget {
  const _Cell(this.resource);

  final _Resource resource;

  @override
  State<_Cell> createState() => _CellState();
}

class _CellState extends State<_Cell> {
  @override
  void initState() {
    super.initState();
    widget.resource.log.add('cell-mount:${widget.resource.read()}');
  }

  @override
  void didUpdateWidget(_Cell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.resource, widget.resource)) return;
    widget.resource.log.add(
      'cell-move:${oldWidget.resource.read()}->${widget.resource.read()}',
    );
  }

  @override
  void dispose() {
    widget.resource.log.add('cell-dispose:${widget.resource.read()}');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox(width: 1, height: 1);
}

final class _Resource {
  _Resource(this.name, this.log);

  final String name;
  final List<String> log;
  bool _released = false;

  String read() => _released ? '$name (released)' : name;

  void release() {
    _released = true;
    log.add('release:$name');
  }
}

final class _TrackedViewport extends ViewportController {
  _TrackedViewport(this.name, this.log);

  final String name;
  final List<String> log;
  bool _released = false;

  @override
  void removeListener(VoidCallback listener) {
    if (_released) log.add('detach:$name (released)');
    super.removeListener(listener);
  }

  @override
  void dispose() {
    _released = true;
    log.add('release:$name');
    super.dispose();
  }
}

final class _TrackedText extends TextEditingController {
  _TrackedText(this.name, this.log);

  final String name;
  final List<String> log;
  bool _released = false;

  @override
  void removeListener(VoidCallback listener) {
    if (_released) log.add('detach:$name (released)');
    super.removeListener(listener);
  }

  @override
  void dispose() {
    _released = true;
    log.add('release:$name');
    super.dispose();
  }
}
