import 'package:flutter/material.dart';
import '../theme/ui_theme.dart';
import 'ui_common.dart';
import 'ui_toaster.dart';

/// Sonner-inspired modern toast component with clean typography, elevation,
/// zero underlines, semantic intent badges, and action support.
class UiToast extends StatelessWidget {
  const UiToast({
    super.key,
    required this.data,
    this.onDismiss,
    this.count = 1,
  });

  final UiToastData data;
  final VoidCallback? onDismiss;

  /// How many times this notification has fired while it was on screen. Any
  /// value above 1 renders as a "×N" pill instead of stacking a second card.
  final int count;

  /// General toast trigger.
  static void show(
    BuildContext context, {
    required String title,
    String? message,
    UiIntent intent = UiIntent.neutral,
    IconData? icon,
    String? actionLabel,
    VoidCallback? onAction,
    Duration duration = const Duration(seconds: 4),
  }) {
    final scope = UiToastScope.maybeOf(context);
    final toastData = UiToastData(
      title: title,
      message: message,
      intent: intent,
      icon: icon,
      actionLabel: actionLabel,
      onAction: onAction,
      duration: duration,
    );

    if (scope != null) {
      scope.show(toastData);
    } else {
      try {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$title${message != null ? ' — $message' : ''}',
              style: const TextStyle(decoration: TextDecoration.none),
            ),
            duration: duration,
          ),
        );
      } catch (_) {}
    }
  }

  /// Convenience helper for success toasts.
  static void success(
    BuildContext context, {
    required String title,
    String? message,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    show(
      context,
      title: title,
      message: message,
      intent: UiIntent.success,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  /// Convenience helper for error / destructive toasts.
  static void error(
    BuildContext context, {
    required String title,
    String? message,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    show(
      context,
      title: title,
      message: message,
      intent: UiIntent.danger,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  /// Convenience helper for warning toasts.
  static void warning(
    BuildContext context, {
    required String title,
    String? message,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    show(
      context,
      title: title,
      message: message,
      intent: UiIntent.warning,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  /// Convenience helper for informational toasts.
  static void info(
    BuildContext context, {
    required String title,
    String? message,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    show(
      context,
      title: title,
      message: message,
      intent: UiIntent.info,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  IconData _resolveIcon(UiIntent intent) {
    if (data.icon != null) return data.icon!;
    switch (intent) {
      case UiIntent.success:
      case UiIntent.bullish:
        return Icons.check_circle_rounded;
      case UiIntent.danger:
      case UiIntent.bearish:
        return Icons.error_rounded;
      case UiIntent.warning:
        return Icons.warning_rounded;
      case UiIntent.info:
      case UiIntent.primary:
        return Icons.info_rounded;
      case UiIntent.neutral:
        return Icons.notifications_none_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final bool mobile = context.uiRes.isMobile;
    final Color accent = data.intent.color(context);
    final IconData icon = _resolveIcon(data.intent);

    final bool hasAction =
        data.actionLabel != null && data.onAction != null;

    Widget buildActionButton({required bool fullWidth}) => UiInteractive(
      onTap: () {
        data.onAction?.call();
        onDismiss?.call();
      },
      semanticLabel: data.actionLabel!,
      builder: (BuildContext ctx, UiInteractiveState s) => AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(ctx)
            ? Duration.zero
            : theme.motion.fast,
        width: fullWidth ? double.infinity : null,
        constraints: BoxConstraints(
          minHeight: fullWidth ? theme.sizes.minTapTarget : ctx.sz(30),
        ),
        alignment: Alignment.center,
        padding: EdgeInsets.symmetric(
          horizontal: ctx.sp(theme.spacing.md),
          vertical: ctx.sp(theme.spacing.xs),
        ),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: s.hovered ? 0.22 : 0.14),
          borderRadius: ctx.radius(theme.radii.pill),
          border: Border.all(
            color: accent.withValues(alpha: s.hovered ? 0.48 : 0.34),
            width: theme.borders.hairline,
          ),
        ),
        child: Text(
          data.actionLabel!,
          style: ctx.uiText.caption.copyWith(
            fontWeight: FontWeight.w700,
            color: colors.foreground,
            fontSize: ctx.fs(fullWidth ? 13.0 : 12.0),
            decoration: TextDecoration.none,
          ),
        ),
      ),
    );

    Widget toastBody = Material(
      type: MaterialType.transparency,
      child: DefaultTextStyle(
        style: TextStyle(
          fontFamily: theme.typography.fontFamily,
          decoration: TextDecoration.none,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: mobile ? 0 : context.sz(320),
            maxWidth: context.sz(420),
          ),
          child: ClipRRect(
            borderRadius: context.radius(theme.radii.lg),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: context.radius(theme.radii.lg),
                border: Border.all(
                  color: colors.border,
                  width: theme.borders.hairline,
                ),
                boxShadow: theme.shadows.lg,
              ),
              child: Stack(
                children: <Widget>[
                  Positioned.directional(
                    textDirection: Directionality.of(context),
                    start: 0,
                    top: 0,
                    bottom: 0,
                    width: 3,
                    child: ColoredBox(color: accent),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      context.sp(theme.spacing.md) + 3,
                      context.sp(theme.spacing.sm) +
                          context.sp(theme.spacing.xxs),
                      context.sp(theme.spacing.md),
                      context.sp(theme.spacing.sm) +
                          context.sp(theme.spacing.xxs),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          crossAxisAlignment:
                              (hasAction && !mobile) ||
                                  (data.message == null ||
                                      data.message!.isEmpty)
                              ? CrossAxisAlignment.center
                              : CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            // Sonner Status Icon Badge
                            Container(
                              width: context.sz(28),
                              height: context.sz(28),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.14),
                                borderRadius: context.radius(theme.radii.md),
                              ),
                              child: Icon(
                                icon,
                                color: accent,
                                size: context.sz(16),
                              ),
                            ),
                            SizedBox(width: context.sp(theme.spacing.sm)),

                            // Title and Description Content
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: <Widget>[
                                      Expanded(
                                        child: Text(
                                          data.title,
                                          style: context.uiText.bodyStrong
                                              .copyWith(
                                                color: colors.foreground,
                                                fontSize: context.fs(13.5),
                                                fontWeight: FontWeight.w600,
                                                decoration: TextDecoration.none,
                                              ),
                                        ),
                                      ),
                                      if (count > 1) ...<Widget>[
                                        SizedBox(
                                          width: context.sp(theme.spacing.xs),
                                        ),
                                        _RepeatCount(
                                          count: count,
                                          accent: accent,
                                        ),
                                      ],
                                    ],
                                  ),
                                  if (data.message != null &&
                                      data.message!.isNotEmpty) ...<Widget>[
                                    SizedBox(
                                      height: context.sp(theme.spacing.xxs),
                                    ),
                                    Text(
                                      data.message!,
                                      style: context.uiText.caption.copyWith(
                                        color: colors.foregroundMuted,
                                        fontSize: context.fs(12.5),
                                        height: 1.4,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),

                            // Desktop action button aligned cleanly on the right
                            if (hasAction && !mobile) ...<Widget>[
                              SizedBox(width: context.sp(theme.spacing.sm)),
                              buildActionButton(fullWidth: false),
                            ],

                            // Close Button (desktop only)
                            if (!mobile) ...<Widget>[
                              SizedBox(width: context.sp(theme.spacing.xs)),
                              GestureDetector(
                                onTap: onDismiss,
                                behavior: HitTestBehavior.opaque,
                                child: Padding(
                                  padding: EdgeInsets.all(
                                    context.sp(theme.spacing.xxs),
                                  ),
                                  child: Icon(
                                    Icons.close_rounded,
                                    size: context.sz(14),
                                    color: colors.foregroundSubtle,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        // Mobile action button spans full width cleanly below text
                        if (hasAction && mobile) ...<Widget>[
                          SizedBox(height: context.sp(theme.spacing.sm)),
                          buildActionButton(fullWidth: true),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (mobile) {
      // Phones have no close affordance, so the whole card is the dismiss
      // target: tap it, or flick it sideways the way a notification behaves.
      toastBody = GestureDetector(
        onTap: onDismiss,
        onHorizontalDragEnd: (DragEndDetails details) {
          if (details.primaryVelocity == null) return;
          if (details.primaryVelocity!.abs() > 120) onDismiss?.call();
        },
        behavior: HitTestBehavior.opaque,
        child: toastBody,
      );
    }

    return toastBody;
  }
}

/// "×3" pill shown when the same notification fires again while visible.
class _RepeatCount extends StatelessWidget {
  const _RepeatCount({required this.count, required this.accent});

  final int count;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: context.sp(theme.spacing.xs),
        vertical: context.sp(theme.spacing.xxs) / 2,
      ),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.14),
        borderRadius: context.radius(theme.radii.pill),
      ),
      child: Text(
        '×$count',
        style: context.uiText.caption.copyWith(
          color: accent,
          fontSize: context.fs(10.5),
          fontWeight: FontWeight.w700,
          height: 1.2,
          decoration: TextDecoration.none,
        ),
      ),
    );
  }
}
