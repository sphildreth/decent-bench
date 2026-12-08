import 'query_result_models.dart';

/// Minimal read-only query surface needed by the table-data diff.
///
/// Declared separately so diff code and tests do not depend on the full
/// workspace gateway (lifecycle, imports, branches, exports).
abstract class DiffQueryGateway {
  Future<QueryResultPage> runQuery({
    required String sql,
    required List<Object?> params,
    required int pageSize,
    Duration? timeout,
  });

  Future<QueryResultPage> fetchNextPage({
    required String cursorId,
    required int pageSize,
    Duration? timeout,
  });

  Future<void> cancelQuery(String cursorId);
}
