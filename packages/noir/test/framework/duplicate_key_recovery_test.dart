import 'package:noir/noir.dart';
import 'package:noir/noir_low_level.dart';
import 'package:noir/src/framework/element.dart';
import 'package:test/test.dart';

void main() {
  test('a duplicate key names its parent and both child positions', () {
    final owner = BuildOwner();
    final element = Column(
      key: const ValueKey<String>('transcript'),
      children: const <Widget>[
        Text('a', key: ValueKey<String>('a')),
        Text('b', key: ValueKey<String>('entry-1')),
        Text('c', key: ValueKey<String>('c')),
        Text('d', key: ValueKey<String>('entry-1')),
      ],
    ).createElement();

    expect(
      () => element.mount(null, owner),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          allOf(
            contains('ValueKey(entry-1)'),
            contains('children[1] and children[3]'),
            contains('Column(key: ValueKey(transcript))'),
          ),
        ),
      ),
    );
    expect(element.mounted, isFalse);
  });

  test('a rebuild with duplicate keys can be corrected on the next pass', () {
    final owner = BuildOwner();
    final host = _Host(ids: const <String>['a', 'b']).createElement()
      ..mount(null, owner);
    owner.buildScope();
    final state = (host as StatefulElement).state as _HostState;
    final column = host.children.single as MultiChildRenderObjectElement;
    final retained = column.children.first;
    final retainedState = (retained as StatefulElement).state;

    state.show(const <String>['a', 'b', 'a']);
    expect(
      owner.buildScope,
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          allOf(
            contains('ValueKey(a)'),
            contains('children[0] and children[2]'),
            contains('Column'),
            contains('built by _Host'),
          ),
        ),
      ),
    );
    // Rejected before any child was touched.
    expect(column.children, hasLength(2));
    expect(column.children.first, same(retained));

    state.show(const <String>['a', 'b', 'c']);
    owner.buildScope();

    expect(column.children, hasLength(3));
    expect(column.children.first, same(retained));
    expect(
      (column.children.first as StatefulElement).state,
      same(retainedState),
    );
    expect(_labels(column), <String>['a', 'b', 'c']);
    host.unmount();
  });
}

List<String> _labels(MultiChildRenderObjectElement column) => <String>[
  for (final child in column.children) (child.widget as _Entry).id,
];

class _Host extends StatefulWidget {
  const _Host({required this.ids});

  final List<String> ids;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late List<String> _ids = widget.ids;

  void show(List<String> ids) => setState(() => _ids = ids);

  @override
  Widget build(BuildContext context) => Column(
    children: <Widget>[
      for (final id in _ids) _Entry(id, key: ValueKey<String>(id)),
    ],
  );
}

class _Entry extends StatefulWidget {
  const _Entry(this.id, {super.key});

  final String id;

  @override
  State<_Entry> createState() => _EntryState();
}

class _EntryState extends State<_Entry> {
  @override
  Widget build(BuildContext context) => Text(widget.id);
}
