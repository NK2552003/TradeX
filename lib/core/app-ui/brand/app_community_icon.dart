import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Pure-Dart vector Community navigation icon matching
/// `assets/icon/community-outline.svg` (`active == false`) and
/// `assets/icon/community-filled.svg` (`active == true`).
///
/// Painted directly via [CustomPaint] with exact `24x24` SVG geometry so it
/// renders crisply on the first frame with zero asset latency, zero extra
/// package dependencies, and automatic theme/icon-color tinting.
class AppCommunityIcon extends StatelessWidget {
  const AppCommunityIcon({
    super.key,
    this.active = false,
    this.size,
    this.color,
    this.semanticLabel,
  });

  /// When `true`, fills all four network nodes to match `community-filled.svg`.
  /// When `false`, renders stroked outline nodes matching `community-outline.svg`.
  final bool active;

  /// Explicit square box size. Defaults to the ambient [IconTheme] size (`24`).
  final double? size;

  /// Foreground stroke/fill color. Defaults to the ambient [IconTheme] color.
  final Color? color;

  /// Optional accessibility label when rendered outside an already-labelled
  /// navigation control.
  final String? semanticLabel;

  /// Static tear-off compatible with `const AppNavItem(iconBuilder: ...)`.
  static Widget buildNavIcon(
    BuildContext context, {
    required bool selected,
    required double size,
    required Color color,
  }) => AppCommunityIcon(active: selected, size: size, color: color);

  @override
  Widget build(BuildContext context) {
    final IconThemeData iconTheme = IconTheme.of(context);
    final Color effectiveColor =
        color ?? iconTheme.color ?? const Color(0xFFFAFAF9);
    final double dimension = size ?? iconTheme.size ?? 24.0;
    final Widget glyph = SizedBox.square(
      dimension: dimension,
      child: CustomPaint(
        painter: _AppCommunityIconPainter(
          active: active,
          color: effectiveColor,
        ),
      ),
    );
    if (semanticLabel == null || semanticLabel!.isEmpty) {
      return glyph;
    }
    return Semantics(label: semanticLabel, image: true, child: glyph);
  }
}

class _AppCommunityIconPainter extends CustomPainter {
  const _AppCommunityIconPainter({
    required this.active,
    required this.color,
  });

  final bool active;
  final Color color;

  static const double _viewBox = 24.0;
  static const double _strokeWidth = 1.75;
  static const double _halfStroke = _strokeWidth / 2.0;

  @override
  void paint(Canvas canvas, Size size) {
    final double side = math.min(size.width, size.height);
    if (side <= 0) return;

    final double scale = side / _viewBox;
    final double ox = (size.width - side) / 2.0;
    final double oy = (size.height - side) / 2.0;
    Offset pt(double x, double y) => Offset(ox + x * scale, oy + y * scale);

    final Paint strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth * scale
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    // Connecting spokes: M12 5.75V9.25 M9.78 13.63L6.31 16.17 M14.22 13.63L17.69 16.17
    canvas.drawLine(pt(12.0, 5.75), pt(12.0, 9.25), strokePaint);
    canvas.drawLine(pt(9.78, 13.63), pt(6.31, 16.17), strokePaint);
    canvas.drawLine(pt(14.22, 13.63), pt(17.69, 16.17), strokePaint);

    // Four network nodes matching community-outline.svg / community-filled.svg.
    // When active, use a single solid circle at r + strokeWidth/2 so the outer
    // silhouette matches SVG's fill+stroke verbatim without double-alpha seams
    // during opacity transitions.
    if (active) {
      final Paint fillPaint = Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..isAntiAlias = true;
      canvas.drawCircle(pt(12.0, 12.0), (2.75 + _halfStroke) * scale, fillPaint);
      canvas.drawCircle(pt(12.0, 3.5), (2.25 + _halfStroke) * scale, fillPaint);
      canvas.drawCircle(pt(4.5, 17.5), (2.25 + _halfStroke) * scale, fillPaint);
      canvas.drawCircle(
        pt(19.5, 17.5),
        (2.25 + _halfStroke) * scale,
        fillPaint,
      );
      return;
    }

    canvas.drawCircle(pt(12.0, 12.0), 2.75 * scale, strokePaint);
    canvas.drawCircle(pt(12.0, 3.5), 2.25 * scale, strokePaint);
    canvas.drawCircle(pt(4.5, 17.5), 2.25 * scale, strokePaint);
    canvas.drawCircle(pt(19.5, 17.5), 2.25 * scale, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _AppCommunityIconPainter oldDelegate) =>
      oldDelegate.active != active || oldDelegate.color != color;
}
