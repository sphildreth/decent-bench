import '../domain/database_search.dart';
import 'decentdb_bridge.dart';

/// Adapts the workspace query gateway to the search service's narrow boundary.
class BridgeDatabaseSearchGateway implements DatabaseSearchGateway {
  BridgeDatabaseSearchGateway(this._gateway);

  final QueryExecutionGateway _gateway;

  @override
  Future<List<Map<String, Object?>>> runSearchQuery({
    required String sql,
    required List<Object?> params,
    required int limit,
  }) async {
    final page = await _gateway.runQuery(
      sql: sql,
      params: params,
      pageSize: limit,
    );
    return page.rows;
  }
}
