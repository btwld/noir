// ignore_for_file: avoid_positional_boolean_parameters
import 'package:noir/noir.dart';
import 'package:test/test.dart';

import '../helpers/buffer_capture.dart';
import '../helpers/key_driver.dart';
import '../helpers/tui_test_app.dart';

const _columns = [
  DataColumn(label: 'name', sortable: true),
  DataColumn(label: 'qty', width: 5, alignment: Alignment.centerRight),
  DataColumn(label: 'state', flex: 2),
];

Widget _cell(BuildContext context, int row, int column) => Text(
  switch (column) {
    0 => 'item$row',
    1 => '$row',
    _ => 'ok',
  },
  maxLines: 1,
  softWrap: false,
);

void main() {
  group('DataTable layout', () {
    test('every row breaks its columns at the same terminal columns', () {
      final capture = BufferCapture(width: 24, height: 6);
      try {
        final frame = capture.capture(
          const DataTable(columns: _columns, rowCount: 3, cellBuilder: _cell),
        );
        // The fixed 5-cell qty column is right-aligned, so its digit lands on
        // the same x in the header row's neighbourhood and in every body row.
        final digits = [
          for (var row = 2; row < 5; row++) frame.findText('${row - 2}').first,
        ];
        expect(digits.map((position) => position.x).toSet(), hasLength(1));
      } finally {
        capture.dispose();
      }
    });

    test('a fixed width beats flex and leaves the rest proportional', () {
      final capture = BufferCapture(width: 30, height: 4);
      try {
        final frame = capture.capture(
          const DataTable(
            columns: [
              DataColumn(label: 'a'),
              DataColumn(label: 'bb', width: 4),
              DataColumn(label: 'ccc', flex: 2),
            ],
            rowCount: 1,
            cellBuilder: _cell,
          ),
        );
        // 30 cells minus the fixed 4 and two default spacing gaps leaves 24
        // split 1:2 -> 8 and 16, with one blank cell between neighbors.
        expect(frame.findText('bb').single.x, 9);
        expect(frame.findText('ccc').single.x, 14);
      } finally {
        capture.dispose();
      }
    });

    test('the scroll indicator gutter is reserved in the header too', () {
      final capture = BufferCapture(width: 24, height: 6);
      try {
        Iterable<int> headerAndBodyX(bool indicator) {
          final frame = capture.capture(
            DataTable(
              columns: const [
                DataColumn(label: 'l'),
                DataColumn(label: 'r', alignment: Alignment.centerRight),
              ],
              rowCount: 2,
              height: 5,
              showScrollIndicator: indicator,
              cellBuilder: (context, row, column) =>
                  Text(column == 0 ? 'a' : 'b'),
            ),
          );
          return [frame.findText('r').single.x, frame.findText('b').first.x];
        }

        expect(headerAndBodyX(false).toSet(), hasLength(1));
        expect(headerAndBodyX(true).toSet(), hasLength(1));
      } finally {
        capture.dispose();
      }
    });

    test('the header sits on the first row and the body fills the rest', () {
      final capture = BufferCapture(width: 24, height: 8);
      try {
        final frame = capture.capture(
          const DataTable(
            columns: _columns,
            rowCount: 20,
            height: 6,
            cellBuilder: _cell,
          ),
        );
        expect(frame.findText('name'), hasLength(1));
        // height 6 = header + five body rows. No spacer under the header.
        expect(frame.findText('item0').single.y, 1);
        expect(frame.findText('item4').single.y, 5);
        expect(frame.findText('item5'), isEmpty);
      } finally {
        capture.dispose();
      }
    });
  });

  group('DataTable body', () {
    test('a short parent bounds the body under the header', () async {
      final app = createTuiTestApp(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 4,
              child: DataTable(
                autofocus: true,
                columns: _columns,
                rowCount: 20,
                selectedIndex: 0,
                showScrollIndicator: true,
                cellBuilder: _cell,
              ),
            ),
            const Text('below'),
          ],
        ),
        width: 24,
        height: 6,
      );
      try {
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        app.pumpFrame();
        for (var i = 0; i < 5; i++) {
          app.mockInput.pressArrow(ArrowDirection.down);
          app.pumpFrame();
        }
        final frame = app.captureFrame();
        final lines = frame.toLines();
        // The default ten-row table gets four rows: the header and a
        // three-row body window that follows the highlight.
        expect(lines[0], contains('name'));
        expect(lines[3], contains('item5'));
        expect(frame.getChar(23, 3), '▼');
        expect(lines[4].trim(), 'below');
      } finally {
        app.dispose();
      }
    });

    test('clicking the last row while the caller removes it', () async {
      // The click focuses and moves the body's highlight, so the body
      // rebuilds in the same frame the caller drops the row it confirmed.
      final rows = List<String>.generate(4, (i) => 'row$i');
      final key = GlobalKey<_RemovingTableState>();
      final app = createTuiTestApp(
        _RemovingTable(key: key, rows: rows),
        width: 24,
        height: 6,
      );
      try {
        await Future<void>.delayed(Duration.zero);
        app.pumpFrame();
        app.mockMouse.click(1, 4);
        await Future<void>.delayed(Duration.zero);
        app.pumpFrame();
        expect(rows, ['row0', 'row1', 'row2']);
        expect(app.captureFrame().toText(), isNot(contains('row3')));
      } finally {
        app.dispose();
      }
    });

    test('only the visible rows are built', () {
      final built = <int>[];
      final capture = BufferCapture(width: 24, height: 8);
      try {
        capture.capture(
          DataTable(
            columns: _columns,
            rowCount: 5000,
            height: 6,
            cellBuilder: (context, row, column) {
              if (column == 0) built.add(row);
              return const Text('x');
            },
          ),
        );
        expect(built, [0, 1, 2, 3, 4]);
      } finally {
        capture.dispose();
      }
    });

    test('ArrowDown moves the highlight and Enter confirms it', () async {
      final changes = <int>[];
      final selects = <int>[];
      final driver = KeyDriver(
        DataTable(
          autofocus: true,
          columns: _columns,
          rowCount: 10,
          height: 6,
          selectedIndex: 0,
          cellBuilder: _cell,
          onChanged: changes.add,
          onSelect: selects.add,
        ),
      );
      await driver.ready();

      await driver.sendLogicalKey(LogicalKeyboardKey.arrowDown);
      expect(changes, [1]);
      await driver.sendLogicalKey(LogicalKeyboardKey.enter, code: 13);
      expect(selects, [1]);
      driver.dispose();
    });

    test('clicking a body row selects it, offset past the header', () async {
      final selects = <int>[];
      final driver = KeyDriver(
        DataTable(
          columns: _columns,
          rowCount: 10,
          height: 6,
          selectedIndex: 0,
          cellBuilder: _cell,
          onSelect: selects.add,
        ),
        paintFrames: true,
      );
      await driver.ready();

      // y=1 is the first body row: y=0 is the header.
      await driver.sendMouse(
        MouseEvent(
          type: MouseEventType.down,
          button: MouseButton.left,
          x: 1,
          y: 2,
        ),
      );
      expect(selects, [1]);
      driver.dispose();
    });

    test(
      'a focused body paints its highlight on selectedBackgroundColor',
      () async {
        final app = createTuiTestApp(
          const DataTable(
            autofocus: true,
            columns: _columns,
            rowCount: 4,
            height: 5,
            selectedIndex: 1,
            selectedBackgroundColor: Color.magenta,
            cellBuilder: _cell,
          ),
          width: 24,
          height: 6,
        );
        try {
          await Future<void>.delayed(Duration.zero);
          await Future<void>.delayed(Duration.zero);
          app.pumpFrame();
          final frame = app.captureFrame();
          expect(frame, BufferMatchers.hasBackgroundAt(0, 2, Color.magenta));
          expect(
            frame,
            isNot(BufferMatchers.hasBackgroundAt(0, 1, Color.magenta)),
          );
        } finally {
          app.dispose();
        }
      },
    );
  });

  group('DataTable sorting', () {
    test('the sorted column carries a direction arrow', () {
      final capture = BufferCapture(width: 24, height: 4);
      try {
        expect(
          capture
              .capture(
                const DataTable(
                  columns: _columns,
                  rowCount: 1,
                  height: 3,
                  sortColumnIndex: 0,
                  cellBuilder: _cell,
                ),
              )
              .findText('name▲'),
          hasLength(1),
        );
        expect(
          capture
              .capture(
                const DataTable(
                  columns: _columns,
                  rowCount: 1,
                  height: 3,
                  sortColumnIndex: 0,
                  sortAscending: false,
                  cellBuilder: _cell,
                ),
              )
              .findText('name▼'),
          hasLength(1),
        );
      } finally {
        capture.dispose();
      }
    });

    test('a sorted label too wide for its column keeps the arrow', () {
      final capture = BufferCapture(width: 24, height: 4);
      try {
        String headerOf(DataColumn column, {required bool ascending}) {
          final frame = capture.capture(
            SizedBox(
              width: 12,
              child: DataTable(
                columns: [
                  column,
                  const DataColumn(label: 'x'),
                ],
                rowCount: 1,
                height: 2,
                sortColumnIndex: 0,
                sortAscending: ascending,
                cellBuilder: (context, row, index) => Text(
                  index == 0 ? 'abcdefgh' : 'x',
                  maxLines: 1,
                  softWrap: false,
                ),
              ),
            ),
          );
          // The first column spans the first five cells.
          expect(frame.getRegion(0, 1, 5, 1), 'abcde');
          return frame.getRegion(0, 0, 5, 1);
        }

        // The arrow owns the column's last cell; the label ellipsizes in
        // the cells before it instead of swallowing the arrow.
        expect(
          headerOf(
            const DataColumn(label: 'bytes', width: 5),
            ascending: false,
          ),
          'b...▼',
        );
        expect(
          headerOf(
            const DataColumn(
              label: 'longlabel',
              width: 5,
              alignment: Alignment.centerRight,
            ),
            ascending: true,
          ),
          'l...▲',
        );
        // A label that fits keeps the arrow beside it.
        expect(
          headerOf(
            const DataColumn(
              label: 'qty',
              width: 5,
              alignment: Alignment.centerRight,
            ),
            ascending: true,
          ),
          ' qty▲',
        );
        expect(
          headerOf(const DataColumn(label: 'id', width: 5), ascending: true),
          'id▲  ',
        );
      } finally {
        capture.dispose();
      }
    });

    test('a one-cell sorted column shows only its arrow', () {
      final capture = BufferCapture(width: 12, height: 3);
      try {
        final frame = capture.capture(
          SizedBox(
            width: 12,
            child: DataTable(
              columns: const [
                DataColumn(label: 'name', width: 1),
                DataColumn(label: 'rest'),
              ],
              rowCount: 1,
              height: 2,
              sortColumnIndex: 0,
              cellBuilder: (context, row, index) => const Text('z'),
            ),
          ),
        );
        expect(frame.getChar(0, 0), '▲');
        expect(frame.getChar(1, 0), ' ', reason: 'the column spacing stays');
        expect(frame.getRegion(2, 0, 4, 1), 'rest');
      } finally {
        capture.dispose();
      }
    });

    test(
      'clicking a sortable header asks for ascending, then reverses',
      () async {
        final requests = <String>[];
        var ascending = true;
        Widget build() => DataTable(
          columns: _columns,
          rowCount: 3,
          height: 5,
          sortColumnIndex: 0,
          sortAscending: ascending,
          cellBuilder: _cell,
          onSort: (column, next) {
            requests.add('$column:$next');
            ascending = next;
          },
        );

        var driver = KeyDriver(build(), paintFrames: true);
        await driver.ready();
        await driver.sendMouse(
          MouseEvent(
            type: MouseEventType.down,
            button: MouseButton.left,
            x: 1,
            y: 0,
          ),
        );
        driver.dispose();

        driver = KeyDriver(build(), paintFrames: true);
        await driver.ready();
        await driver.sendMouse(
          MouseEvent(
            type: MouseEventType.down,
            button: MouseButton.left,
            x: 1,
            y: 0,
          ),
        );
        driver.dispose();

        expect(requests, ['0:false', '0:true']);
      },
    );

    test('the whole header column is clickable, not just its label', () async {
      final requests = <int>[];
      final driver = KeyDriver(
        DataTable(
          columns: _columns,
          rowCount: 3,
          height: 5,
          cellBuilder: _cell,
          onSort: (column, ascending) => requests.add(column),
        ),
        paintFrames: true,
      );
      await driver.ready();

      // Past the end of the 'name' glyphs but still inside its flex column.
      await driver.sendMouse(
        MouseEvent(
          type: MouseEventType.down,
          button: MouseButton.left,
          x: 12,
          y: 0,
        ),
      );
      expect(requests, [0]);
      driver.dispose();
    });

    test('clicking a header that is not sortable reports nothing', () async {
      final requests = <String>[];
      final driver = KeyDriver(
        DataTable(
          columns: _columns,
          rowCount: 3,
          height: 5,
          cellBuilder: _cell,
          onSort: (column, ascending) => requests.add('$column'),
        ),
        paintFrames: true,
      );
      await driver.ready();

      // The state column starts past the name and qty columns.
      await driver.sendMouse(
        MouseEvent(
          type: MouseEventType.down,
          button: MouseButton.left,
          x: 70,
          y: 0,
        ),
      );
      expect(requests, isEmpty);
      driver.dispose();
    });
  });

  test('the header fill falls back to the theme surface variant', () {
    final capture = BufferCapture(width: 24, height: 4);
    try {
      final frame = capture.capture(
        Theme(
          data: ThemeData.dark.copyWith(surfaceVariant: Color.magenta),
          child: const DataTable(
            columns: _columns,
            rowCount: 1,
            height: 3,
            cellBuilder: _cell,
          ),
        ),
      );
      expect(frame, BufferMatchers.hasBackgroundAt(0, 0, Color.magenta));
    } finally {
      capture.dispose();
    }
  });
}

/// A table whose confirmed row is removed from the caller's data.
class _RemovingTable extends StatefulWidget {
  const _RemovingTable({required this.rows, super.key});

  final List<String> rows;

  @override
  State<_RemovingTable> createState() => _RemovingTableState();
}

class _RemovingTableState extends State<_RemovingTable> {
  @override
  Widget build(BuildContext context) => DataTable(
    columns: const [DataColumn(label: 'row')],
    rowCount: widget.rows.length,
    height: 5,
    selectedIndex: 0,
    cellBuilder: (context, row, column) => Text(widget.rows[row]),
    onSelect: (row) => setState(() => widget.rows.removeAt(row)),
  );
}
