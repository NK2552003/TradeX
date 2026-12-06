import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';

/// Snap detents matching the bottom-anchored interactive drawer pattern:
/// opens at half-height so context remains visible, drags or taps the grab
/// handle to expand to full height, and drags down to dismiss.
enum _DrawerDetent { half, full }

class _BottomDrawerDragScope extends InheritedWidget {
  const _BottomDrawerDragScope({
    required this.detent,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onToggleDetent,
    required super.child,
  });

  final _DrawerDetent detent;
  final GestureDragStartCallback onDragStart;
  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragEndCallback onDragEnd;
  final VoidCallback onToggleDetent;

  static _BottomDrawerDragScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_BottomDrawerDragScope>();

  @override
  bool updateShouldNotify(covariant _BottomDrawerDragScope oldWidget) =>
      detent != oldWidget.detent;
}

/// Shows a full-width, bottom-anchored, draggable half-to-full sheet drawer
/// with large rounded top corners (`36px 36px 0 0`), top grabber handle,
/// hairline-divided header/footer, and springy bottom-to-top motion.
///
/// Respects [MediaQuery.disableAnimationsOf] and adapts cleanly across narrow
/// mobile screens, short landscape viewports, and wide desktop monitors.
Future<T?> showFloatingBottomDrawer<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  double maxWidth = 1160,
  bool barrierDismissible = true,
  bool blurBackdrop = true,
  String barrierLabel = 'Dismiss drawer',
}) {
  final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
  final UiTheme theme = context.ui;
  final bool isDark = theme.brightness == Brightness.dark;

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierLabel,
    barrierColor: Colors.black.withValues(alpha: isDark ? 0.60 : 0.45),
    transitionDuration: reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 420),
    pageBuilder: (BuildContext dialogContext, _, _) => AnimatedPadding(
      duration: reduceMotion ? Duration.zero : theme.motion.fast,
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(dialogContext).bottom,
      ),
      child: _DraggableBottomDrawerHost(
        contentMaxWidth: maxWidth,
        reduceMotion: reduceMotion,
        child: builder(dialogContext),
      ),
    ),
    transitionBuilder: (
      BuildContext ctx,
      Animation<double> animation,
      Animation<double> _,
      Widget child,
    ) {
      if (reduceMotion) return child;
      final Animation<double> curved = CurvedAnimation(
        parent: animation,
        curve: const Cubic(0.2, 0.9, 0.25, 1.0),
        reverseCurve: Curves.easeInCubic,
      );
      final Widget sliding = SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 1.0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
      if (!blurBackdrop) return sliding;
      final double sigma = 5.0 * curved.value;
      return Stack(
        children: <Widget>[
          if (sigma > 0.1)
            Positioned.fill(
              child: IgnorePointer(
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          sliding,
        ],
      );
    },
  );
}

class _DraggableBottomDrawerHost extends StatefulWidget {
  const _DraggableBottomDrawerHost({
    required this.contentMaxWidth,
    required this.reduceMotion,
    required this.child,
  });

  final double contentMaxWidth;
  final bool reduceMotion;
  final Widget child;

  @override
  State<_DraggableBottomDrawerHost> createState() =>
      _DraggableBottomDrawerHostState();
}

class _DraggableBottomDrawerHostState
    extends State<_DraggableBottomDrawerHost> {
  _DrawerDetent _detent = _DrawerDetent.half;
  bool _dragging = false;
  double? _dragHeight;

  double _fullHeightFor(MediaQueryData mq) {
    final double usable = mq.size.height - mq.padding.top;
    return usable.clamp(240.0, mq.size.height);
  }

  double _halfHeightFor(MediaQueryData mq) {
    final double full = _fullHeightFor(mq);
    final bool enlargedText = mq.textScaler.scale(14.0) > 17.0;
    if (full < 540 || enlargedText) {
      return (full * 0.90).clamp(240.0, full);
    }
    return (full * 0.62).clamp(380.0, full * 0.88);
  }

  double _targetHeightFor(MediaQueryData mq) => switch (_detent) {
    _DrawerDetent.half => _halfHeightFor(mq),
    _DrawerDetent.full => _fullHeightFor(mq),
  };

  void _onDragStart(DragStartDetails details) {
    final MediaQueryData mq = MediaQuery.of(context);
    setState(() {
      _dragging = true;
      _dragHeight = _targetHeightFor(mq);
    });
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    final MediaQueryData mq = MediaQuery.of(context);
    final double full = _fullHeightFor(mq);
    final double next = ((_dragHeight ?? _targetHeightFor(mq)) - details.delta.dy)
        .clamp(0.0, full);
    setState(() => _dragHeight = next);
  }

  void _onDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    final MediaQueryData mq = MediaQuery.of(context);
    final double h = mq.size.height;
    final double full = _fullHeightFor(mq);
    final double current = (_dragHeight ?? _targetHeightFor(mq)).clamp(0.0, full);
    final double topOffset = (h - current).clamp(0.0, h);
    final double velocity = details.primaryVelocity ?? 0.0;

    setState(() {
      _dragging = false;
      _dragHeight = null;
    });

    if (velocity > 600) {
      if (_detent == _DrawerDetent.full) {
        setState(() => _detent = _DrawerDetent.half);
      } else {
        Navigator.of(context).maybePop();
      }
      return;
    }
    if (velocity < -600) {
      setState(() => _detent = _DrawerDetent.full);
      return;
    }
    if (topOffset < h * 0.25) {
      setState(() => _detent = _DrawerDetent.full);
    } else if (topOffset < h * 0.75) {
      setState(() => _detent = _DrawerDetent.half);
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void _toggleDetent() {
    setState(() {
      _detent = _detent == _DrawerDetent.half
          ? _DrawerDetent.full
          : _DrawerDetent.half;
    });
  }

  @override
  Widget build(BuildContext context) {
    final MediaQueryData mq = MediaQuery.of(context);
    final double height = _dragging && _dragHeight != null
        ? _dragHeight!
        : _targetHeightFor(mq);

    return Align(
      alignment: Alignment.bottomCenter,
      child: AnimatedContainer(
        duration: (_dragging || widget.reduceMotion)
            ? Duration.zero
            : const Duration(milliseconds: 420),
        curve: const Cubic(0.2, 0.9, 0.25, 1.0),
        width: double.infinity,
        height: height,
        child: Material(
          type: MaterialType.transparency,
          child: _BottomDrawerDragScope(
            detent: _detent,
            onDragStart: _onDragStart,
            onDragUpdate: _onDragUpdate,
            onDragEnd: _onDragEnd,
            onToggleDetent: _toggleDetent,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Visual shell for a bottom-anchored full-width sheet drawer with a draggable
/// top grabber handle, hairline-divided header, width-responsive scrollable
/// body, and pinned bottom action bar.
class FloatingBottomDrawerShell extends StatelessWidget {
  const FloatingBottomDrawerShell({
    super.key,
    required this.title,
    required this.content,
    this.leading,
    this.description,
    this.footer,
    this.onClose,
    this.closeTooltip = 'Close',
    this.contentMaxWidth = 1160,
  });

  final Widget? leading;
  final String title;
  final String? description;
  final Widget content;
  final Widget? footer;
  final VoidCallback? onClose;
  final String closeTooltip;
  final double contentMaxWidth;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;
    final bool isDark = theme.brightness == Brightness.dark;
    final bool isMobile = context.uiRes.isMobile;
    final _BottomDrawerDragScope? dragScope = _BottomDrawerDragScope.maybeOf(
      context,
    );
    final double topRadius = isMobile ? context.sz(28) : context.sz(36);
    final BorderRadius radius = BorderRadius.vertical(
      top: Radius.circular(topRadius),
    );
    final double hPad = isMobile ? 18.0 : 32.0;

    Widget centeredBand(Widget child, {EdgeInsetsGeometry? padding}) {
      return Center(
        heightFactor: 1.0,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: contentMaxWidth),
          child: padding == null
              ? child
              : Padding(padding: padding, child: child),
        ),
      );
    }

    return DecoratedBox(
      key: const ValueKey<String>('ui-dialog-surface'),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: radius,
        border: Border(
          top: BorderSide(
            color: colors.borderStrong.withValues(alpha: isDark ? 0.55 : 0.72),
            width: theme.borders.hairline,
          ),
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.50 : 0.22),
            blurRadius: 40,
            offset: const Offset(0, -10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: LayoutBuilder(
          builder: (BuildContext ctx, BoxConstraints constraints) {
            final Widget closeButton = DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceMuted,
                shape: BoxShape.circle,
              ),
              child: UiIconButton(
                icon: Icons.close_rounded,
                tooltip: closeTooltip,
                size: UiSize.sm,
                onPressed: onClose ?? () => Navigator.of(ctx).maybePop(),
              ),
            );

            final Widget headerContent = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                // Centered grab handle bar — single tap immediately toggles
                // half <-> full height without gesture-arena delay.
                Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 8),
                  child: Center(
                    child: Tooltip(
                      message: dragScope?.detent == _DrawerDetent.full
                          ? 'Drag or tap to restore half height'
                          : 'Drag or tap to expand full height',
                      child: MouseRegion(
                        cursor: dragScope != null
                            ? SystemMouseCursors.click
                            : MouseCursor.defer,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: dragScope?.onToggleDetent,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 5,
                            ),
                            child: Container(
                              key: const ValueKey<String>(
                                'bottom-drawer-grab-handle',
                              ),
                              width: 44,
                              height: 5,
                              decoration: BoxDecoration(
                                color: colors.borderStrong.withValues(
                                  alpha: isDark ? 0.85 : 0.78,
                                ),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                centeredBand(
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      if (leading != null) ...<Widget>[
                        leading!,
                        SizedBox(width: ctx.sp(theme.spacing.sm)),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              title,
                              style: ctx.uiText.heading.copyWith(
                                fontSize: ctx.fs(18.5),
                                color: colors.foreground,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                              ),
                            ),
                            if (description != null &&
                                description!.trim().isNotEmpty) ...<Widget>[
                              const SizedBox(height: 3),
                              Text(
                                description!,
                                style: ctx.uiText.caption.copyWith(
                                  color: colors.foregroundMuted,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      closeButton,
                    ],
                  ),
                  padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 14),
                ),
              ],
            );

            // Vertical drags only on the header container so child buttons
            // (Back, Close, grabber tap) respond with zero arena delay.
            final Widget draggableHeader = MouseRegion(
              cursor: dragScope != null
                  ? SystemMouseCursors.grab
                  : MouseCursor.defer,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onVerticalDragStart: dragScope?.onDragStart,
                onVerticalDragUpdate: dragScope?.onDragUpdate,
                onVerticalDragEnd: dragScope?.onDragEnd,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: colors.border,
                        width: theme.borders.hairline,
                      ),
                    ),
                  ),
                  child: headerContent,
                ),
              ),
            );

            final double safeBottom = MediaQuery.viewPaddingOf(ctx).bottom;
            final Widget? footerBar = footer == null
                ? null
                : DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.surface,
                      border: Border(
                        top: BorderSide(
                          color: colors.border,
                          width: theme.borders.hairline,
                        ),
                      ),
                    ),
                    child: centeredBand(
                      footer!,
                      padding: EdgeInsets.fromLTRB(
                        hPad,
                        12,
                        hPad,
                        12 + safeBottom,
                      ),
                    ),
                  );

            final bool compactHeight =
                (constraints.hasBoundedHeight && constraints.maxHeight < 360) ||
                MediaQuery.textScalerOf(ctx).scale(14.0) > 17.0;
            if (compactHeight) {
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    draggableHeader,
                    centeredBand(
                      content,
                      padding: EdgeInsets.symmetric(
                        horizontal: hPad,
                        vertical: 16,
                      ),
                    ),
                    ?footerBar,
                  ],
                ),
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                draggableHeader,
                Expanded(
                  child: SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    child: centeredBand(
                      content,
                      padding: EdgeInsets.symmetric(
                        horizontal: hPad,
                        vertical: 18,
                      ),
                    ),
                  ),
                ),
                ?footerBar,
              ],
            );
          },
        ),
      ),
    );
  }
}
