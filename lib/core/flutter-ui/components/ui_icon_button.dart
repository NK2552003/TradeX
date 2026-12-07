import 'package:flutter/material.dart';

import '../theme/ui_theme.dart';
import 'ui_common.dart';

/// Square icon-only button.
class UiIconButton extends StatelessWidget {
  const UiIconButton({
    super.key,
    this.icon,
    this.iconWidget,
    this.onPressed,
    this.variant = UiVariant.ghost,
    this.intent,
    this.size = UiSize.md,
    this.iconSize,
    this.dimension,
    this.tooltip,
    this.badgeCount,
    this.rounded = false,
  }) : assert(icon != null || iconWidget != null);

  final IconData? icon;
  final Widget? iconWidget;
  final VoidCallback? onPressed;
  final UiVariant variant;
  final UiIntent? intent;
  final UiSize size;
  final double? iconSize;
  final double? dimension;
  final String? tooltip;
  final int? badgeCount;
  final bool rounded;

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final BorderRadius radius = context.radius(
      rounded ? theme.radii.pill : theme.radii.lg,
    );
    final double dim = dimension ?? size.height(context);

    Widget child = UiInteractive(
      pressScale: .92,
      enabled: onPressed != null,
      onTap: onPressed,
      semanticLabel: tooltip ?? 'button',
      builder: (BuildContext ctx, UiInteractiveState s) {
        final c = ctx.uiColors;
        final Color? intentColor = intent?.color(ctx);
        final Color zeroHover = c.surfaceHover.withValues(alpha: 0.0);
        final Color bg = !s.enabled
            ? (variant == UiVariant.ghost ? zeroHover : c.disabledBackground)
            : intentColor != null
            ? switch (variant) {
                UiVariant.primary || UiVariant.solid =>
                  s.hovered ? intentColor.withValues(alpha: 0.85) : intentColor,
                UiVariant.soft =>
                  s.hovered
                      ? intentColor.withValues(alpha: 0.20)
                      : intentColor.withValues(alpha: 0.12),
                UiVariant.outline =>
                  s.hovered
                      ? intentColor.withValues(alpha: 0.08)
                      : intentColor.withValues(alpha: 0.0),
                UiVariant.ghost =>
                  s.hovered
                      ? intentColor.withValues(alpha: 0.08)
                      : intentColor.withValues(alpha: 0.0),
                _ =>
                  s.hovered
                      ? intentColor.withValues(alpha: 0.15)
                      : intentColor.withValues(alpha: 0.0),
              }
            : switch (variant) {
                UiVariant.primary => s.hovered ? c.primaryHover : c.primary,
                UiVariant.destructive => c.destructive,
                UiVariant.success => c.bullish,
                UiVariant.secondary => s.hovered ? c.surfaceHover : c.secondary,
                _ => s.hovered ? c.surfaceHover : zeroHover,
              };
        final Color fg = !s.enabled
            ? c.disabledForeground
            : intentColor != null
            ? (variant == UiVariant.primary || variant == UiVariant.solid)
                  ? (intent?.onColor(ctx) ?? c.onPrimary)
                  : intentColor
            : (variant == UiVariant.primary ||
                  variant == UiVariant.destructive ||
                  variant == UiVariant.success)
            ? c.onPrimary
            : c.foreground;
        return AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(ctx)
              ? Duration.zero
              : theme.motion.fast,
          width: dim,
          height: dim,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: radius,
            border: variant == UiVariant.outline
                ? Border.all(
                    color: intentColor ?? c.borderStrong,
                    width: theme.borders.hairline,
                  )
                : variant == UiVariant.soft
                ? Border.all(
                    color: (intentColor ?? c.borderStrong).withValues(
                      alpha: 0.28,
                    ),
                    width: theme.borders.hairline,
                  )
                : null,
          ),
          foregroundDecoration: s.focused ? uiFocusRing(ctx, radius) : null,
          child: iconWidget != null
              ? IconTheme(
                  data: IconThemeData(
                    size: iconSize ?? size.icon(ctx),
                    color: fg,
                  ),
                  child: iconWidget!,
                )
              : Icon(icon!, size: iconSize ?? size.icon(ctx), color: fg),
        );
      },
    );

    if (badgeCount != null && badgeCount! > 0) {
      final bool roomy = dim >= 32;
      child = Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          child,
          Positioned(
            right: roomy ? 1 : -context.sp(theme.spacing.xxs),
            top: roomy ? 1 : -context.sp(theme.spacing.xxs),
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: roomy ? 4 : context.sp(theme.spacing.xs),
                vertical: context.sp(theme.spacing.none),
              ),
              constraints: BoxConstraints(
                minWidth: context.sz(15),
                minHeight: context.sz(15),
              ),
              decoration: BoxDecoration(
                color: theme.colors.destructive,
                borderRadius: context.radius(theme.radii.pill),
              ),
              alignment: Alignment.center,
              child: Text(
                badgeCount! > 99 ? '99+' : '$badgeCount',
                style: context.uiText.caption.copyWith(
                  fontSize: context.fs(10.0),
                  fontWeight: FontWeight.w700,
                  height: 1.0,
                  color: theme.colors.onDestructive,
                ),
              ),
            ),
          ),
        ],
      );
    }
    if (tooltip != null) child = Tooltip(message: tooltip!, child: child);
    return child;
  }
}
