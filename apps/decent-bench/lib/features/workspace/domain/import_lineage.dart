import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../../import/domain/import_models.dart';
import '../../import/domain/recipe_models.dart';
import 'provenance_models.dart';

/// Width of every lineage node, in logical pixels.
const double kLineageNodeWidth = 220;

/// Height of every lineage node, in logical pixels.
const double kLineageNodeHeight = 100;

/// Padding around the laid-out graph.
const double kLineageCanvasPadding = 24;

/// Horizontal gap between two lineage layers.
const double kLineageLayerGap = 64;

/// Vertical gap between two stacked nodes.
const double kLineageNodeGap = 16;

/// Vertical gap between the bands of two imported tables.
const double kLineageTableGap = 28;

/// Which stage of an import a lineage node represents.
enum LineageNodeKind { source, format, transform, target }

/// One node in an import lineage graph.
class LineageNode {
  const LineageNode({
    required this.id,
    required this.kind,
    required this.label,
    required this.detail,
    this.tableName,
    this.rowCount,
  });

  final String id;
  final LineageNodeKind kind;
  final String label;
  final String detail;

  /// Target table name for [LineageNodeKind.target] nodes.
  final String? tableName;

  /// Rows written to the target, when a provenance record reported them.
  final int? rowCount;

  bool get hasRowCount => rowCount != null;
}

/// A directed connection between two lineage nodes.
class LineageEdge {
  const LineageEdge({
    required this.fromId,
    required this.toId,
    required this.label,
  });

  final String fromId;
  final String toId;
  final String label;
}

/// The position and size of one [LineageNode] on the lineage canvas.
class LineageNodeLayout {
  const LineageNodeLayout({
    required this.node,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final LineageNode node;
  final double x;
  final double y;
  final double width;
  final double height;

  double get right => x + width;
  double get bottom => y + height;
  double get centerX => x + width / 2;
  double get centerY => y + height / 2;

  /// Whether this node's bounds intersect [other]'s bounds.
  ///
  /// Touching edges do not count as overlap.
  bool overlaps(LineageNodeLayout other) {
    return x < other.right &&
        other.x < right &&
        y < other.bottom &&
        other.y < bottom;
  }
}

/// A deterministic, immutable import lineage graph with computed layout.
///
/// The graph is pure: [buildImportLineageGraph] only reads the recipe and the
/// recorded provenance. It never inspects, imports, or executes the source.
class LineageGraph {
  const LineageGraph({
    required this.nodes,
    required this.edges,
    required this.layouts,
    required this.width,
    required this.height,
  }) : assert(
         layouts.length == nodes.length,
         'Every lineage node needs exactly one layout.',
       );

  final List<LineageNode> nodes;
  final List<LineageEdge> edges;
  final List<LineageNodeLayout> layouts;
  final double width;
  final double height;

  bool get isEmpty => nodes.isEmpty;

  LineageNode? nodeById(String id) {
    for (final node in nodes) {
      if (node.id == id) {
        return node;
      }
    }
    return null;
  }

  LineageNodeLayout? layoutFor(String id) {
    for (final layout in layouts) {
      if (layout.node.id == id) {
        return layout;
      }
    }
    return null;
  }

  Iterable<LineageNode> nodesOfKind(LineageNodeKind kind) {
    return nodes.where((node) => node.kind == kind);
  }

  Iterable<LineageNodeLayout> layoutsOfKind(LineageNodeKind kind) {
    return layouts.where((layout) => layout.node.kind == kind);
  }

  /// Whether any pair of node layouts intersects.
  bool get hasOverlappingLayouts {
    for (var left = 0; left < layouts.length; left++) {
      for (var right = left + 1; right < layouts.length; right++) {
        if (layouts[left].overlaps(layouts[right])) {
          return true;
        }
      }
    }
    return false;
  }
}

/// Builds the read-only lineage graph for one recorded import [recipe].
///
/// The flow is `source -> format -> transforms -> target`, with one transform
/// chain and one target per selected table. Target row counts come from
/// [provenance] when it recorded a matching table; otherwise they are omitted
/// rather than guessed from the source preview.
LineageGraph buildImportLineageGraph({
  required ImportRecipe recipe,
  ProvenanceRecord? provenance,
}) {
  final nodes = <LineageNode>[];
  final edges = <LineageEdge>[];
  final bands = <_TableBand>[];

  final formatLabel = importFormatLabelForKey(recipe.formatKey);
  final recordedFormat = provenance?.formatLabel?.trim();
  final formatNodeLabel = recordedFormat == null || recordedFormat.isEmpty
      ? formatLabel
      : recordedFormat;

  const sourceId = 'source';
  const formatId = 'format';
  nodes
    ..add(
      LineageNode(
        id: sourceId,
        kind: LineageNodeKind.source,
        label: _sourceBasename(recipe.sourcePath),
        detail: formatLabel,
      ),
    )
    ..add(
      LineageNode(
        id: formatId,
        kind: LineageNodeKind.format,
        label: formatNodeLabel,
        detail: recipe.formatKey.name,
      ),
    );
  edges.add(
    const LineageEdge(fromId: sourceId, toId: formatId, label: 'parse'),
  );

  final selectedTables = recipe.tables
      .where((table) => table.selected)
      .toList(growable: false);
  for (var index = 0; index < selectedTables.length; index++) {
    final table = selectedTables[index];
    final stages = _transformStages(table, index);
    final target = _targetNode(table, index, provenance);
    nodes
      ..addAll(stages.map((stage) => stage.node))
      ..add(target);
    bands.add(_TableBand(stages: stages, target: target));

    var previousId = formatId;
    for (final stage in stages) {
      edges.add(
        LineageEdge(
          fromId: previousId,
          toId: stage.node.id,
          label: stage.edgeLabel,
        ),
      );
      previousId = stage.node.id;
    }
    edges.add(LineageEdge(fromId: previousId, toId: target.id, label: 'load'));
  }

  return _layoutGraph(nodes: nodes, edges: edges, bands: bands);
}

/// Human-readable label for an import [key].
///
/// Kept in the domain layer so [buildImportLineageGraph] does not depend on the
/// import module registry (or Flutter) and stays deterministic in tests.
String importFormatLabelForKey(ImportFormatKey key) {
  return switch (key) {
    ImportFormatKey.decentDb => 'DecentDB',
    ImportFormatKey.csv => 'CSV',
    ImportFormatKey.tsv => 'TSV',
    ImportFormatKey.genericDelimited => 'Generic Delimited Text',
    ImportFormatKey.fixedWidth => 'Fixed-width Text',
    ImportFormatKey.xlsx => 'Excel (.xlsx)',
    ImportFormatKey.xls => 'Excel (.xls)',
    ImportFormatKey.ods => 'OpenDocument Spreadsheet',
    ImportFormatKey.json => 'JSON',
    ImportFormatKey.ndjson => 'NDJSON / JSONL',
    ImportFormatKey.xml => 'XML',
    ImportFormatKey.spreadsheetMl => 'SpreadsheetML / Excel XML Spreadsheet',
    ImportFormatKey.yaml => 'YAML',
    ImportFormatKey.toml => 'TOML',
    ImportFormatKey.htmlTable => 'HTML Tables',
    ImportFormatKey.markdownTable => 'Markdown Tables',
    ImportFormatKey.sqlite => 'SQLite',
    ImportFormatKey.duckdb => 'DuckDB',
    ImportFormatKey.access => 'Microsoft Access',
    ImportFormatKey.dbf => 'DBF / FoxPro',
    ImportFormatKey.msSqlBak => 'MS SQL Server Backup',
    ImportFormatKey.sqlDump => 'SQL Dump',
    ImportFormatKey.postgresPlainDump => 'PostgreSQL Plain SQL Dump',
    ImportFormatKey.parquet => 'Parquet',
    ImportFormatKey.zipArchive => 'ZIP Wrapper',
    ImportFormatKey.gzipArchive => 'GZip Wrapper',
    ImportFormatKey.bzip2Archive => 'BZip2 / Tar+BZip2 Wrapper',
    ImportFormatKey.xzArchive => 'XZ Wrapper',
    ImportFormatKey.jsonLogStream => 'JSON Log Stream',
    ImportFormatKey.delimitedLog => 'Delimited Log File',
    ImportFormatKey.har => 'HAR',
    ImportFormatKey.clipboardTable => 'Clipboard Table',
    ImportFormatKey.pdfTables => 'PDF Tables',
    ImportFormatKey.unknown => 'Unknown',
  };
}

class _TransformStage {
  const _TransformStage({required this.node, required this.edgeLabel});

  final LineageNode node;
  final String edgeLabel;
}

class _TableBand {
  const _TableBand({required this.stages, required this.target});

  final List<_TransformStage> stages;
  final LineageNode target;
}

List<_TransformStage> _transformStages(ImportTableDraft table, int index) {
  final plan = table.transformPlan;
  final stages = <_TransformStage>[];

  if (plan.rowFilters.isNotEmpty) {
    stages.add(
      _TransformStage(
        node: LineageNode(
          id: 'table-$index-filters',
          kind: LineageNodeKind.transform,
          label: 'Row filters',
          detail: _withColumns(
            _countLabel(plan.rowFilters.length, 'row filter'),
            plan.rowFilters.map((filter) => filter.columnName),
          ),
        ),
        edgeLabel: 'filter',
      ),
    );
  }
  if (plan.defaultValues.isNotEmpty) {
    stages.add(
      _TransformStage(
        node: LineageNode(
          id: 'table-$index-defaults',
          kind: LineageNodeKind.transform,
          label: 'Default values',
          detail: _withColumns(
            _countLabel(plan.defaultValues.length, 'default'),
            plan.defaultValues.map((transform) => transform.columnName),
          ),
        ),
        edgeLabel: 'defaults',
      ),
    );
  }
  if (plan.computedColumns.isNotEmpty) {
    stages.add(
      _TransformStage(
        node: LineageNode(
          id: 'table-$index-computed',
          kind: LineageNodeKind.transform,
          label: 'Computed columns',
          detail: _withColumns(
            _countLabel(plan.computedColumns.length, 'expression'),
            plan.computedColumns.map((transform) => transform.columnName),
          ),
        ),
        edgeLabel: 'compute',
      ),
    );
  }
  final deduplication = plan.deduplication;
  if (deduplication != null) {
    stages.add(
      _TransformStage(
        node: LineageNode(
          id: 'table-$index-dedupe',
          kind: LineageNodeKind.transform,
          label: 'Deduplication',
          detail: _withColumns(
            '${_countLabel(deduplication.keyColumns.length, 'key column')}'
            ' • keep ${deduplication.keep.name}',
            deduplication.keyColumns,
          ),
        ),
        edgeLabel: 'dedupe',
      ),
    );
  }
  final masking = plan.maskingRuleSet;
  if (masking != null && masking.rules.isNotEmpty) {
    final kinds = <String>{for (final rule in masking.rules) rule.kind.name}
        .join(', ');
    stages.add(
      _TransformStage(
        node: LineageNode(
          id: 'table-$index-masking',
          kind: LineageNodeKind.transform,
          label: 'Masking',
          detail: _withColumns(
            '${_countLabel(masking.rules.length, 'mask rule')} • $kinds',
            masking.rules.map((rule) => rule.column),
          ),
        ),
        edgeLabel: 'mask',
      ),
    );
  }
  return stages;
}

LineageNode _targetNode(
  ImportTableDraft table,
  int index,
  ProvenanceRecord? provenance,
) {
  final targetName = table.targetName.trim();
  final sourceName = table.sourceName.trim();
  final label = targetName.isEmpty
      ? (sourceName.isEmpty ? 'Table ${index + 1}' : sourceName)
      : targetName;
  final from = sourceName.isEmpty || sourceName == label
      ? ''
      : ' • from $sourceName';
  final columns = _countLabel(table.columns.length, 'column');
  return LineageNode(
    id: 'table-$index-target',
    kind: LineageNodeKind.target,
    label: label,
    detail: '$columns$from',
    tableName: label,
    rowCount: _provenanceRowCount(table, provenance),
  );
}

int? _provenanceRowCount(ImportTableDraft table, ProvenanceRecord? provenance) {
  final records = provenance?.tables;
  if (records == null || records.isEmpty) {
    return null;
  }
  final wanted = <String>{
    for (final name in <String>[table.targetName, table.sourceName])
      if (_normalizeTableName(name).isNotEmpty) _normalizeTableName(name),
  };
  if (wanted.isEmpty) {
    return null;
  }
  for (final record in records) {
    if (record.rowCount != null &&
        wanted.contains(_normalizeTableName(record.name))) {
      return record.rowCount;
    }
  }
  return null;
}

String _normalizeTableName(String value) {
  var name = value.trim().toLowerCase();
  final dot = name.lastIndexOf('.');
  if (dot >= 0 && dot < name.length - 1) {
    name = name.substring(dot + 1);
  }
  return name.replaceAll(RegExp(r'["\[\]]'), '');
}

String _sourceBasename(String path) {
  final trimmed = path.trim();
  if (trimmed.isEmpty) {
    return 'Unknown source';
  }
  final name = p.basename(trimmed);
  return name.isEmpty ? trimmed : name;
}

String _countLabel(int count, String singular) {
  return '$count $singular${count == 1 ? '' : 's'}';
}

String _withColumns(String base, Iterable<String> columns) {
  final names = columns
      .map((column) => column.trim())
      .where((column) => column.isNotEmpty)
      .toList(growable: false);
  if (names.isEmpty) {
    return base;
  }
  const limit = 3;
  final shown = names.take(limit).join(', ');
  final more = names.length > limit ? ' +${names.length - limit} more' : '';
  return '$base • $shown$more';
}

/// Places the four layers at fixed x positions and stacks one vertical band
/// per table.
///
/// Wide imports (many tables) simply grow the canvas downward; the canvas is
/// scrollable, so every band stays clear of its neighbours and the result is
/// independent of map iteration order or wall-clock state.
LineageGraph _layoutGraph({
  required List<LineageNode> nodes,
  required List<LineageEdge> edges,
  required List<_TableBand> bands,
}) {
  final layoutsById = <String, LineageNodeLayout>{};

  var bandTop = kLineageCanvasPadding;
  var totalBandHeight = 0.0;
  for (final band in bands) {
    final count = band.stages.length;
    final bandHeight = count == 0
        ? kLineageNodeHeight
        : count * kLineageNodeHeight + (count - 1) * kLineageNodeGap;
    for (var stage = 0; stage < count; stage++) {
      final node = band.stages[stage].node;
      layoutsById[node.id] = LineageNodeLayout(
        node: node,
        x: _layerX(LineageNodeKind.transform),
        y: bandTop + stage * (kLineageNodeHeight + kLineageNodeGap),
        width: kLineageNodeWidth,
        height: kLineageNodeHeight,
      );
    }
    layoutsById[band.target.id] = LineageNodeLayout(
      node: band.target,
      x: _layerX(LineageNodeKind.target),
      y: bandTop + (bandHeight - kLineageNodeHeight) / 2,
      width: kLineageNodeWidth,
      height: kLineageNodeHeight,
    );
    totalBandHeight += bandHeight;
    bandTop += bandHeight + kLineageTableGap;
  }
  if (bands.length > 1) {
    totalBandHeight += (bands.length - 1) * kLineageTableGap;
  }

  final centeredY = bands.isEmpty
      ? kLineageCanvasPadding
      : kLineageCanvasPadding +
            math.max(0, (totalBandHeight - kLineageNodeHeight) / 2);
  for (final node in nodes) {
    if (node.kind == LineageNodeKind.source ||
        node.kind == LineageNodeKind.format) {
      layoutsById[node.id] = LineageNodeLayout(
        node: node,
        x: _layerX(node.kind),
        y: centeredY,
        width: kLineageNodeWidth,
        height: kLineageNodeHeight,
      );
    }
  }

  final layouts = <LineageNodeLayout>[
    for (final node in nodes) layoutsById[node.id]!,
  ];
  var right = 0.0;
  var bottom = 0.0;
  for (final layout in layouts) {
    right = math.max(right, layout.right);
    bottom = math.max(bottom, layout.bottom);
  }
  return LineageGraph(
    nodes: List<LineageNode>.unmodifiable(nodes),
    edges: List<LineageEdge>.unmodifiable(edges),
    layouts: List<LineageNodeLayout>.unmodifiable(layouts),
    width: layouts.isEmpty
        ? kLineageCanvasPadding * 2
        : right + kLineageCanvasPadding,
    height: layouts.isEmpty
        ? kLineageCanvasPadding * 2
        : bottom + kLineageCanvasPadding,
  );
}

double _layerX(LineageNodeKind kind) {
  final layer = switch (kind) {
    LineageNodeKind.source => 0,
    LineageNodeKind.format => 1,
    LineageNodeKind.transform => 2,
    LineageNodeKind.target => 3,
  };
  return kLineageCanvasPadding + layer * (kLineageNodeWidth + kLineageLayerGap);
}
