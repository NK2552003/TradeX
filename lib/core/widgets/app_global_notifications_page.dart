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
    final outcome = await NotificationRouter.instance.openItem(item);
    if (outcome == NotificationRouteOutcome.noHost) {
      await widget.repository.markNotificationRead(item.id);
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
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: AppNotificationsCenterBody(
          repository: widget.repository,
          bottomPadding: dockInset + 20,
          onOpenSettings: _openSettings,
          onItemTap: _handleItemTap,
        ),
      ),
    );
  }
}
