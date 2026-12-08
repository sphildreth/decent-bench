/// The explainable result of inferring a target type for one source column.
///
/// Inference is advisory: the wizard shows the recommendation and the reason,
/// and the user can override the target type per column. See ADR-0073.
class ImportTypeInference {
  const ImportTypeInference({
    required this.targetType,
    required this.confidence,
    required this.reason,
    this.kind = 'text',
    this.suggestions = const <String>[],
  });

  /// DecentDB target type the importer will use by default.
  final String targetType;

  /// 0..1 estimate of how strongly the observed values support [targetType].
  final double confidence;

  /// Short, user-facing explanation shown next to the column.
  final String reason;

  /// Stable category used for grouping and tests (`integer`, `currency`, ...).
  final String kind;

  /// Target type the wizard selects by default.
  ///
  /// Enum inference is a recommendation, not an automatic schema constraint:
  /// the wizard shows the `ENUM(...)` candidate (and offers it in the type
  /// picker) but defaults to `TEXT` so a later import is not silently
  /// restricted to today's observed labels.
  String get defaultTargetType => kind == 'enum' ? 'TEXT' : targetType;

  /// Evidence such as enum labels or the detected geo notation.
  final List<String> suggestions;

  ImportTypeInference copyWith({
    String? targetType,
    double? confidence,
    String? reason,
    String? kind,
    List<String>? suggestions,
  }) {
    return ImportTypeInference(
      targetType: targetType ?? this.targetType,
      confidence: confidence ?? this.confidence,
      reason: reason ?? this.reason,
      kind: kind ?? this.kind,
      suggestions: suggestions ?? this.suggestions,
    );
  }
}
