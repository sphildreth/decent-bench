import 'dart:convert';
import 'dart:math' as math;

/// Current on-disk schema version for [QueryWorkflowLibrary].
const int queryWorkflowLibraryVersion = 1;

/// One recorded SQL step inside a [QueryWorkflow].
///
/// A step deliberately stores only the SQL text, the parameter JSON value, and
/// a human-readable title captured from the source query tab. It never stores
/// result rows, editor selections, credentials, or other editor state.
class QueryWorkflowStep {
  const QueryWorkflowStep({
    required this.id,
    required this.title,
    required this.sql,
    this.parameterJson = '',
  });

  final String id;
  final String title;
  final String sql;

  /// JSON array text matching the source tab's parameter positions.
  final String parameterJson;

  bool get hasSql => sql.trim().isNotEmpty;

  QueryWorkflowStep copyWith({
    String? id,
    String? title,
    String? sql,
    String? parameterJson,
  }) {
    return QueryWorkflowStep(
      id: id ?? this.id,
      title: title ?? this.title,
      sql: sql ?? this.sql,
      parameterJson: parameterJson ?? this.parameterJson,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'title': title,
      'sql': sql,
      'parameter_json': parameterJson,
    };
  }

  factory QueryWorkflowStep.fromJson(Map<String, Object?> map) {
    return QueryWorkflowStep(
      id: map['id'] as String? ?? '',
      title: map['title'] as String? ?? '',
      sql: map['sql'] as String? ?? '',
      parameterJson: map['parameter_json'] as String? ?? '',
    );
  }
}

/// A named, ordered sequence of SQL steps that can be replayed.
class QueryWorkflow {
  const QueryWorkflow({
    required this.id,
    required this.name,
    this.description = '',
    required this.steps,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String description;
  final List<QueryWorkflowStep> steps;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Returns human-readable validation problems, or an empty list when the
  /// workflow is safe to save and replay.
  List<String> validate() {
    final errors = <String>[];
    if (name.trim().isEmpty) {
      errors.add('Workflow name is required.');
    }
    if (steps.isEmpty) {
      errors.add('A workflow needs at least one step.');
    }
    for (var index = 0; index < steps.length; index++) {
      if (!steps[index].hasSql) {
        errors.add('Step ${index + 1} needs SQL.');
      }
    }
    return errors;
  }

  bool get isValid => validate().isEmpty;

  /// Throws a [FormatException] carrying [validate]'s messages.
  void validateOrThrow() {
    final errors = validate();
    if (errors.isNotEmpty) {
      throw FormatException(errors.join(' '));
    }
  }

  QueryWorkflow copyWith({
    String? id,
    String? name,
    String? description,
    List<QueryWorkflowStep>? steps,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return QueryWorkflow(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      steps: steps ?? this.steps,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'name': name,
      'description': description,
      'steps': <Map<String, Object?>>[for (final step in steps) step.toJson()],
      'created_at': createdAt.toUtc().toIso8601String(),
      'updated_at': updatedAt.toUtc().toIso8601String(),
    };
  }

  factory QueryWorkflow.fromJson(Map<String, Object?> map) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final created =
        DateTime.tryParse(map['created_at'] as String? ?? '') ?? epoch;
    return QueryWorkflow(
      id: map['id'] as String? ?? '',
      name: map['name'] as String? ?? '',
      description: map['description'] as String? ?? '',
      steps: ((map['steps'] as List?) ?? const <Object?>[])
          .cast<Map<Object?, Object?>>()
          .map((step) => QueryWorkflowStep.fromJson(_stringMap(step)))
          .toList(growable: false),
      createdAt: created,
      updatedAt:
          DateTime.tryParse(map['updated_at'] as String? ?? '') ?? created,
    );
  }
}

/// Versioned collection of recorded workflows.
class QueryWorkflowLibrary {
  const QueryWorkflowLibrary({
    this.libraryVersion = queryWorkflowLibraryVersion,
    this.workflows = const <QueryWorkflow>[],
  });

  final int libraryVersion;
  final List<QueryWorkflow> workflows;

  static const QueryWorkflowLibrary empty = QueryWorkflowLibrary();

  QueryWorkflow? byId(String id) {
    for (final workflow in workflows) {
      if (workflow.id == id) {
        return workflow;
      }
    }
    return null;
  }

  /// Replaces the workflow with the same id, or appends it, then keeps the
  /// collection sorted by name so the picker stays stable.
  QueryWorkflowLibrary upsert(QueryWorkflow workflow) {
    final updated = <QueryWorkflow>[];
    var replaced = false;
    for (final existing in workflows) {
      if (existing.id == workflow.id) {
        updated.add(workflow);
        replaced = true;
      } else {
        updated.add(existing);
      }
    }
    if (!replaced) {
      updated.add(workflow);
    }
    updated.sort(
      (left, right) =>
          left.name.toLowerCase().compareTo(right.name.toLowerCase()),
    );
    return QueryWorkflowLibrary(
      libraryVersion: libraryVersion,
      workflows: List<QueryWorkflow>.unmodifiable(updated),
    );
  }

  /// Alias for [upsert]; ids are the identity, so adding an existing id
  /// replaces it.
  QueryWorkflowLibrary add(QueryWorkflow workflow) => upsert(workflow);

  QueryWorkflowLibrary remove(String id) {
    return QueryWorkflowLibrary(
      libraryVersion: libraryVersion,
      workflows: List<QueryWorkflow>.unmodifiable(
        workflows.where((workflow) => workflow.id != id),
      ),
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'library_version': libraryVersion,
      'workflows': <Map<String, Object?>>[
        for (final workflow in workflows) workflow.toJson(),
      ],
    };
  }

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory QueryWorkflowLibrary.fromJson(Map<String, Object?> map) {
    final version = (map['library_version'] as num?)?.toInt() ?? 1;
    if (version != queryWorkflowLibraryVersion) {
      throw FormatException('Unsupported workflow library_version: $version.');
    }
    return QueryWorkflowLibrary(
      libraryVersion: version,
      workflows: List<QueryWorkflow>.unmodifiable(
        ((map['workflows'] as List?) ?? const <Object?>[])
            .cast<Map<Object?, Object?>>()
            .map((workflow) => QueryWorkflow.fromJson(_stringMap(workflow))),
      ),
    );
  }

  static QueryWorkflowLibrary decode(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Workflow library must be a JSON object.');
    }
    return QueryWorkflowLibrary.fromJson(decoded);
  }
}

/// Result of executing a single workflow step, returned by the injected
/// executor callback.
class WorkflowStepOutcome {
  const WorkflowStepOutcome({
    this.rowsAffected,
    this.message = '',
    this.failed = false,
  });

  const WorkflowStepOutcome.failure({this.message = '', this.rowsAffected})
    : failed = true;

  final int? rowsAffected;
  final String message;
  final bool failed;
}

enum WorkflowReplayPhase { pending, running, completed, failed, cancelled }

/// Immutable progress snapshot for one workflow step.
class WorkflowReplayProgress {
  const WorkflowReplayProgress({
    required this.stepIndex,
    required this.stepCount,
    required this.stepTitle,
    required this.phase,
    this.message = '',
    this.rowsAffected,
    this.elapsed = Duration.zero,
  });

  /// Zero-based position of the step in the workflow.
  final int stepIndex;
  final int stepCount;
  final String stepTitle;
  final WorkflowReplayPhase phase;
  final String message;
  final int? rowsAffected;
  final Duration elapsed;

  bool get isTerminal =>
      phase == WorkflowReplayPhase.completed ||
      phase == WorkflowReplayPhase.failed ||
      phase == WorkflowReplayPhase.cancelled;

  WorkflowReplayProgress copyWith({
    int? stepIndex,
    int? stepCount,
    String? stepTitle,
    WorkflowReplayPhase? phase,
    String? message,
    int? rowsAffected,
    Duration? elapsed,
  }) {
    return WorkflowReplayProgress(
      stepIndex: stepIndex ?? this.stepIndex,
      stepCount: stepCount ?? this.stepCount,
      stepTitle: stepTitle ?? this.stepTitle,
      phase: phase ?? this.phase,
      message: message ?? this.message,
      rowsAffected: rowsAffected ?? this.rowsAffected,
      elapsed: elapsed ?? this.elapsed,
    );
  }
}

/// Final outcome of a replay.
///
/// [steps] contains exactly one entry per workflow step, in order: the last
/// observed phase for that step. Steps that never ran remain
/// [WorkflowReplayPhase.pending].
class WorkflowReplayResult {
  const WorkflowReplayResult({
    this.steps = const <WorkflowReplayProgress>[],
    this.cancelled = false,
    this.failedStepIndex,
  });

  final List<WorkflowReplayProgress> steps;
  final bool cancelled;

  /// Zero-based index of the first failing step, or null when none failed.
  final int? failedStepIndex;

  bool get failed => failedStepIndex != null;

  bool get completedSuccessfully => !failed && !cancelled;

  WorkflowReplayProgress? get failedStep {
    final index = failedStepIndex;
    if (index == null || index < 0 || index >= steps.length) {
      return null;
    }
    return steps[index];
  }
}

String generateQueryWorkflowId() {
  final random = math.Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String hex(int byte) => byte.toRadixString(16).padLeft(2, '0');
  final value = bytes.map(hex).join();
  return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
      '${value.substring(12, 16)}-${value.substring(16, 20)}-'
      '${value.substring(20)}';
}

Map<String, Object?> _stringMap(Map<Object?, Object?> map) {
  return <String, Object?>{
    for (final entry in map.entries) '${entry.key}': entry.value,
  };
}
