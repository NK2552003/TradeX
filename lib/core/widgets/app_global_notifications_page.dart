import 'dart:async' show unawaited;

import 'package:flutter/material.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/notifications/notification_router.dart';
import 'package:alphajournal/features/community/community.dart';
import 'package:alphajournal/features/settings/presentation/pages/shared/notifications_settings_page.dart';

/// Unified Global Notification Center page opened from the `/notifications`
/// route or top navigation bar.
///
/// Backed exclusively by real Supabase `public.notifications` rows via
/// [AppNotificationsCenterBody] and routed via [NotificationRouter].
class AppGlobalNotificationsPage extends StatefulWidget {
  const AppGlobalNotificationsPage({
    super.key,
    required this.repository,
    required this.currentUser,
    this.onOpenRef,
    this.onNavigateToCommunity,
    this.onSubpageChanged,
    this.onOpenSettings,
  });

  final CommunityRepository repository;
  final AppTrader currentUser;
  final void Function(AppLinkRef ref)? onOpenRef;
  final VoidCallback? onNavigateToCommunity;
  final void Function(String? title, IconData? icon, VoidCallback? onBack)?
  onSubpageChanged;
  final VoidCallback? onOpenSettings;

  @override
  State<AppGlobalNotificationsPage> createState() =>
      _AppGlobalNotificationsPageState();
}

class _AppGlobalNotificationsPageState
    extends State<AppGlobalNotificationsPage> {
  bool _showingSettings = false;

  void _openSettings() {
    if (widget.onOpenSettings != null) {
      widget.onOpenSettings!();
      return;
    }
    setState(() => _showingSettings = true);
    widget.onSubpageChanged?.call(
      'Notification settings',
      Icons.tune_rounded,
      _closeSettings,
    );
  }

  void _closeSettings() {
    if (!mounted) return;
    setState(() => _showingSettings = false);
    widget.onSubpageChanged?.call(null, null, null);
  }

  Future<void> _handleItemTap(CommunityNotificationItem item) async {
    if (!item.read) {
      unawaited(widget.repository.markNotificationRead(item.id));
    }
    final outcome = await NotificationRouter.instance.openItem(
      item,
      skipDedup: true,
    );
    if (outcome == NotificationRouteOutcome.noHost) {
      final discId = item.discussionId;
      if (discId != null && discId.isNotEmpty) {
        widget.onOpenRef?.call(
          AppLinkRef(
            kind: AppLinkKind.communityDiscussion,
            id: discId,
            title: item.title ?? 'Topic Discussion',
            isPublicContext: true,
          ),
        );
      } else if (item.postId != null && item.postId!.isNotEmpty) {
        widget.onOpenRef?.call(
          AppLinkRef(
            kind: AppLinkKind.communityPost,
            id: item.postId!,
            title: item.title ?? 'Community post',
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_showingSettings) {
      return const NotificationsSettingsPage();
    }
    final double dockInset = AppMobileDockMetrics.bottomClearance(context);
    final theme = context.ui;
    return ColoredBox(
      color: theme.colors.background,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: context.sz(760)),
          child: AppNotificationsCenterBody(
            repository: widget.repository,
            bottomPadding: dockInset + context.sp(theme.spacing.lg),
            onOpenSettings: _openSettings,
            onItemTap: _handleItemTap,
          ),
        ),
      ),
    );
  }
}
