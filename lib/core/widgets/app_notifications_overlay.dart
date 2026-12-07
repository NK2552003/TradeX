import 'package:flutter/material.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/notifications/notification_router.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/views/community_post_detail_view.dart';

/// Sliding Notification Center drawer (desktop right-side, mobile bottom-anchored)
/// delegating directly to the shared [AppNotificationsCenterBody] and
/// [NotificationRouter].
class AppNotificationsOverlay extends StatefulWidget {
  const AppNotificationsOverlay({
    super.key,
    required this.repository,
    this.currentUser,
    this.onOpenRef,
    this.onOpenPost,
    this.onOpenAuthor,
    this.onOpenSecuritySettings,
    this.onOpenNotificationSettings,
    this.onClose,
  });

  final CommunityRepository repository;
  final dynamic currentUser;
  final void Function(AppLinkRef ref)? onOpenRef;
  final ValueChanged<CommunityPost>? onOpenPost;
  final ValueChanged<CommunityAuthor>? onOpenAuthor;
  final VoidCallback? onOpenSecuritySettings;
  final VoidCallback? onOpenNotificationSettings;
  final VoidCallback? onClose;

  static Future<void> show(
    BuildContext context, {
    required CommunityRepository repository,
    dynamic currentUser,
    void Function(AppLinkRef ref)? onOpenRef,
    ValueChanged<CommunityPost>? onOpenPost,
    ValueChanged<CommunityAuthor>? onOpenAuthor,
    VoidCallback? onOpenSecuritySettings,
    VoidCallback? onOpenNotificationSettings,
  }) {
    final initialTheme = context.ui;
    final bool initialReducedMotion = MediaQuery.disableAnimationsOf(context);

    final prevCtx = NotificationRouter.instance.activeContext;
    NotificationRouter.instance.updateActiveContext(
      prevCtx.copyWith(isNotificationsCenterOpen: true),
    );

    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Notifications',
      barrierColor: initialTheme.colors.overlay,
      transitionDuration: initialReducedMotion
          ? Duration.zero
          : initialTheme.motion.slow,
      pageBuilder: (BuildContext ctx, _, _) {
        final theme = ctx.ui;
        final bool isMobile = ctx.uiRes.isMobile;
        final bool reducedMotion = MediaQuery.disableAnimationsOf(ctx);
        final EdgeInsets floatingPadding = isMobile
            ? EdgeInsets.zero
            : EdgeInsets.all(ctx.sp(theme.spacing.md));
        return SafeArea(
          top: true,
          bottom: !isMobile,
          child: AnimatedPadding(
            duration: reducedMotion ? Duration.zero : theme.motion.fast,
            curve: Curves.easeOutCubic,
            padding: MediaQuery.viewInsetsOf(ctx) + floatingPadding,
            child: LayoutBuilder(
              builder: (BuildContext layoutCtx, BoxConstraints box) => Align(
                alignment: isMobile
                    ? Alignment.bottomCenter
                    : Alignment.centerRight,
                child: SizedBox(
                  width: isMobile
                      ? double.infinity
                      : layoutCtx.sz(440).clamp(0.0, box.maxWidth),
                  height: isMobile ? box.maxHeight * 0.94 : box.maxHeight,
                  child: UiCard(
                    key: const ValueKey<String>(
                      'app-notifications-overlay-surface',
                    ),
                    padding: EdgeInsets.zero,
                    variant: UiCardVariant.elevated,
                    borderRadius: isMobile
                        ? BorderRadius.vertical(
                            top: Radius.circular(layoutCtx.sz(theme.radii.xl)),
                          )
                        : layoutCtx.radius(theme.radii.xl),
                    child: SafeArea(
                      top: false,
                      bottom: isMobile,
                      child: Material(
                        type: MaterialType.transparency,
                        child: DefaultTextStyle(
                          style: layoutCtx.uiText.body.copyWith(
                            color: theme.colors.foreground,
                            decoration: TextDecoration.none,
                          ),
                          child: AppNotificationsOverlay(
                            repository: repository,
                            currentUser: currentUser,
                            onOpenRef: onOpenRef,
                            onOpenPost: onOpenPost,
                            onOpenAuthor: onOpenAuthor,
                            onOpenSecuritySettings: onOpenSecuritySettings,
                            onOpenNotificationSettings:
                                onOpenNotificationSettings,
                            onClose: () => Navigator.of(ctx).maybePop(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (ctx, animation, _, child) {
        if (MediaQuery.disableAnimationsOf(ctx)) return child;
        final bool isMobile = ctx.uiRes.isMobile;
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        final fadeAnim = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOut,
          reverseCurve: Curves.easeIn,
        );
        if (isMobile) {
          return FadeTransition(
            opacity: fadeAnim,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 1),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        }
        return FadeTransition(
          opacity: fadeAnim,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.06, 0),
              end: Offset.zero,
            ).animate(curved),
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.97, end: 1.0).animate(curved),
              alignment: Alignment.topRight,
              child: child,
            ),
          ),
        );
      },
    ).whenComplete(() {
      final current = NotificationRouter.instance.activeContext;
      NotificationRouter.instance.updateActiveContext(
        current.copyWith(isNotificationsCenterOpen: false),
      );
    });
  }

  @override
  State<AppNotificationsOverlay> createState() =>
      _AppNotificationsOverlayState();
}

class _AppNotificationsOverlayState extends State<AppNotificationsOverlay> {
  CommunityPost? _inlinePost;

  Future<void> _handleItemTap(CommunityNotificationItem item) async {
    await widget.repository.markNotificationRead(item.id);

    // Security alert sheet when opened directly with a callback.
    if (item.type == CommunityNotificationType.security &&
        widget.onOpenSecuritySettings != null) {
      if (!mounted) return;
      await AppCompactBottomSheet.show<void>(
        context,
        builder: (ctx) => AppCompactBottomSheet(
          tone: AppCompactSheetTone.bearish,
          leading: Icon(Icons.shield_outlined, color: ctx.ui.colors.bearish),
          title: item.title ?? 'Security Alert',
          subtitle: 'Account security activity',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                item.body ??
                    'Account security activity was detected. Review your active sessions.',
                style: ctx.uiText.body.copyWith(
                  color: ctx.ui.colors.foregroundMuted,
                ),
              ),
              UiGap.v(ctx.ui.spacing.md),
              UiButton(
                label: 'Security Settings',
                variant: UiVariant.primary,
                intent: UiIntent.bearish,
                expand: true,
                onPressed: () {
                  Navigator.of(ctx).pop();
                  widget.onClose?.call();
                  widget.onOpenSecuritySettings?.call();
                },
              ),
              UiGap.v(ctx.ui.spacing.xs),
              UiButton(
                label: 'Dismiss',
                variant: UiVariant.ghost,
                expand: true,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ],
          ),
        ),
      );
      return;
    }

    // Inline single-column post detail when tapping a post alert inside the
    // overlay without an external post-navigation callback or router host.
    // Discussion alerts (including discussion_shared, which carries both
    // discussion_id and post_id) always route to the Topic Discussion instead.
    final discId = item.discussionId;
    final pid = item.postId ??
        (item.targetKind == 'post' ? item.targetId : null);
    if (discId == null && pid != null && pid.isNotEmpty) {
      final post = widget.repository.feedPosts
          .where((p) => p.id == pid)
          .firstOrNull;
      if (widget.onOpenPost != null && post != null) {
        widget.onClose?.call();
        widget.onOpenPost!(post);
        return;
      }
      if (post != null) {
        if (mounted) setState(() => _inlinePost = post);
        return;
      }
    }

    // Delegate every other notification type through the unified router.
    final outcome = await NotificationRouter.instance.openItem(item);
    if (outcome == NotificationRouteOutcome.routed ||
        outcome == NotificationRouteOutcome.blockedEntitlement ||
        outcome == NotificationRouteOutcome.blockedRole) {
      widget.onClose?.call();
      return;
    }

    // Standalone fallback when no host is attached (e.g. isolated widget tests).
    if (discId != null && discId.isNotEmpty && widget.onOpenRef != null) {
      widget.onClose?.call();
      widget.onOpenRef!(
        AppLinkRef(
          kind: AppLinkKind.communityDiscussion,
          id: discId,
          title: item.title ?? 'Topic Discussion',
          isPublicContext: true,
        ),
      );
    } else if (item.actor != null &&
        item.type.isFollowAlert &&
        widget.onOpenAuthor != null) {
      widget.onClose?.call();
      widget.onOpenAuthor!(item.actor!);
    } else if (pid != null && pid.isNotEmpty && widget.onOpenRef != null) {
      widget.onClose?.call();
      widget.onOpenRef!(
        AppLinkRef(
          kind: AppLinkKind.communityPost,
          id: pid,
          title: item.title ?? 'Community post',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final post = _inlinePost;
    if (post != null) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 8, 8, 6),
            child: Row(
              children: [
                UiIconButton(
                  icon: Icons.arrow_back_rounded,
                  tooltip: 'Back to notifications',
                  size: UiSize.sm,
                  variant: UiVariant.ghost,
                  onPressed: () => setState(() => _inlinePost = null),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Post',
                    style: context.uiText.subheading.copyWith(
                      color: context.ui.colors.foreground,
                    ),
                  ),
                ),
                if (widget.onClose != null)
                  UiIconButton(
                    icon: Icons.close_rounded,
                    tooltip: 'Close',
                    size: UiSize.sm,
                    variant: UiVariant.ghost,
                    onPressed: widget.onClose,
                  ),
              ],
            ),
          ),
          const UiDivider(),
          Expanded(
            child: CommunityPostDetailView(
              post: post,
              repository: widget.repository,
              currentUser: widget.repository.currentAuthor,
              onBack: () => setState(() => _inlinePost = null),
              showHeader: false,
              forceSingleColumn: true,
            ),
          ),
        ],
      );
    }

    return AppNotificationsCenterBody(
      repository: widget.repository,
      compactHeader: true,
      bottomPadding: 20,
      onClose: widget.onClose,
      onOpenSettings: widget.onOpenNotificationSettings != null
          ? () {
              widget.onClose?.call();
              widget.onOpenNotificationSettings!();
            }
          : null,
      onItemTap: _handleItemTap,
    );
  }
}
