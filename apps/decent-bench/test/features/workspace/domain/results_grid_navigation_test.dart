import 'package:decent_bench/features/workspace/domain/results_grid_navigation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const origin = ResultsGridPosition(displayRow: 2, columnIndex: 2);

  ResultsGridPosition next(
    ResultsGridKeyAction action, {
    int rows = 10,
    int columns = 5,
  }) {
    return nextResultsGridPosition(
      current: origin,
      action: action,
      rowCount: rows,
      columnCount: columns,
    );
  }

  test('moves one cell with arrow keys', () {
    expect(
      next(ResultsGridKeyAction.up),
      const ResultsGridPosition(displayRow: 1, columnIndex: 2),
    );
    expect(
      next(ResultsGridKeyAction.down),
      const ResultsGridPosition(displayRow: 3, columnIndex: 2),
    );
    expect(
      next(ResultsGridKeyAction.left),
      const ResultsGridPosition(displayRow: 2, columnIndex: 1),
    );
    expect(
      next(ResultsGridKeyAction.right),
      const ResultsGridPosition(displayRow: 2, columnIndex: 3),
    );
  });

  test('clamps at row and column edges', () {
    const topLeft = ResultsGridPosition(displayRow: 0, columnIndex: 0);
    expect(
      nextResultsGridPosition(
        current: topLeft,
        action: ResultsGridKeyAction.up,
        rowCount: 10,
        columnCount: 5,
      ),
      topLeft,
    );
    expect(
      nextResultsGridPosition(
        current: topLeft,
        action: ResultsGridKeyAction.left,
        rowCount: 10,
        columnCount: 5,
      ),
      topLeft,
    );
    const bottomRight = ResultsGridPosition(displayRow: 9, columnIndex: 4);
    expect(
      nextResultsGridPosition(
        current: bottomRight,
        action: ResultsGridKeyAction.down,
        rowCount: 10,
        columnCount: 5,
      ),
      bottomRight,
    );
    expect(
      nextResultsGridPosition(
        current: bottomRight,
        action: ResultsGridKeyAction.right,
        rowCount: 10,
        columnCount: 5,
      ),
      bottomRight,
    );
  });

  test('Home and End move within the row', () {
    expect(
      next(ResultsGridKeyAction.home),
      const ResultsGridPosition(displayRow: 2, columnIndex: 0),
    );
    expect(
      next(ResultsGridKeyAction.end),
      const ResultsGridPosition(displayRow: 2, columnIndex: 4),
    );
  });

  test('Page keys move by the page size', () {
    expect(
      next(ResultsGridKeyAction.pageDown, rows: 50),
      const ResultsGridPosition(displayRow: 12, columnIndex: 2),
    );
    expect(
      next(ResultsGridKeyAction.pageUp, rows: 50),
      const ResultsGridPosition(displayRow: 0, columnIndex: 2),
    );
  });

  test('empty grids normalize to origin', () {
    expect(
      nextResultsGridPosition(
        current: origin,
        action: ResultsGridKeyAction.down,
        rowCount: 0,
        columnCount: 5,
      ),
      const ResultsGridPosition(displayRow: 0, columnIndex: 0),
    );
  });
}
