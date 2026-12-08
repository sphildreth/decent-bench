import 'schema_models.dart';

/// Supported output formats for generated schema documentation.
enum SchemaDocFormat { markdown, html }

/// Maximum number of characters emitted for a view definition before it is
/// truncated.
const int schemaDocumentationMaxDefinitionLength = 2000;

/// Rendering options for [generateSchemaDocumentation].
///
/// The defaults are intentionally conservative: no row data is emitted unless
/// the caller explicitly opts in with [includeSamples] and supplies rows
/// through the `samples` argument.
class SchemaDocumentationOptions {
  const SchemaDocumentationOptions({
    this.format = SchemaDocFormat.markdown,
    this.includeSamples = false,
    this.sampleRows = 3,
    this.title = 'Schema Documentation',
    this.includeIndexes = true,
    this.includeTriggers = true,
    this.includeConstraints = true,
  });

  final SchemaDocFormat format;
  final bool includeSamples;
  final int sampleRows;
  final String title;
  final bool includeIndexes;
  final bool includeTriggers;

  /// Controls the per-object Constraints section. Column PK/FK markers remain
  /// visible because they are part of the column catalog.
  final bool includeConstraints;

  /// Sample row limit with negative values treated as zero.
  int get effectiveSampleRows => sampleRows < 0 ? 0 : sampleRows;
}

/// Result of a documentation generation pass.
class SchemaDocumentationResult {
  const SchemaDocumentationResult({
    required this.content,
    required this.tableCount,
    required this.columnCount,
    required this.warnings,
  });

  final String content;

  /// Number of table objects documented. View columns are included in
  /// [columnCount] because views are documented in their own sections.
  final int tableCount;

  /// Number of columns documented across tables and views.
  final int columnCount;

  final List<String> warnings;
}

/// Builds a deterministic schema document from an already loaded snapshot.
///
/// This function never queries the database. Sample rows come only from
/// [samples], keyed by table or view name. Tables and views are sorted by name,
/// columns keep their schema (positional) order, and indexes, constraints, and
/// triggers use stable sort orders so repeated calls with the same input emit
/// identical output.
SchemaDocumentationResult generateSchemaDocumentation(
  SchemaSnapshot schema, {
  SchemaDocumentationOptions options = const SchemaDocumentationOptions(),
  Map<String, List<Map<String, Object?>>> samples = const {},
}) {
  final tables = _sortedObjects(schema.tables);
  final views = _sortedObjects(schema.views);
  final warnings = _collectWarnings(tables, views, options, samples);
  final content = switch (options.format) {
    SchemaDocFormat.markdown => _markdownDocument(
      schema: schema,
      options: options,
      samples: samples,
      tables: tables,
      views: views,
    ),
    SchemaDocFormat.html => _htmlDocument(
      schema: schema,
      options: options,
      samples: samples,
      tables: tables,
      views: views,
    ),
  };
  final columnCount = <SchemaObjectSummary>[
    ...tables,
    ...views,
  ].fold<int>(0, (total, object) => total + object.columns.length);
  return SchemaDocumentationResult(
    content: content,
    tableCount: tables.length,
    columnCount: columnCount,
    warnings: List<String>.unmodifiable(warnings),
  );
}

class _DocumentedObject {
  const _DocumentedObject({
    required this.object,
    required this.kindLabel,
    required this.anchor,
  });

  final SchemaObjectSummary object;
  final String kindLabel;
  final String anchor;
}

List<SchemaObjectSummary> _sortedObjects(List<SchemaObjectSummary> objects) {
  final sorted = List<SchemaObjectSummary>.of(objects);
  sorted.sort((left, right) {
    final byName = left.name.compareTo(right.name);
    if (byName != 0) {
      return byName;
    }
    return left.kind.index.compareTo(right.kind.index);
  });
  return sorted;
}

List<_DocumentedObject> _documentedObjects(
  List<SchemaObjectSummary> tables,
  List<SchemaObjectSummary> views,
) {
  final usedAnchors = <String>{};
  final entries = <_DocumentedObject>[];
  for (final object in tables) {
    entries.add(
      _DocumentedObject(
        object: object,
        kindLabel: 'Table',
        anchor: _uniqueAnchor(object.name, usedAnchors),
      ),
    );
  }
  for (final object in views) {
    entries.add(
      _DocumentedObject(
        object: object,
        kindLabel: 'View',
        anchor: _uniqueAnchor(object.name, usedAnchors),
      ),
    );
  }
  return entries;
}

List<String> _collectWarnings(
  List<SchemaObjectSummary> tables,
  List<SchemaObjectSummary> views,
  SchemaDocumentationOptions options,
  Map<String, List<Map<String, Object?>>> samples,
) {
  final warnings = <String>[];
  final objects = <SchemaObjectSummary>[...tables, ...views];
  for (final object in objects) {
    if (options.includeSamples) {
      final rows = samples[object.name];
      if (rows == null || rows.isEmpty) {
        warnings.add('No sample rows were provided for "${object.name}".');
      }
    }
    if (object.isView) {
      final definition = _viewDefinition(object);
      if (definition != null &&
          definition.length > schemaDocumentationMaxDefinitionLength) {
        warnings.add(
          'View "${object.name}" definition was truncated to '
          '$schemaDocumentationMaxDefinitionLength characters.',
        );
      }
    }
  }
  return warnings;
}

String _markdownDocument({
  required SchemaSnapshot schema,
  required SchemaDocumentationOptions options,
  required Map<String, List<Map<String, Object?>>> samples,
  required List<SchemaObjectSummary> tables,
  required List<SchemaObjectSummary> views,
}) {
  final entries = _documentedObjects(tables, views);
  final tableEntries = entries
      .where((entry) => entry.object.isTable)
      .toList(growable: false);
  final viewEntries = entries
      .where((entry) => entry.object.isView)
      .toList(growable: false);
  final buffer = StringBuffer()
    ..writeln('# ${_markdownLine(_title(options))}')
    ..writeln()
    ..writeln('## Table of Contents')
    ..writeln();
  if (entries.isEmpty) {
    buffer
      ..writeln('_No tables or views._')
      ..writeln();
  } else {
    if (tableEntries.isNotEmpty) {
      buffer.writeln('- Tables');
      for (final entry in tableEntries) {
        buffer.writeln(
          '  - [${_markdownLine(entry.object.name)}](#${entry.anchor})',
        );
      }
    }
    if (viewEntries.isNotEmpty) {
      buffer.writeln('- Views');
      for (final entry in viewEntries) {
        buffer.writeln(
          '  - [${_markdownLine(entry.object.name)}](#${entry.anchor})',
        );
      }
    }
    buffer.writeln();
  }
  if (tableEntries.isNotEmpty) {
    buffer
      ..writeln('## Tables')
      ..writeln();
    for (final entry in tableEntries) {
      _writeMarkdownObject(buffer, schema, options, samples, entry);
    }
  }
  if (viewEntries.isNotEmpty) {
    buffer
      ..writeln('## Views')
      ..writeln();
    for (final entry in viewEntries) {
      _writeMarkdownObject(buffer, schema, options, samples, entry);
    }
  }
  return buffer.toString();
}

void _writeMarkdownObject(
  StringBuffer buffer,
  SchemaSnapshot schema,
  SchemaDocumentationOptions options,
  Map<String, List<Map<String, Object?>>> samples,
  _DocumentedObject entry,
) {
  final object = entry.object;
  final kindFlags = <String>[
    entry.kindLabel,
    if (object.temporary) 'temporary',
  ];
  buffer
    ..writeln('### ${_markdownLine(object.name)}')
    ..writeln()
    ..writeln('_${kindFlags.join(', ')}_')
    ..writeln();
  _writeMarkdownColumns(buffer, object);
  if (object.isView) {
    _writeMarkdownDefinition(buffer, object);
  }
  if (options.includeIndexes) {
    _writeMarkdownIndexes(buffer, schema, object);
  }
  if (options.includeConstraints) {
    _writeMarkdownConstraints(buffer, object);
  }
  if (options.includeTriggers) {
    _writeMarkdownTriggers(buffer, schema, object);
  }
  if (options.includeSamples) {
    _writeMarkdownSamples(buffer, object, samples, options);
  }
}

void _writeMarkdownColumns(StringBuffer buffer, SchemaObjectSummary object) {
  buffer
    ..writeln('#### Columns')
    ..writeln();
  if (object.columns.isEmpty) {
    buffer
      ..writeln('_No columns._')
      ..writeln();
    return;
  }
  buffer
    ..writeln('| Name | Type | Nullability | Default | Generated | Key |')
    ..writeln('| --- | --- | --- | --- | --- | --- |');
  for (final column in object.columns) {
    buffer.writeln(
      '| ${_markdownCell(column.name)} '
      '| ${_markdownCell(column.type)} '
      '| ${column.notNull ? 'NOT NULL' : 'NULL'} '
      '| ${_markdownCell(_defaultValue(column))} '
      '| ${_markdownCell(_generatedValue(column))} '
      '| ${_markdownCell(_columnKey(column))} |',
    );
  }
  buffer.writeln();
}

void _writeMarkdownDefinition(StringBuffer buffer, SchemaObjectSummary object) {
  final definition = _viewDefinition(object);
  buffer
    ..writeln('#### Definition')
    ..writeln();
  if (definition == null) {
    buffer
      ..writeln('_No definition available._')
      ..writeln();
    return;
  }
  buffer
    ..writeln('```sql')
    ..writeln(_displayDefinition(definition))
    ..writeln('```')
    ..writeln();
}

void _writeMarkdownIndexes(
  StringBuffer buffer,
  SchemaSnapshot schema,
  SchemaObjectSummary object,
) {
  final indexes = _sortedIndexes(schema.indexesForObject(object.name));
  buffer
    ..writeln('#### Indexes')
    ..writeln();
  if (indexes.isEmpty) {
    buffer
      ..writeln('_No indexes._')
      ..writeln();
    return;
  }
  for (final index in indexes) {
    buffer.writeln('- ${_markdownLine(_indexLine(index))}');
  }
  buffer.writeln();
}

void _writeMarkdownConstraints(
  StringBuffer buffer,
  SchemaObjectSummary object,
) {
  final lines = _constraintLines(object);
  buffer
    ..writeln('#### Constraints')
    ..writeln();
  if (lines.isEmpty) {
    buffer
      ..writeln('_No constraints._')
      ..writeln();
    return;
  }
  for (final line in lines) {
    buffer.writeln('- ${_markdownLine(line)}');
  }
  buffer.writeln();
}

void _writeMarkdownTriggers(
  StringBuffer buffer,
  SchemaSnapshot schema,
  SchemaObjectSummary object,
) {
  final triggers = _sortedTriggers(schema.triggersForObject(object.name));
  buffer
    ..writeln('#### Triggers')
    ..writeln();
  if (triggers.isEmpty) {
    buffer
      ..writeln('_No triggers._')
      ..writeln();
    return;
  }
  for (final trigger in triggers) {
    buffer.writeln('- ${_markdownLine(_triggerLine(trigger))}');
  }
  buffer.writeln();
}

void _writeMarkdownSamples(
  StringBuffer buffer,
  SchemaObjectSummary object,
  Map<String, List<Map<String, Object?>>> samples,
  SchemaDocumentationOptions options,
) {
  final rows = samples[object.name];
  if (rows == null || rows.isEmpty || options.effectiveSampleRows == 0) {
    return;
  }
  final columns = _sampleColumns(object, rows);
  if (columns.isEmpty) {
    return;
  }
  buffer
    ..writeln('#### Sample rows')
    ..writeln()
    ..writeln('| ${columns.map(_markdownCell).join(' | ')} |')
    ..writeln('| ${columns.map((_) => '---').join(' | ')} |');
  for (final row in rows.take(options.effectiveSampleRows)) {
    buffer.writeln(
      '| ${columns.map((column) => _markdownCell(_sampleValue(row, column))).join(' | ')} |',
    );
  }
  buffer.writeln();
}

String _htmlDocument({
  required SchemaSnapshot schema,
  required SchemaDocumentationOptions options,
  required Map<String, List<Map<String, Object?>>> samples,
  required List<SchemaObjectSummary> tables,
  required List<SchemaObjectSummary> views,
}) {
  final entries = _documentedObjects(tables, views);
  final tableEntries = entries
      .where((entry) => entry.object.isTable)
      .toList(growable: false);
  final viewEntries = entries
      .where((entry) => entry.object.isView)
      .toList(growable: false);
  final title = _escapeHtml(_singleLine(_title(options)));
  final buffer = StringBuffer()
    ..writeln('<!DOCTYPE html>')
    ..writeln('<html lang="en">')
    ..writeln('<head>')
    ..writeln('<meta charset="utf-8">')
    ..writeln(
      '<meta name="viewport" content="width=device-width, initial-scale=1">',
    )
    ..writeln('<title>$title</title>')
    ..writeln('<style>')
    ..writeln(_htmlStyles)
    ..writeln('</style>')
    ..writeln('</head>')
    ..writeln('<body>')
    ..writeln('<header>')
    ..writeln('<h1>$title</h1>')
    ..writeln('</header>')
    ..writeln('<nav>')
    ..writeln('<h2>Table of Contents</h2>');
  if (entries.isEmpty) {
    buffer.writeln('<p class="muted">No tables or views.</p>');
  } else {
    buffer.writeln('<ul>');
    if (tableEntries.isNotEmpty) {
      buffer
        ..writeln('<li><a href="#tables">Tables</a>')
        ..writeln('<ul>');
      for (final entry in tableEntries) {
        buffer.writeln(
          '<li><a href="#${_escapeHtml(entry.anchor)}">'
          '${_escapeHtml(entry.object.name)}</a></li>',
        );
      }
      buffer
        ..writeln('</ul>')
        ..writeln('</li>');
    }
    if (viewEntries.isNotEmpty) {
      buffer
        ..writeln('<li><a href="#views">Views</a>')
        ..writeln('<ul>');
      for (final entry in viewEntries) {
        buffer.writeln(
          '<li><a href="#${_escapeHtml(entry.anchor)}">'
          '${_escapeHtml(entry.object.name)}</a></li>',
        );
      }
      buffer
        ..writeln('</ul>')
        ..writeln('</li>');
    }
    buffer.writeln('</ul>');
  }
  buffer
    ..writeln('</nav>')
    ..writeln('<main>');
  if (entries.isEmpty) {
    buffer.writeln('<p class="muted">No tables or views were found.</p>');
  } else {
    if (tableEntries.isNotEmpty) {
      buffer.writeln('<h2 id="tables">Tables</h2>');
      for (final entry in tableEntries) {
        _writeHtmlObject(buffer, schema, options, samples, entry);
      }
    }
    if (viewEntries.isNotEmpty) {
      buffer.writeln('<h2 id="views">Views</h2>');
      for (final entry in viewEntries) {
        _writeHtmlObject(buffer, schema, options, samples, entry);
      }
    }
  }
  buffer
    ..writeln('</main>')
    ..writeln('</body>')
    ..writeln('</html>');
  return buffer.toString();
}

void _writeHtmlObject(
  StringBuffer buffer,
  SchemaSnapshot schema,
  SchemaDocumentationOptions options,
  Map<String, List<Map<String, Object?>>> samples,
  _DocumentedObject entry,
) {
  final object = entry.object;
  final kindFlags = <String>[
    entry.kindLabel,
    if (object.temporary) 'temporary',
  ];
  buffer
    ..writeln('<section>')
    ..writeln(
      '<h3 id="${_escapeHtml(entry.anchor)}">'
      '${_escapeHtml(object.name)}</h3>',
    )
    ..writeln('<p class="kind">${_escapeHtml(kindFlags.join(', '))}</p>');
  _writeHtmlColumns(buffer, object);
  if (object.isView) {
    _writeHtmlDefinition(buffer, object);
  }
  if (options.includeIndexes) {
    _writeHtmlIndexes(buffer, schema, object);
  }
  if (options.includeConstraints) {
    _writeHtmlConstraints(buffer, object);
  }
  if (options.includeTriggers) {
    _writeHtmlTriggers(buffer, schema, object);
  }
  if (options.includeSamples) {
    _writeHtmlSamples(buffer, object, samples, options);
  }
  buffer.writeln('</section>');
}

void _writeHtmlColumns(StringBuffer buffer, SchemaObjectSummary object) {
  buffer.writeln('<h4>Columns</h4>');
  if (object.columns.isEmpty) {
    buffer.writeln('<p class="muted">No columns.</p>');
    return;
  }
  buffer
    ..writeln('<table>')
    ..writeln('<thead>')
    ..writeln(
      '<tr><th scope="col">Name</th><th scope="col">Type</th>'
      '<th scope="col">Nullability</th><th scope="col">Default</th>'
      '<th scope="col">Generated</th><th scope="col">Key</th></tr>',
    )
    ..writeln('</thead>')
    ..writeln('<tbody>');
  for (final column in object.columns) {
    buffer.writeln(
      '<tr><td>${_htmlCell(column.name)}</td>'
      '<td>${_htmlCell(column.type)}</td>'
      '<td>${column.notNull ? 'NOT NULL' : 'NULL'}</td>'
      '<td>${_htmlCell(_defaultValue(column))}</td>'
      '<td>${_htmlCell(_generatedValue(column))}</td>'
      '<td>${_htmlCell(_columnKey(column))}</td></tr>',
    );
  }
  buffer
    ..writeln('</tbody>')
    ..writeln('</table>');
}

void _writeHtmlDefinition(StringBuffer buffer, SchemaObjectSummary object) {
  final definition = _viewDefinition(object);
  buffer.writeln('<h4>Definition</h4>');
  if (definition == null) {
    buffer.writeln('<p class="muted">No definition available.</p>');
    return;
  }
  buffer.writeln(
    '<pre><code>${_escapeHtml(_displayDefinition(definition))}</code></pre>',
  );
}

void _writeHtmlIndexes(
  StringBuffer buffer,
  SchemaSnapshot schema,
  SchemaObjectSummary object,
) {
  final indexes = _sortedIndexes(schema.indexesForObject(object.name));
  buffer.writeln('<h4>Indexes</h4>');
  if (indexes.isEmpty) {
    buffer.writeln('<p class="muted">No indexes.</p>');
    return;
  }
  buffer.writeln('<ul>');
  for (final index in indexes) {
    buffer.writeln('<li>${_escapeHtml(_indexLine(index))}</li>');
  }
  buffer.writeln('</ul>');
}

void _writeHtmlConstraints(StringBuffer buffer, SchemaObjectSummary object) {
  final lines = _constraintLines(object);
  buffer.writeln('<h4>Constraints</h4>');
  if (lines.isEmpty) {
    buffer.writeln('<p class="muted">No constraints.</p>');
    return;
  }
  buffer.writeln('<ul>');
  for (final line in lines) {
    buffer.writeln('<li>${_escapeHtml(line)}</li>');
  }
  buffer.writeln('</ul>');
}

void _writeHtmlTriggers(
  StringBuffer buffer,
  SchemaSnapshot schema,
  SchemaObjectSummary object,
) {
  final triggers = _sortedTriggers(schema.triggersForObject(object.name));
  buffer.writeln('<h4>Triggers</h4>');
  if (triggers.isEmpty) {
    buffer.writeln('<p class="muted">No triggers.</p>');
    return;
  }
  buffer.writeln('<ul>');
  for (final trigger in triggers) {
    buffer.writeln('<li>${_escapeHtml(_triggerLine(trigger))}</li>');
  }
  buffer.writeln('</ul>');
}

void _writeHtmlSamples(
  StringBuffer buffer,
  SchemaObjectSummary object,
  Map<String, List<Map<String, Object?>>> samples,
  SchemaDocumentationOptions options,
) {
  final rows = samples[object.name];
  if (rows == null || rows.isEmpty || options.effectiveSampleRows == 0) {
    return;
  }
  final columns = _sampleColumns(object, rows);
  if (columns.isEmpty) {
    return;
  }
  buffer
    ..writeln('<h4>Sample rows</h4>')
    ..writeln('<table>')
    ..writeln('<thead>')
    ..writeln(
      '<tr>${columns.map((column) => '<th scope="col">${_htmlCell(column)}</th>').join()}</tr>',
    )
    ..writeln('</thead>')
    ..writeln('<tbody>');
  for (final row in rows.take(options.effectiveSampleRows)) {
    buffer.writeln(
      '<tr>${columns.map((column) => '<td>${_htmlCell(_sampleValue(row, column))}</td>').join()}</tr>',
    );
  }
  buffer
    ..writeln('</tbody>')
    ..writeln('</table>');
}

String _title(SchemaDocumentationOptions options) {
  final title = options.title.trim();
  return title.isEmpty ? 'Schema Documentation' : title;
}

String _defaultValue(SchemaColumn column) {
  return column.hasDefault ? column.defaultExpr! : '-';
}

String _generatedValue(SchemaColumn column) {
  if (!column.isGenerated) {
    return '-';
  }
  return column.generatedStored
      ? '${column.generatedExpr} (stored)'
      : column.generatedExpr!;
}

String _columnKey(SchemaColumn column) {
  final parts = <String>[
    if (column.primaryKey) 'PK',
    if (column.hasForeignKey) 'FK -> ${column.refTable}(${column.refColumn})',
    if (column.unique && !column.primaryKey) 'UNIQUE',
    if (column.autoIncrement) 'AUTOINCREMENT',
  ];
  return parts.isEmpty ? '-' : parts.join(', ');
}

String? _viewDefinition(SchemaObjectSummary object) {
  final sqlText = object.sqlText?.trim();
  if (sqlText != null && sqlText.isNotEmpty) {
    return sqlText;
  }
  final ddl = object.ddl?.trim();
  if (ddl != null && ddl.isNotEmpty) {
    return ddl;
  }
  return null;
}

String _displayDefinition(String definition) {
  if (definition.length <= schemaDocumentationMaxDefinitionLength) {
    return definition;
  }
  return '${definition.substring(0, schemaDocumentationMaxDefinitionLength)}...';
}

List<IndexSummary> _sortedIndexes(List<IndexSummary> indexes) {
  final sorted = List<IndexSummary>.of(indexes);
  sorted.sort((left, right) {
    var result = left.name.compareTo(right.name);
    if (result != 0) {
      return result;
    }
    result = left.columns.join(',').compareTo(right.columns.join(','));
    if (result != 0) {
      return result;
    }
    result = left.kind.compareTo(right.kind);
    if (result != 0) {
      return result;
    }
    return left.unique == right.unique ? 0 : (left.unique ? -1 : 1);
  });
  return sorted;
}

String _indexLine(IndexSummary index) {
  final details = <String>[
    if (index.unique) 'unique',
    if (index.kind.trim().isNotEmpty) index.kind.trim(),
    if (index.temporary) 'temporary',
  ];
  final columns = index.columns.isEmpty
      ? '(no columns)'
      : index.columns.join(', ');
  final buffer = StringBuffer()..write(_singleLine(index.name));
  if (details.isNotEmpty) {
    buffer
      ..write(': ')
      ..write(details.join(', '));
  } else {
    buffer.write(':');
  }
  buffer.write(' on $columns');
  if (index.includeColumns.isNotEmpty) {
    buffer.write(' include (${index.includeColumns.join(', ')})');
  }
  final predicate = index.predicateSql?.trim();
  if (predicate != null && predicate.isNotEmpty) {
    buffer.write(' where ${_singleLine(predicate)}');
  }
  return buffer.toString();
}

List<String> _constraintLines(SchemaObjectSummary object) {
  final lines = <String>[];
  final primaryKeyColumns = object.primaryKeyColumns.isNotEmpty
      ? List<String>.of(object.primaryKeyColumns)
      : <String>[
          for (final column in object.columns)
            if (column.primaryKey) column.name,
        ];
  if (primaryKeyColumns.isNotEmpty) {
    lines.add('PRIMARY KEY (${primaryKeyColumns.join(', ')})');
  }
  for (final column in object.columns) {
    if (column.unique && !column.primaryKey) {
      lines.add('UNIQUE (${column.name})');
    }
  }
  final checks = List<SchemaCheckConstraint>.of(object.checks)
    ..sort((left, right) {
      final byName = left.name.compareTo(right.name);
      if (byName != 0) {
        return byName;
      }
      return left.exprSql.compareTo(right.exprSql);
    });
  for (final check in checks) {
    lines.add(check.summary);
  }
  final foreignKeys = List<SchemaForeignKey>.of(object.foreignKeys)
    ..sort(_compareForeignKeys);
  for (final foreignKey in foreignKeys) {
    lines.add(foreignKey.summary);
  }
  if (foreignKeys.isEmpty) {
    for (final column in object.columns) {
      if (!column.hasForeignKey) {
        continue;
      }
      final actions = <String>[
        if (column.refOnDelete != null && column.refOnDelete!.isNotEmpty)
          'ON DELETE ${column.refOnDelete}',
        if (column.refOnUpdate != null && column.refOnUpdate!.isNotEmpty)
          'ON UPDATE ${column.refOnUpdate}',
      ].join(' ');
      lines.add(
        'FK (${column.name}) REFERENCES '
        '${column.refTable}(${column.refColumn})'
        '${actions.isEmpty ? '' : ' $actions'}',
      );
    }
  }
  return lines;
}

int _compareForeignKeys(SchemaForeignKey left, SchemaForeignKey right) {
  var result = (left.name ?? '').compareTo(right.name ?? '');
  if (result != 0) {
    return result;
  }
  result = left.referencedTable.compareTo(right.referencedTable);
  if (result != 0) {
    return result;
  }
  result = left.columns.join(',').compareTo(right.columns.join(','));
  if (result != 0) {
    return result;
  }
  return left.referencedColumns
      .join(',')
      .compareTo(right.referencedColumns.join(','));
}

List<TriggerSummary> _sortedTriggers(List<TriggerSummary> triggers) {
  final sorted = List<TriggerSummary>.of(triggers);
  sorted.sort((left, right) {
    var result = left.name.compareTo(right.name);
    if (result != 0) {
      return result;
    }
    result = left.timing.compareTo(right.timing);
    if (result != 0) {
      return result;
    }
    return left.events.join(',').compareTo(right.events.join(','));
  });
  return sorted;
}

String _triggerLine(TriggerSummary trigger) {
  final header = <String>[
    if (trigger.timing.trim().isNotEmpty) trigger.timing.trim(),
    if (trigger.events.isNotEmpty) trigger.events.join(', '),
    if (trigger.forEachRow) 'FOR EACH ROW',
    if (trigger.temporary) 'TEMPORARY',
  ].join(' ');
  final action = _singleLine(trigger.actionSql.trim());
  final label = _singleLine(trigger.name);
  return action.isEmpty ? '$label: $header' : '$label: $header - $action';
}

List<String> _sampleColumns(
  SchemaObjectSummary object,
  List<Map<String, Object?>> rows,
) {
  final keys = <String>{};
  for (final row in rows) {
    keys.addAll(row.keys);
  }
  final columns = <String>[];
  for (final column in object.columns) {
    if (keys.remove(column.name)) {
      columns.add(column.name);
    }
  }
  final extras = keys.toList()..sort();
  return <String>[...columns, ...extras];
}

String _sampleValue(Map<String, Object?> row, String column) {
  return row.containsKey(column) ? _valueText(row[column]) : 'NULL';
}

String _valueText(Object? value) {
  if (value == null) {
    return 'NULL';
  }
  if (value is String) {
    return value;
  }
  if (value is bool) {
    return value ? 'true' : 'false';
  }
  return value.toString();
}

String _markdownLine(String value) => _singleLine(value);

String _markdownCell(String value) {
  final normalized = value.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  return normalized
      .replaceAll('\\', '\\\\')
      .replaceAll('\n', '<br>')
      .replaceAll('|', '\\|');
}

String _htmlCell(String value) {
  return _escapeHtml(value)
      .replaceAll('\r\n', '<br>')
      .replaceAll('\r', '<br>')
      .replaceAll('\n', '<br>');
}

String _singleLine(String value) {
  return value
      .replaceAll('\r\n', ' ')
      .replaceAll('\r', ' ')
      .replaceAll('\n', ' ');
}

String _escapeHtml(String value) {
  final buffer = StringBuffer();
  for (final rune in value.runes) {
    buffer.write(switch (rune) {
      38 => '&amp;',
      60 => '&lt;',
      62 => '&gt;',
      34 => '&quot;',
      39 => '&#39;',
      _ => String.fromCharCode(rune),
    });
  }
  return buffer.toString();
}

String _uniqueAnchor(String name, Set<String> usedAnchors) {
  final base = _slug(name);
  var candidate = base;
  var suffix = 2;
  while (!usedAnchors.add(candidate)) {
    candidate = '$base-$suffix';
    suffix++;
  }
  return candidate;
}

String _slug(String value) {
  final buffer = StringBuffer();
  for (final rune in value.toLowerCase().runes) {
    if (_isAnchorCharacter(rune)) {
      buffer.writeCharCode(rune);
    } else if (rune == 32 || rune == 9) {
      buffer.write('-');
    }
  }
  final slug = buffer.toString().replaceAll(RegExp(r'^-+|-+$'), '');
  return slug.isEmpty ? 'object' : slug;
}

bool _isAnchorCharacter(int rune) {
  return (rune >= 97 && rune <= 122) ||
      (rune >= 48 && rune <= 57) ||
      rune == 95 ||
      rune == 45;
}

const String _htmlStyles = '''
body { font-family: system-ui, -apple-system, "Segoe UI", sans-serif; line-height: 1.5; margin: 2rem auto; max-width: 72rem; padding: 0 1rem; color: #1f2937; }
h1 { margin-bottom: 0.25rem; }
h2 { border-bottom: 1px solid #d1d5db; padding-bottom: 0.25rem; margin-top: 2rem; }
h3 { margin-top: 2rem; }
h4 { margin-bottom: 0.5rem; }
nav ul { margin: 0; padding-left: 1.25rem; }
table { border-collapse: collapse; margin: 0.75rem 0 1.5rem; width: 100%; }
th, td { border: 1px solid #d1d5db; padding: 0.35rem 0.6rem; text-align: left; vertical-align: top; }
th { background: #f3f4f6; }
.kind { color: #4b5563; font-style: italic; margin: 0 0 1rem; }
.muted { color: #6b7280; font-style: italic; }
pre { background: #f3f4f6; border: 1px solid #d1d5db; padding: 0.75rem; overflow-x: auto; }
code { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; }
''';
