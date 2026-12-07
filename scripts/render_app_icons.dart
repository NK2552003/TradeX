// Regenerate canonical 1024x1024 raster masters directly from the production
// `AppLogoMark` painter so every platform icon, favicon, adaptive layer, and
// store asset matches the left-sidebar logo pixel-for-pixel.
//
// Usage:
//   flutter test scripts/render_app_icons.dart --dart-define=ICON_OUT=/path/to/out
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _capture(
  WidgetTester tester,
  Widget child,
  String outPath, {
  int size = 1024,
  double pixelRatio = 2.0,
}) async {
  final GlobalKey boundaryKey = GlobalKey();
  final double logicalSize = size / pixelRatio;
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = Size(logicalSize, logicalSize);

  await tester.pumpWidget(
    UiApp(
      theme: UiTheme.dark(),
      builder: (_) => Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(
          key: boundaryKey,
          child: SizedBox.square(dimension: logicalSize, child: child),
        ),
      ),
    ),
  );
  await tester.pump();

  await tester.runAsync(() async {
    final RenderRepaintBoundary boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final ui.Image image = await boundary.toImage(pixelRatio: pixelRatio);
    try {
      final ByteData? bytes = await image.toByteData(
        format: ui.ImageByteFormat.png,
      );
      File(outPath).writeAsBytesSync(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

class _TileBackdrop extends StatelessWidget {
  const _TileBackdrop({
    required this.child,
    this.borderRadius,
    this.circle = false,
    this.borderFraction = 0.0,
    this.outerInsetFraction = 0.0,
  });

  final Widget child;
  final double? borderRadius;
  final bool circle;
  final double borderFraction;
  final double outerInsetFraction;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double side = math.min(
          constraints.maxWidth,
          constraints.maxHeight,
        );
        final double inset = side * outerInsetFraction;
        final double tileSide = side - inset * 2;
        final double radius = borderRadius == null
            ? 0
            : tileSide * borderRadius!;
        final double stroke = borderFraction > 0
            ? tileSide * borderFraction
            : 0;

        final BoxDecoration deco = BoxDecoration(
          shape: circle ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: circle ? null : BorderRadius.circular(radius),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[Color(0xFF1E1C1A), Color(0xFF0D0C0B)],
          ),
          border: stroke > 0
              ? Border.all(
                  color: const Color(0xFFA8A29E).withValues(alpha: 0.24),
                  width: stroke,
                )
              : null,
        );

        return Center(
          child: Container(
            width: tileSide,
            height: tileSide,
            decoration: deco,
            child: child,
          ),
        );
      },
    );
  }
}

class _CenteredMark extends StatelessWidget {
  const _CenteredMark({
    required this.scale,
    this.verticalShift = -0.014,
  });

  final double scale;
  final double verticalShift;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double side = math.min(
          constraints.maxWidth,
          constraints.maxHeight,
        );
        final double markSide = side * scale;
        return Center(
          child: Transform.translate(
            offset: Offset(0, markSide * verticalShift),
            child: SizedBox.square(
              dimension: markSide,
              child: FittedBox(
                fit: BoxFit.contain,
                child: const AppLogoMark(size: 256, rounded: false),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Single-color black-on-transparent silhouette matching `AppLogoMark` for
/// Android 13+ Material You themed monochrome adaptive icons.
class _MonochromeLogoPainter extends CustomPainter {
  const _MonochromeLogoPainter({this.scale = 0.58});

  final double scale;
  static const double _verticalShift = -0.014;

  @override
  void paint(Canvas canvas, Size size) {
    final double outer = math.min(size.width, size.height);
    final double w = outer * scale;
    final double h = w;
    final double ox = (size.width - w) / 2;
    final double oy = (size.height - h) / 2 + h * _verticalShift;

    canvas.saveLayer(Offset.zero & size, Paint());
    canvas.translate(ox, oy);

    final Paint solid = Paint()
      ..color = const Color(0xFF000000)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final Paint cut = Paint()
      ..blendMode = BlendMode.clear
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    // 1. Page block at bottom.
    final RRect pageBlock = RRect.fromRectAndCorners(
      Rect.fromLTWH(w * 0.14, h * 0.75, w * 0.72, h * 0.15),
      bottomLeft: Radius.circular(w * 0.10),
      bottomRight: Radius.circular(w * 0.10),
      topLeft: Radius.circular(w * 0.03),
      topRight: Radius.circular(w * 0.03),
    );
    canvas.drawRRect(pageBlock, solid);

    // 2. Hanging bookmark ribbon with V-notch.
    final Path ribbon = Path()
      ..moveTo(w * 0.61, h * 0.80)
      ..lineTo(w * 0.73, h * 0.80)
      ..lineTo(w * 0.73, h * 0.96)
      ..lineTo(w * 0.67, h * 0.92)
      ..lineTo(w * 0.61, h * 0.96)
      ..close();
    canvas.drawPath(ribbon, solid);

    // Clear gap above page block so cover and pages read distinctly.
    final RRect coverCut = RRect.fromRectAndCorners(
      Rect.fromLTWH(w * 0.12, h * 0.08, w * 0.76, h * 0.70),
      topLeft: Radius.circular(w * 0.09),
      bottomLeft: Radius.circular(w * 0.09),
      topRight: Radius.circular(w * 0.15),
      bottomRight: Radius.circular(w * 0.15),
    );
    canvas.drawRRect(
      coverCut,
      Paint()
        ..blendMode = BlendMode.clear
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.05
        ..isAntiAlias = true,
    );

    // 3. Cover silhouette.
    canvas.drawRRect(coverCut, solid);

    // 4. Cut out left spine crease.
    canvas.drawLine(
      Offset(w * 0.23, h * 0.09),
      Offset(w * 0.23, h * 0.77),
      cut..strokeWidth = w * 0.028,
    );

    // 5. Cut out exact Greek Alpha (α) stroke from AppLogoMark.
    final Path alphaGlyph = Path()
      ..moveTo(w * 0.69, h * 0.29)
      ..cubicTo(w * 0.61, h * 0.45, w * 0.54, h * 0.57, w * 0.44, h * 0.57)
      ..cubicTo(w * 0.33, h * 0.57, w * 0.30, h * 0.48, w * 0.30, h * 0.42)
      ..cubicTo(w * 0.30, h * 0.35, w * 0.35, h * 0.28, w * 0.45, h * 0.28)
      ..cubicTo(w * 0.55, h * 0.28, w * 0.60, h * 0.38, w * 0.64, h * 0.48)
      ..cubicTo(w * 0.67, h * 0.54, w * 0.70, h * 0.57, w * 0.75, h * 0.56);
    canvas.drawPath(alphaGlyph, cut..strokeWidth = w * 0.088);

    // Clean vertical seams separating the ribbon from the page block without
    // intruding into the cover edge above.
    final Paint seamCut = Paint()
      ..blendMode = BlendMode.clear
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.butt
      ..strokeWidth = w * 0.024
      ..isAntiAlias = true;
    canvas.drawLine(
      Offset(w * 0.61, h * 0.79),
      Offset(w * 0.61, h * 0.91),
      seamCut,
    );
    canvas.drawLine(
      Offset(w * 0.73, h * 0.79),
      Offset(w * 0.73, h * 0.91),
      seamCut,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

void main() {
  testWidgets('render canonical AlphaJournal app icon masters', (tester) async {
    const String outDir = String.fromEnvironment('ICON_OUT');
    if (outDir.isEmpty) {
      throw ArgumentError('Set --dart-define=ICON_OUT=/path/to/output');
    }
    Directory(outDir).createSync(recursive: true);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 1. Standalone transparent mark (no outer dark tile).
    await _capture(
      tester,
      const _CenteredMark(scale: 0.92, verticalShift: -0.014),
      '$outDir/mark_transparent_1024.png',
    );

    // 2. Full-bleed square dark tile (Play Console, iOS App Store, apple-touch-icon).
    await _capture(
      tester,
      const _TileBackdrop(
        child: _CenteredMark(scale: 0.72),
      ),
      '$outDir/square_tile_1024.png',
    );

    // 3. Rounded-square tile with subtle hairline rim (Web icons, Android legacy, favicons, Windows ICO).
    await _capture(
      tester,
      const _TileBackdrop(
        borderRadius: 0.225,
        borderFraction: 0.012,
        child: _CenteredMark(scale: 0.72),
      ),
      '$outDir/rounded_tile_1024.png',
    );

    // 4. macOS HIG squircle icon (824x824 centered inside 1024x1024 canvas;
    //    macOS supplies native Dock/Finder shadows).
    await _capture(
      tester,
      const _TileBackdrop(
        borderRadius: 0.224,
        borderFraction: 0.012,
        outerInsetFraction: 100.0 / 1024.0,
        child: _CenteredMark(scale: 0.72),
      ),
      '$outDir/macos_tile_1024.png',
    );

    // 5. Circular Android legacy round icon.
    await _capture(
      tester,
      const _TileBackdrop(
        circle: true,
        borderFraction: 0.012,
        child: _CenteredMark(scale: 0.66),
      ),
      '$outDir/round_tile_1024.png',
    );

    // 6. Android adaptive foreground (safe inside 66/108 inner zone).
    await _capture(
      tester,
      const _CenteredMark(scale: 0.56, verticalShift: -0.014),
      '$outDir/adaptive_foreground_1024.png',
    );

    // 7. Android adaptive background (subtle matte slate gradient).
    await _capture(
      tester,
      const _TileBackdrop(child: SizedBox.shrink()),
      '$outDir/adaptive_background_1024.png',
    );

    // 8. Android 13+ Material You monochrome adaptive icon.
    await _capture(
      tester,
      const CustomPaint(painter: _MonochromeLogoPainter(scale: 0.56)),
      '$outDir/adaptive_monochrome_1024.png',
    );

    // 9. Web PWA maskable icon (mark safely inside 80% center circle).
    await _capture(
      tester,
      const _TileBackdrop(
        child: _CenteredMark(scale: 0.62),
      ),
      '$outDir/maskable_tile_1024.png',
    );
  });
}
