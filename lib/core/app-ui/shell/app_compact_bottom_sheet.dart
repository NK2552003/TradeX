import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../flutter-ui/flutter_ui.dart';

/// Semantic ambient glow accents for [AppCompactBottomSheet].
enum AppCompactSheetTone {
  neutral,
  primary,
  bullish,
  warning,
  bearish,
  info,
}

/// Compact detached floating bottom popup sheet used across AlphaJournal for
/// focused mobile micro-flows (trader alert bell settings, experience ratings,
/// milestones, push opt-in, price alerts, notification peek, security checks,
/// evening digests, and What's New notes).
///
/// Mirrors the detached floating card aesthetic of the quiet dock and note
/// openers: 10dp side/bottom margin with 28dp corners on all four sides on
/// mobile, centered `maxWidth` card on tablet/desktop, velocity swipe-to-dismiss,
/// keyboard-aware padding, and reduced-motion/text-scale/landscape safety.
class AppCompactBottomSheet extends StatefulWidget {
  const AppCompactBottomSheet({
    super.key,
    required this.child,
    this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.tone = AppCompactSheetTone.neutral,
    this.frosted = true,
    this.showDragHandle = true,
    this.showCloseButton = true,
    this.dismissible = true,
    this.maxWidth = 432,
    this.maxHeightFactor,
    this.contentPadding,
    this.semanticLabel,
    this.onDismissed,
  });

  final Widget child;
  final String? title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final AppCompactSheetTone tone;
  final bool frosted;
  final bool showDragHandle;
  final bool showCloseButton;
  final bool dismissible;
  final double maxWidth;
  final double? maxHeightFactor;
  final EdgeInsetsGeometry? contentPadding;
  final String? semanticLabel;
  final VoidCallback? onDismissed;

  /// Presents a compact detached bottom popup sheet with springy entrance
  /// motion (snaps immediately when reduced motion is enabled) and `Esc` key
  /// dismissal support.
  static Future<T?> show<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    bool dismissible = true,
    bool useRootNavigator = true,
    String barrierLabel = 'Dismiss sheet',
    bool frostedBarrier = true,
  }) {
    final bool reducedMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    return showGeneralDialog<T>(
      context: context,
      useRootNavigator: useRootNavigator,
      barrierDismissible: dismissible,
      barrierLabel: barrierLabel,
      barrierColor: Colors.black.withValues(alpha: frostedBarrier ? 0.52 : 0.42),
      transitionDuration: reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 340),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return CallbackShortcuts(
          bindings: dismissible
              ? <ShortcutActivator, VoidCallback>{
                  const SingleActivator(LogicalKeyboardKey.escape): () {
                    Navigator.of(dialogContext).maybePop();
                  },
                }
              : const <ShortcutActivator, VoidCallback>{},
          child: FocusScope(
            autofocus: true,
            child: builder(dialogContext),
          ),
        );
      },
      transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
        if (reducedMotion) return child;
        final CurvedAnimation curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: Tween<double>(begin: 0.0, end: 1.0).animate(curved),
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.16),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  @override
  State<AppCompactBottomSheet> createState() => _AppCompactBottomSheetState();
}

class _AppCompactBottomSheetState extends State<AppCompactBottomSheet> {
  double _dragOffset = 0;

  Color? _glowColor(UiColors colors) => switch (widget.tone) {
    AppCompactSheetTone.neutral => null,
    AppCompactSheetTone.primary => colors.primary,
    AppCompactSheetTone.bullish => colors.bullish,
    AppCompactSheetTone.warning => colors.warning,
    AppCompactSheetTone.bearish => colors.bearish,
    AppCompactSheetTone.info => colors.info,
  };

  void _dismiss() {
    if (!widget.dismissible) return;
    widget.onDismissed?.call();
    Navigator.of(context).maybePop();
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (!widget.dismissible) return;
    final next = (_dragOffset + details.delta.dy).clamp(0.0, 260.0);
    if (next != _dragOffset) {
      setState(() => _dragOffset = next);
    }
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (!widget.dismissible) return;
    final velocity = details.primaryVelocity ?? 0;
    if (_dragOffset > 72 || velocity > 520) {
      _dismiss();
      return;
    }
    setState(() => _dragOffset = 0);
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final textStyles = context.uiText;
    final media = MediaQuery.of(context);
    final bool reducedMotion = media.disableAnimations;
    final bool isShortLandscape =
        media.size.height < 480 && media.size.width > media.size.height;
    final bool isCompactWidth = media.size.width < 600;
    final double outerInset = isCompactWidth ? 10 : context.sp(theme.spacing.lg);
    final double bottomSafe = media.viewPadding.bottom;
    final double keyboardInset = media.viewInsets.bottom;
    final double effectiveHeightFactor = widget.maxHeightFactor ??
        (isShortLandscape ? 0.88 : 0.72);
    final double availableHeight =
        (media.size.height - keyboardInset - media.viewPadding.top - 24)
            .clamp(180.0, media.size.height);
    final double maxHeight =
        (media.size.height * effectiveHeightFactor).clamp(180.0, availableHeight);
    final BorderRadius cardRadius = BorderRadius.circular(28);
    final Color? glow = _glowColor(colors);
    final bool isDark = Theme.of(context).brightness == Brightness.dark;

    final Widget surfaceContent = Container(
      decoration: BoxDecoration(
        color: widget.frosted
            ? colors.surface.withValues(alpha: isDark ? 0.92 : 0.96)
            : colors.surface,
        borderRadius: cardRadius,
        border: Border.all(
          color: glow != null
              ? glow.withValues(alpha: isDark ? 0.34 : 0.26)
              : colors.borderStrong.withValues(alpha: isDark ? 0.85 : 0.7),
          width: 1,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.48 : 0.16),
            blurRadius: 32,
            offset: const Offset(0, 12),
          ),
          if (glow != null)
            BoxShadow(
              color: glow.withValues(alpha: isDark ? 0.14 : 0.08),
              blurRadius: 24,
              spreadRadius: -4,
              offset: const Offset(0, -2),
            ),
        ],
      ),
      child: Stack(
        children: [
          if (glow != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 64,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(28),
                    ),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[
                        glow.withValues(alpha: isDark ? 0.14 : 0.08),
                        glow.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.showDragHandle)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragUpdate: _onVerticalDragUpdate,
                  onVerticalDragEnd: _onVerticalDragEnd,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 10, bottom: 6),
                    child: Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: colors.foregroundSubtle.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ),
                ),
              if (widget.title != null ||
                  widget.leading != null ||
                  widget.trailing != null ||
                  (widget.showCloseButton && widget.dismissible))
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onVerticalDragUpdate: _onVerticalDragUpdate,
                  onVerticalDragEnd: _onVerticalDragEnd,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      context.sp(theme.spacing.lg),
                      widget.showDragHandle ? 4 : context.sp(theme.spacing.md),
                      context.sp(theme.spacing.sm),
                      context.sp(theme.spacing.xs),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        if (widget.leading != null) ...[
                          widget.leading!,
                          UiGap.h(theme.spacing.sm),
                        ],
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (widget.title != null)
                                Text(
                                  widget.title!,
                                  style: textStyles.bodyStrong.copyWith(
                                    fontSize: context.fs(16),
                                    color: colors.foreground,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              if (widget.subtitle != null) ...[
                                const SizedBox(height: 2),
                                Text(
                                  widget.subtitle!,
                                  style: textStyles.caption.copyWith(
                                    color: colors.foregroundMuted,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (widget.trailing != null) ...[
                          UiGap.h(theme.spacing.xs),
                          widget.trailing!,
                        ],
                        if (widget.showCloseButton && widget.dismissible)
                          UiIconButton(
                            icon: Icons.close_rounded,
                            tooltip: 'Close',
                            variant: UiVariant.ghost,
                            size: UiSize.sm,
                            onPressed: _dismiss,
                          ),
                      ],
                    ),
                  ),
                ),
              Flexible(
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  padding: widget.contentPadding ??
                      EdgeInsets.fromLTRB(
                        context.sp(theme.spacing.lg),
                        context.sp(theme.spacing.xs),
                        context.sp(theme.spacing.lg),
                        context.sp(theme.spacing.lg),
                      ),
                  child: widget.child,
                ),
              ),
            ],
          ),
        ],
      ),
    );

    final Widget clipped = ClipRRect(
      borderRadius: cardRadius,
      child: widget.frosted && !reducedMotion
          ? BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: surfaceContent,
            )
          : surfaceContent,
    );

    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: widget.semanticLabel ?? widget.title ?? 'Popup sheet',
      child: Material(
        type: MaterialType.transparency,
        child: DefaultTextStyle(
          style: textStyles.body.copyWith(
            color: colors.foreground,
            decoration: TextDecoration.none,
          ),
          child: Stack(
          children: [
            if (widget.dismissible)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _dismiss,
                  child: const SizedBox.expand(),
                ),
              ),
            Align(
              alignment: Alignment.bottomCenter,
              child: AnimatedPadding(
                duration: reducedMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                padding: EdgeInsets.only(
                  left: outerInset + media.viewPadding.left,
                  right: outerInset + media.viewPadding.right,
                  bottom: keyboardInset > 0
                      ? keyboardInset + 8
                      : outerInset + bottomSafe,
                  top: media.viewPadding.top + 16,
                ),
                child: AnimatedSlide(
                  duration: _dragOffset > 0 || reducedMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  offset: Offset(
                    0,
                    maxHeight > 0 ? (_dragOffset / maxHeight) : 0,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: widget.maxWidth,
                      maxHeight: maxHeight,
                    ),
                    child: clipped,
                  ),
                ),
              ),
            ),
          ],
          ),
        ),
      ),
    );
  }
}
