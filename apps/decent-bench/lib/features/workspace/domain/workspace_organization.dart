import 'dart:convert';

/// One tab captured in a session or template.
///
/// Absolute paths and export destinations are deliberately not captured so a
/// portable snapshot stays machine-independent. See ADR-0086.
class TabSnapshot {
  const TabSnapshot({
    required this.title,
    required this.sql,
    this.parameterJson = '',
  });

  final String title;
  final String sql;
  final String parameterJson;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'title': title,
      'sql': sql,
      'parameter_json': parameterJson,
    };
  }

  factory TabSnapshot.fromJson(Map<String, Object?> map) {
    return TabSnapshot(
      title: map['title'] as String? ?? 'Query',
      sql: map['sql'] as String? ?? '',
      parameterJson: map['parameter_json'] as String? ?? '',
    );
  }
}

/// A named set of tabs; `isTemplate` marks a reusable starting point.
class TabSession {
  const TabSession({
    required this.id,
    required this.name,
    required this.tabs,
    required this.createdAt,
    required this.updatedAt,
    this.isTemplate = false,
  });

  final String id;
  final String name;
  final List<TabSnapshot> tabs;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool isTemplate;

  TabSession copyWith({
    String? id,
    String? name,
    List<TabSnapshot>? tabs,
    DateTime? createdAt,
    DateTime? updatedAt,
    bool? isTemplate,
  }) {
    return TabSession(
      id: id ?? this.id,
      name: name ?? this.name,
      tabs: tabs ?? this.tabs,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isTemplate: isTemplate ?? this.isTemplate,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'name': name,
      'is_template': isTemplate,
      'created_at': createdAt.toUtc().toIso8601String(),
      'updated_at': updatedAt.toUtc().toIso8601String(),
      'tabs': <Map<String, Object?>>[for (final tab in tabs) tab.toJson()],
    };
  }

  factory TabSession.fromJson(Map<String, Object?> map) {
    return TabSession(
      id: map['id'] as String? ?? '',
      name: map['name'] as String? ?? '',
      isTemplate: map['is_template'] as bool? ?? false,
      createdAt:
          DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      updatedAt:
          DateTime.tryParse(map['updated_at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      tabs: ((map['tabs'] as List?) ?? const <Object?>[])
          .cast<Map<Object?, Object?>>()
          .map(
            (tab) => TabSnapshot.fromJson(
              tab.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .toList(growable: false),
    );
  }
}

enum WorkspaceBookmarkKind { query, table }

/// A durable pointer to a query or table, with a user note.
class WorkspaceBookmark {
  const WorkspaceBookmark({
    required this.id,
    required this.name,
    required this.kind,
    required this.target,
    required this.note,
    required this.createdAt,
  });

  final String id;
  final String name;
  final WorkspaceBookmarkKind kind;

  /// Query SQL or table name.
  final String target;
  final String note;
  final DateTime createdAt;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'name': name,
      'kind': kind.name,
      'target': target,
      'note': note,
      'created_at': createdAt.toUtc().toIso8601String(),
    };
  }

  factory WorkspaceBookmark.fromJson(Map<String, Object?> map) {
    final kindName = map['kind'] as String? ?? 'query';
    return WorkspaceBookmark(
      id: map['id'] as String? ?? '',
      name: map['name'] as String? ?? '',
      kind: WorkspaceBookmarkKind.values.firstWhere(
        (kind) => kind.name == kindName,
        orElse: () => WorkspaceBookmarkKind.query,
      ),
      target: map['target'] as String? ?? '',
      note: map['note'] as String? ?? '',
      createdAt:
          DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

/// A named group of saved-query ids (the query library owns the queries).
class QueryCollection {
  const QueryCollection({
    required this.id,
    required this.name,
    required this.queryIds,
    required this.createdAt,
  });

  final String id;
  final String name;
  final List<String> queryIds;
  final DateTime createdAt;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'name': name,
      'query_ids': queryIds,
      'created_at': createdAt.toUtc().toIso8601String(),
    };
  }

  factory QueryCollection.fromJson(Map<String, Object?> map) {
    return QueryCollection(
      id: map['id'] as String? ?? '',
      name: map['name'] as String? ?? '',
      queryIds: ((map['query_ids'] as List?) ?? const <Object?>[])
          .whereType<String>()
          .toList(growable: false),
      createdAt:
          DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

/// Per-workspace organization: sessions/templates, bookmarks, collections.
class WorkspaceOrganization {
  const WorkspaceOrganization({
    this.version = currentVersion,
    this.sessions = const <TabSession>[],
    this.bookmarks = const <WorkspaceBookmark>[],
    this.collections = const <QueryCollection>[],
  });

  static const int currentVersion = 1;
  static const String portableKind = 'decent-bench-portable-workspace';
  static const int maxSessions = 100;
  static const int maxBookmarks = 500;
  static const int maxCollections = 100;

  static const WorkspaceOrganization empty = WorkspaceOrganization();

  final int version;
  final List<TabSession> sessions;
  final List<WorkspaceBookmark> bookmarks;
  final List<QueryCollection> collections;

  Iterable<TabSession> get templates =>
      sessions.where((session) => session.isTemplate);

  Iterable<TabSession> get normalSessions =>
      sessions.where((session) => !session.isTemplate);

  TabSession? sessionById(String id) {
    for (final session in sessions) {
      if (session.id == id) {
        return session;
      }
    }
    return null;
  }

  WorkspaceOrganization upsertSession(TabSession session) {
    final next = <TabSession>[
      for (final existing in sessions)
        if (existing.id != session.id) existing,
      session,
    ];
    return copyWith(sessions: _trim(next, maxSessions));
  }

  WorkspaceOrganization removeSession(String id) {
    return copyWith(
      sessions: sessions
          .where((session) => session.id != id)
          .toList(growable: false),
    );
  }

  WorkspaceOrganization upsertBookmark(WorkspaceBookmark bookmark) {
    final next = <WorkspaceBookmark>[
      for (final existing in bookmarks)
        if (existing.id != bookmark.id) existing,
      bookmark,
    ];
    return copyWith(bookmarks: _trim(next, maxBookmarks));
  }

  WorkspaceOrganization removeBookmark(String id) {
    return copyWith(
      bookmarks: bookmarks
          .where((bookmark) => bookmark.id != id)
          .toList(growable: false),
    );
  }

  WorkspaceOrganization upsertCollection(QueryCollection collection) {
    final next = <QueryCollection>[
      for (final existing in collections)
        if (existing.id != collection.id) existing,
      collection,
    ];
    return copyWith(collections: _trim(next, maxCollections));
  }

  WorkspaceOrganization removeCollection(String id) {
    return copyWith(
      collections: collections
          .where((collection) => collection.id != id)
          .toList(growable: false),
    );
  }

  WorkspaceOrganization copyWith({
    List<TabSession>? sessions,
    List<WorkspaceBookmark>? bookmarks,
    List<QueryCollection>? collections,
  }) {
    return WorkspaceOrganization(
      version: version,
      sessions: sessions ?? this.sessions,
      bookmarks: bookmarks ?? this.bookmarks,
      collections: collections ?? this.collections,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'organization_version': version,
      'sessions': <Map<String, Object?>>[
        for (final session in sessions) session.toJson(),
      ],
      'bookmarks': <Map<String, Object?>>[
        for (final bookmark in bookmarks) bookmark.toJson(),
      ],
      'collections': <Map<String, Object?>>[
        for (final collection in collections) collection.toJson(),
      ],
    };
  }

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory WorkspaceOrganization.fromJson(Map<String, Object?> map) {
    final version = (map['organization_version'] as num?)?.toInt() ?? 1;
    if (version != currentVersion) {
      throw FormatException('Unsupported organization_version: $version.');
    }
    return WorkspaceOrganization(
      sessions: ((map['sessions'] as List?) ?? const <Object?>[])
          .cast<Map<Object?, Object?>>()
          .map(
            (session) => TabSession.fromJson(
              session.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .toList(growable: false),
      bookmarks: ((map['bookmarks'] as List?) ?? const <Object?>[])
          .cast<Map<Object?, Object?>>()
          .map(
            (bookmark) => WorkspaceBookmark.fromJson(
              bookmark.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .toList(growable: false),
      collections: ((map['collections'] as List?) ?? const <Object?>[])
          .cast<Map<Object?, Object?>>()
          .map(
            (collection) => QueryCollection.fromJson(
              collection.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .toList(growable: false),
    );
  }

  static WorkspaceOrganization decode(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Workspace organization must be an object.');
    }
    return WorkspaceOrganization.fromJson(decoded);
  }

  /// Portable snapshot with no machine-specific paths (sessions only carry
  /// SQL/parameters/titles).
  Map<String, Object?> toPortableSnapshot() {
    return <String, Object?>{
      'kind': portableKind,
      'portable_version': 1,
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'sessions': <Map<String, Object?>>[
        for (final session in sessions) session.toJson(),
      ],
      'bookmarks': <Map<String, Object?>>[
        for (final bookmark in bookmarks) bookmark.toJson(),
      ],
      'collections': <Map<String, Object?>>[
        for (final collection in collections) collection.toJson(),
      ],
    };
  }

  String encodePortableSnapshot() =>
      const JsonEncoder.withIndent('  ').convert(toPortableSnapshot());

  /// Imports a portable snapshot and merges duplicate ids by replacing them.
  static WorkspaceOrganization importPortableSnapshot(
    String source, {
    WorkspaceOrganization base = empty,
  }) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Portable snapshot must be an object.');
    }
    if (decoded['kind'] != portableKind) {
      throw const FormatException('Not a Decent Bench portable workspace.');
    }
    final imported = WorkspaceOrganization.fromJson(<String, Object?>{
      'organization_version': currentVersion,
      'sessions': decoded['sessions'],
      'bookmarks': decoded['bookmarks'],
      'collections': decoded['collections'],
    });
    var merged = base;
    for (final session in imported.sessions) {
      merged = merged.upsertSession(session);
    }
    for (final bookmark in imported.bookmarks) {
      merged = merged.upsertBookmark(bookmark);
    }
    for (final collection in imported.collections) {
      merged = merged.upsertCollection(collection);
    }
    return merged;
  }
}

List<T> _trim<T>(List<T> values, int cap) {
  if (values.length <= cap) {
    return values;
  }
  return values.sublist(values.length - cap);
}
