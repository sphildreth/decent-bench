import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../import/domain/recipe_models.dart';
import '../domain/import_lineage.dart';
import '../domain/provenance_models.dart';

/// Accent color used for each lineage node kind.
const Map<LineageNodeKind, Color> lineageNodeColors = <LineageNodeKind, Color>{
  LineageNodeKind.source: Color(0xFF2563EB),
  LineageNodeKind.format: Color(0xFF7C3AED),
  LineageNodeKind.transform: Color(0xFFD97706),
  LineageNodeKind.target: Color(0xFF059669),
};

/// Read-only browser for the recorded lineage of imports in this workspace.
///
/// The dialog only reads [recipes] and [provenanceByRecipeId]. It never runs an
/// import, touches the source file, or writes anything.
class ImportLineageDialog extends StatefulWidget {
  const ImportLineageDialog({
    super.key,
    required this.recipes,
    required this.provenanceByRecipeId,
    this.initialRecipeId,
  });

  /// Recorded imports available for visualization.
  final List<ImportRecipe> recipes;

  /// Latest provenance record for each recipe id, when one was recorded.
  final Map<String, ProvenanceRecord?> provenanceByRecipeId;

  /// Optional recipe to select first; defaults to the first recipe.
  final String? initialRecipeId;

  @override
  State<ImportLineageDialog> createState() => _ImportLineageDialogState();
}

class _ImportLineageDialogState extends State<ImportLineageDialog> {
  late String? _selectedRecipeId = _initialSelection();

  String? _initialSelection() {
    final requested = widget.initialRecipeId;
    if (requested != null &&
        widget.recipes.any((recipe) => recipe.id == requested)) {
      return requested;
    }
    return widget.recipes.isEmpty ? null : widget.recipes.first.id;
  }

  ImportRecipe? get _selectedRecipe {
    for (final recipe in widget.recipes) {
      if (recipe.id == _selectedRecipeId) {
        return recipe;
      }
    }
    return widget.recipes.isEmpty ? null : widget.recipes.first;
  }

  @override
  void didUpdateWidget(covariant ImportLineageDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.recipes.any((recipe) => recipe.id == _selectedRecipeId)) {
      _selectedRecipeId = widget.recipes.isEmpty
          ? null
          : widget.recipes.first.id;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final recipe = _selectedRecipe;
    final graph = recipe == null
        ? null
        : buildImportLineageGraph(
            recipe: recipe,
            provenance: widget.provenanceByRecipeId[recipe.id],
          );
    final selectedTables =
        recipe?.tables.where((table) => table.selected).length ?? 0;
    return AlertDialog(
      title: const Row(
        children: <Widget>[
          Icon(Icons.account_tree_outlined),
          SizedBox(width: 8),
          Text('Import data lineage'),
        ],
      ),
      content: SizedBox(
        width: 940,
        height: 620,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                SizedBox(
                  width: 420,
                  child: widget.recipes.isEmpty
                      ? const Text('No recorded imports')
                      : DropdownButtonFormField<String>(
                          key: const ValueKey<String>('import-lineage.recipe'),
                          initialValue: _selectedRecipeId,
                          isDense: true,
                          decoration: const InputDecoration(
                            labelText: 'Recorded import',
                            isDense: true,
                          ),
                          items: <DropdownMenuItem<String>>[
                            for (final recipe in widget.recipes)
                              DropdownMenuItem<String>(
                                value: recipe.id,
                                child: Text(
                                  _recipeLabel(recipe),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              setState(() => _selectedRecipeId = value);
                            }
                          },
                        ),
                ),
                const Spacer(),
                if (graph != null)
                  Text(
                    '${graph.nodes.length} nodes · ${graph.edges.length} edges',
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: recipe == null || graph == null
                  ? const _LineageEmptyState()
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        if (selectedTables == 0)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              'This recipe recorded no selected tables, so only '
                              'the source and format are shown.',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        Expanded(child: _LineageCanvas(graph: graph)),
                      ],
                    ),
            ),
            const SizedBox(height: 8),
            const _LineageLegend(),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  String _recipeLabel(ImportRecipe recipe) {
    final name = recipe.name.trim().isEmpty
        ? recipe.defaultName
        : recipe.name.trim();
    return '$name · ${importFormatLabelForKey(recipe.formatKey)}';
  }
}

class _LineageEmptyState extends StatelessWidget {
  const _LineageEmptyState();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            Icons.account_tree_outlined,
            size: 48,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(height: 8),
          Text(
            'No recorded imports to visualize',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            'Record an import first, then reopen this dialog to see its '
            'source → format → transforms → target flow.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _LineageCanvas extends StatelessWidget {
  const _LineageCanvas({required this.graph});

  final LineageGraph graph;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: math.max(graph.width, constraints.maxWidth),
                  height: math.max(graph.height, constraints.maxHeight),
                  child: Stack(
                    children: <Widget>[
                      Positioned.fill(
                        child: CustomPaint(
                          painter: ImportLineagePainter(
                            graph: graph,
                            lineColor: scheme.outline,
                            labelBackgroundColor: scheme.surfaceContainerLowest,
                          ),
                        ),
                      ),
                      for (final layout in graph.layouts)
                        Positioned(
                          left: layout.x,
                          top: layout.y,
                          width: layout.width,
                          height: layout.height,
                          child: _LineageNodeCard(node: layout.node),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _LineageNodeCard extends StatelessWidget {
  const _LineageNodeCard({required this.node});

  final LineageNode node;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = lineageNodeColors[node.kind] ?? theme.colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: SizedBox(
          width: kLineageNodeWidth - 26,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                node.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (node.detail.isNotEmpty) ...<Widget>[
                const SizedBox(height: 2),
                Text(
                  node.detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (node.rowCount != null) ...<Widget>[
                const SizedBox(height: 2),
                Text(
                  '${_formatCount(node.rowCount!)} rows',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _LineageLegend extends StatelessWidget {
  const _LineageLegend();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      spacing: 16,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        for (final kind in LineageNodeKind.values)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: lineageNodeColors[kind],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 5),
              Text(_legendLabel(kind), style: theme.textTheme.bodySmall),
            ],
          ),
        Text(
          'Read-only · no import is executed',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  String _legendLabel(LineageNodeKind kind) {
    return switch (kind) {
      LineageNodeKind.source => 'Source',
      LineageNodeKind.format => 'Format',
      LineageNodeKind.transform => 'Transform',
      LineageNodeKind.target => 'Target',
    };
  }
}

/// Paints the lineage edges and node boxes behind the node text cards.
class ImportLineagePainter extends CustomPainter {
  const ImportLineagePainter({
    required this.graph,
    required this.lineColor,
    required this.labelBackgroundColor,
  });

  final LineageGraph graph;
  final Color lineColor;
  final Color labelBackgroundColor;

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = lineColor.withValues(alpha: 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    for (final edge in graph.edges) {
      final from = graph.layoutFor(edge.fromId);
      final to = graph.layoutFor(edge.toId);
      if (from == null || to == null) {
        continue;
      }
      final points = _routeEdge(from, to);
      if (points.length < 2) {
        continue;
      }
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (final point in points.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(path, linePaint);
      _paintArrowHead(canvas, points, linePaint);
      _paintEdgeLabel(canvas, edge.label, points);
    }

    for (final layout in graph.layouts) {
      _paintNode(canvas, layout);
    }
  }

  List<Offset> _routeEdge(LineageNodeLayout from, LineageNodeLayout to) {
    if ((from.centerX - to.centerX).abs() < 0.5) {
      if (to.y >= from.y) {
        return <Offset>[
          Offset(from.centerX, from.bottom),
          Offset(to.centerX, to.y),
        ];
      }
      return <Offset>[
        Offset(from.centerX, from.y),
        Offset(to.centerX, to.bottom),
      ];
    }
    if (to.x >= from.right) {
      final start = Offset(from.right, from.centerY);
      final end = Offset(to.x, to.centerY);
      if ((start.dy - end.dy).abs() < 0.5) {
        return <Offset>[start, end];
      }
      final midX = (start.dx + end.dx) / 2;
      return <Offset>[start, Offset(midX, start.dy), Offset(midX, end.dy), end];
    }
    final start = Offset(from.x, from.centerY);
    final end = Offset(to.right, to.centerY);
    final midX = (start.dx + end.dx) / 2;
    return <Offset>[start, Offset(midX, start.dy), Offset(midX, end.dy), end];
  }

  void _paintArrowHead(Canvas canvas, List<Offset> points, Paint paint) {
    final tip = points.last;
    final previous = points[points.length - 2];
    final delta = tip - previous;
    if (delta.distance < 0.5) {
      return;
    }
    final unit = delta / delta.distance;
    final normal = Offset(-unit.dy, unit.dx);
    final base = tip - unit * 9;
    final arrow = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(base.dx + normal.dx * 4.5, base.dy + normal.dy * 4.5)
      ..lineTo(base.dx - normal.dx * 4.5, base.dy - normal.dy * 4.5)
      ..close();
    canvas.drawPath(
      arrow,
      Paint()
        ..color = paint.color
        ..style = PaintingStyle.fill,
    );
  }

  void _paintEdgeLabel(Canvas canvas, String label, List<Offset> points) {
    if (label.isEmpty || points.length < 2) {
      return;
    }
    final start = points.first;
    final end = points.last;
    if ((start.dx - end.dx).abs() < 0.5) {
      return;
    }
    final anchor = Offset(
      (start.dx + end.dx) / 2,
      points.length > 2 ? points[points.length - 2].dy : start.dy,
    );
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(fontSize: 10, color: lineColor.withValues(alpha: 0.9)),
      ),
      maxLines: 1,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 72);
    final rect = Rect.fromCenter(
      center: anchor,
      width: painter.width + 8,
      height: painter.height + 2,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(3)),
      Paint()..color = labelBackgroundColor.withValues(alpha: 0.92),
    );
    painter.paint(
      canvas,
      Offset(anchor.dx - painter.width / 2, anchor.dy - painter.height / 2),
    );
  }

  void _paintNode(Canvas canvas, LineageNodeLayout layout) {
    final color = lineageNodeColors[layout.node.kind] ?? lineColor;
    final rect = Rect.fromLTWH(layout.x, layout.y, layout.width, layout.height);
    final box = RRect.fromRectAndRadius(rect, const Radius.circular(12));
    canvas.drawRRect(
      box,
      Paint()
        ..color = color.withValues(alpha: 0.1)
        ..style = PaintingStyle.fill,
    );
    canvas.drawRRect(
      box,
      Paint()
        ..color = color.withValues(alpha: 0.65)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(layout.x, layout.y + 10, 4, layout.height - 20),
        const Radius.circular(2),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant ImportLineagePainter oldDelegate) {
    return oldDelegate.graph != graph ||
        oldDelegate.lineColor != lineColor ||
        oldDelegate.labelBackgroundColor != labelBackgroundColor;
  }
}

String _formatCount(int value) {
  final digits = value.abs().toString();
  final buffer = StringBuffer(value < 0 ? '-' : '');
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && (digits.length - index) % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(digits[index]);
  }
  return buffer.toString();
}
