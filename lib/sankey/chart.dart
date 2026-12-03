import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'processor.dart';

class SankeyChart extends StatelessWidget {
  const SankeyChart({super.key, required this.diagram});

  final SankeyDiagram diagram;

  @override
  Widget build(BuildContext context) {
    final _SankeyLayout layout = _SankeyLayout.calculate(diagram);
    if (diagram.links.isEmpty || diagram.nodes.isEmpty) {
      return const Center(
        child: Text('No flows for this period and selection.'),
      );
    }

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double availableWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : layout.width;
        final double canvasWidth = math.max(
          layout.width,
          availableWidth,
        ).toDouble();
        final double viewportHeight = math.min(
          560.0,
          layout.height,
        ).toDouble();

        // Give both scroll views explicit dimensions. Without these, the
        // nested horizontal/vertical scroll views can pass loose constraints
        // to CustomPaint and leave only the Card's grey background visible.
        return SizedBox(
          height: viewportHeight,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: canvasWidth,
              height: viewportHeight,
              child: SingleChildScrollView(
                child: SizedBox(
                  width: canvasWidth,
                  height: layout.height,
                  child: CustomPaint(
                    size: Size(canvasWidth, layout.height),
                    isComplex: true,
                    willChange: false,
                    painter: _SankeyPainter(
                      diagram: diagram,
                      layout: layout,
                      theme: Theme.of(context),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SankeyLayout {
  const _SankeyLayout({
    required this.width,
    required this.height,
    required this.positions,
    required this.layers,
  });

  final double width;
  final double height;
  final Map<int, Rect> positions;
  final Map<int, int> layers;

  static _SankeyLayout calculate(SankeyDiagram diagram) {
    const double left = 28;
    const double top = 34;
    const double bottom = 34;
    const double columnWidth = 188;
    const double columnGap = 86;

    final Map<int, int> indegree = <int, int>{
      for (final SankeyNode node in diagram.nodes) node.id: 0,
    };
    final Map<int, List<int>> outgoing = <int, List<int>>{};
    final Map<int, double> incoming = <int, double>{};
    final Map<int, double> outgoingFlow = <int, double>{};
    for (final SankeyLink link in diagram.links) {
      indegree[link.target] = (indegree[link.target] ?? 0) + 1;
      outgoing.putIfAbsent(link.source, () => <int>[]).add(link.target);
      outgoingFlow[link.source] = (outgoingFlow[link.source] ?? 0) + link.value;
      incoming[link.target] = (incoming[link.target] ?? 0) + link.value;
    }
    final Map<int, double> throughput = <int, double>{
      for (final SankeyNode node in diagram.nodes)
        node.id: (incoming[node.id] ?? 0) > (outgoingFlow[node.id] ?? 0)
            ? (incoming[node.id] ?? 0)
            : (outgoingFlow[node.id] ?? 0),
    };

    final List<int> queue = indegree.entries
        .where((MapEntry<int, int> entry) => entry.value == 0)
        .map((MapEntry<int, int> entry) => entry.key)
        .toList();
    final Map<int, int> layers = <int, int>{
      for (final SankeyNode node in diagram.nodes) node.id: 0,
    };
    final Set<int> visited = <int>{};
    int cursor = 0;
    while (cursor < queue.length) {
      final int source = queue[cursor++];
      visited.add(source);
      for (final int target in outgoing[source] ?? const <int>[]) {
        layers[target] = math
            .max(layers[target] ?? 0, (layers[source] ?? 0) + 1)
            .toInt();
        indegree[target] = (indegree[target] ?? 1) - 1;
        if (indegree[target] == 0) queue.add(target);
      }
    }

    // Transfers can create cycles. Any remaining nodes are assigned a stable
    // fallback layer based on their semantic role.
    for (final SankeyNode node in diagram.nodes) {
      if (visited.contains(node.id)) continue;
      layers[node.id] = switch (node.type) {
        SankeyNodeType.revenue => 0,
        SankeyNodeType.asset => 1,
        SankeyNodeType.budget => 2,
        SankeyNodeType.category => 3,
        SankeyNodeType.expense => 4,
      };
    }

    final int maxLayer = layers.values.fold<int>(
      0,
      (int a, int b) => a > b ? a : b,
    );
    final Map<int, List<SankeyNode>> columns = <int, List<SankeyNode>>{};
    for (final SankeyNode node in diagram.nodes) {
      columns.putIfAbsent(layers[node.id] ?? 0, () => <SankeyNode>[]).add(node);
    }

    int maxColumnNodes = 1;
    for (final List<SankeyNode> column in columns.values) {
      column.sort(
        (SankeyNode a, SankeyNode b) =>
            (throughput[b.id] ?? 0).compareTo(throughput[a.id] ?? 0),
      );
      maxColumnNodes = math.max(maxColumnNodes, column.length).toInt();
    }
    final double height = math
        .max(520.0, top + bottom + maxColumnNodes * 48.0)
        .toDouble();
    final double width =
        left * 2 + (maxLayer + 1) * columnWidth + maxLayer * columnGap;
    final double availableHeight = height - top - bottom;
    final Map<int, Rect> positions = <int, Rect>{};

    for (final MapEntry<int, List<SankeyNode>> entry in columns.entries) {
      final List<SankeyNode> column = entry.value;
      final double total = column.fold<double>(
        0,
        (double sum, SankeyNode node) => sum + (throughput[node.id] ?? 0),
      );
      final double scaled = total <= 0 ? 0 : availableHeight / total;
      final double minHeight = math
          .min(30.0, availableHeight / math.max(1, column.length))
          .toDouble();
      final double naturalTotal = column.fold<double>(
        0,
        (double sum, SankeyNode node) =>
            sum +
            math.max(minHeight, (throughput[node.id] ?? 0) * scaled).toDouble(),
      );
      final double factor = naturalTotal > availableHeight
          ? availableHeight / naturalTotal
          : 1;
      final double totalHeight = naturalTotal * factor;
      double y = top + (availableHeight - totalHeight) / 2;

      for (final SankeyNode node in column) {
        final double nodeHeight =
            math
                .max(minHeight, (throughput[node.id] ?? 0) * scaled)
                .toDouble() *
            factor;
        final double x = left + entry.key * (columnWidth + columnGap);
        positions[node.id] = Rect.fromLTWH(x, y, columnWidth, nodeHeight);
        y += nodeHeight;
      }
    }

    return _SankeyLayout(
      width: width,
      height: height,
      positions: positions,
      layers: layers,
    );
  }
}

class _SankeyPainter extends CustomPainter {
  _SankeyPainter({
    required this.diagram,
    required this.layout,
    required this.theme,
  });

  final SankeyDiagram diagram;
  final _SankeyLayout layout;
  final ThemeData theme;

  Color _nodeColor(SankeyNodeType type) => switch (type) {
    SankeyNodeType.revenue => Colors.green.shade600,
    SankeyNodeType.asset => Colors.blue.shade600,
    SankeyNodeType.expense => Colors.red.shade600,
    SankeyNodeType.category => Colors.deepPurple.shade400,
    SankeyNodeType.budget => Colors.orange.shade700,
  };

  @override
  void paint(Canvas canvas, Size size) {
    // Paint an explicit canvas background so the Card surface is not
    // mistaken for an empty, unrendered chart.
    canvas.drawColor(theme.colorScheme.surface, BlendMode.src);
    final Map<int, SankeyNode> nodes = <int, SankeyNode>{
      for (final SankeyNode node in diagram.nodes) node.id: node,
    };
    final double maxFlow = diagram.links.fold<double>(
      0,
      (double value, SankeyLink link) =>
          value > link.value ? value : link.value,
    );
    final double maxWidth = math.max(1.0, maxFlow).toDouble();

    // Draw links first so node blocks sit above the flow ribbons.
    for (final SankeyLink link in diagram.links) {
      final Rect? source = layout.positions[link.source];
      final Rect? target = layout.positions[link.target];
      final SankeyNode? sourceNode = nodes[link.source];
      if (source == null || target == null || sourceNode == null) continue;

      final double startX = source.right;
      final double endX = target.left;
      final double startY = source.center.dy;
      final double endY = target.center.dy;
      final double control = (endX - startX).abs() * 0.48;
      final Path path = Path()
        ..moveTo(startX, startY)
        ..cubicTo(startX + control, startY, endX - control, endY, endX, endY);
      final Paint paint = Paint()
        ..color = _nodeColor(sourceNode.type).withValues(alpha: 0.28)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = math.max(1.4, (link.value / maxWidth) * 26).toDouble();
      canvas.drawPath(path, paint);
    }

    for (final SankeyNode node in diagram.nodes) {
      final Rect? rect = layout.positions[node.id];
      if (rect == null) continue;
      final RRect rounded = RRect.fromRectAndRadius(
        rect,
        const Radius.circular(7),
      );
      final Paint fill = Paint()..color = _nodeColor(node.type);
      canvas.drawRRect(rounded, fill);

      final TextPainter text = TextPainter(
        text: TextSpan(
          text: node.name,
          style: theme.textTheme.labelMedium?.copyWith(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 2,
        ellipsis: '…',
      )..layout(maxWidth: rect.width - 12);
      final double textY = rect.top + (rect.height - text.height) / 2;
      text.paint(canvas, Offset(rect.left + 7, textY));
    }

    final TextPainter heading = TextPainter(
      text: TextSpan(
        text: 'Flows · ${diagram.currency}',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    heading.paint(canvas, const Offset(28, 10));
  }

  @override
  bool shouldRepaint(covariant _SankeyPainter oldDelegate) {
    return oldDelegate.diagram != diagram ||
        oldDelegate.theme != theme ||
        oldDelegate.layout.width != layout.width ||
        oldDelegate.layout.height != layout.height;
  }
}
