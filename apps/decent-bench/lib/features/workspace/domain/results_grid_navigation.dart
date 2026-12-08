/// Keyboard navigation for the results grid.
enum ResultsGridKeyAction { up, down, left, right, home, end, pageUp, pageDown }

class ResultsGridPosition {
  const ResultsGridPosition({
    required this.displayRow,
    required this.columnIndex,
  });

  final int displayRow;
  final int columnIndex;

  ResultsGridPosition normalized({
    required int rowCount,
    required int columnCount,
  }) {
    if (rowCount <= 0 || columnCount <= 0) {
      return const ResultsGridPosition(displayRow: 0, columnIndex: 0);
    }
    return ResultsGridPosition(
      displayRow: displayRow.clamp(0, rowCount - 1),
      columnIndex: columnIndex.clamp(0, columnCount - 1),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ResultsGridPosition &&
        other.displayRow == displayRow &&
        other.columnIndex == columnIndex;
  }

  @override
  int get hashCode => Object.hash(displayRow, columnIndex);
}

/// Computes the next cell for a keyboard action.
///
/// Rows clamp at the edges (no wraparound) so Home/End and Page keys stay
/// predictable; columns clamp as well, matching a spreadsheet-like grid.
ResultsGridPosition nextResultsGridPosition({
  required ResultsGridPosition current,
  required ResultsGridKeyAction action,
  required int rowCount,
  required int columnCount,
  int pageSize = 10,
}) {
  if (rowCount <= 0 || columnCount <= 0) {
    return const ResultsGridPosition(displayRow: 0, columnIndex: 0);
  }
  var row = current.displayRow;
  var column = current.columnIndex;
  switch (action) {
    case ResultsGridKeyAction.up:
      row -= 1;
    case ResultsGridKeyAction.down:
      row += 1;
    case ResultsGridKeyAction.left:
      column -= 1;
    case ResultsGridKeyAction.right:
      column += 1;
    case ResultsGridKeyAction.home:
      column = 0;
    case ResultsGridKeyAction.end:
      column = columnCount - 1;
    case ResultsGridKeyAction.pageUp:
      row -= pageSize;
    case ResultsGridKeyAction.pageDown:
      row += pageSize;
  }
  return ResultsGridPosition(
    displayRow: row.clamp(0, rowCount - 1),
    columnIndex: column.clamp(0, columnCount - 1),
  );
}
