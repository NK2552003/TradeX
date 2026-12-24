import 'package:flutter/foundation.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/data/app_entitlements.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'notification_target.dart';

/// Describes what the user is currently viewing so foreground banners and
/// duplicate taps suppress cleanly (e.g. don't toast a DM while already inside
/// that exact conversation).
@immutable
class NotificationActiveContext {
  const NotificationActiveContext({
    this.destination,
    this.activeConversationId,
    this.activePostId,
    this.activeDiscussionId,
    this.activeLiveRoomId,
    this.activeTicker,
    this.isNotificationsCenterOpen = false,
  });

  final String? destination;
  final String? activeConversationId;
  final String? activePostId;
  final String? activeDiscussionId;
  final String? activeLiveRoomId;
  final String? activeTicker;
  final bool isNotificationsCenterOpen;

  NotificationActiveContext copyWith({
    String? destination,
    String? activeConversationId,
    String? activePostId,
    String? activeDiscussionId,
    bool clearActiveDiscussionId = false,
    String? activeLiveRoomId,
    String? activeTicker,
    bool? isNotificationsCenterOpen,
  }) {
    return NotificationActiveContext(
      destination: destination ?? this.destination,
      activeConversationId: activeConversationId ?? this.activeConversationId,
      activePostId: activePostId ?? this.activePostId,
      activeDiscussionId: clearActiveDiscussionId
          ? null
          : (activeDiscussionId ?? this.activeDiscussionId),
      activeLiveRoomId: activeLiveRoomId ?? this.activeLiveRoomId,
      activeTicker: activeTicker ?? this.activeTicker,
      isNotificationsCenterOpen:
          isNotificationsCenterOpen ?? this.isNotificationsCenterOpen,
    );
  }

  bool suppresses(NotificationTarget target) {
    if (isNotificationsCenterOpen) return true;
    return switch (target.kind) {
      NotificationTargetKind.conversation =>
        destination == 'messages' &&
            activeConversationId != null &&
            activeConversationId!.isNotEmpty &&
            activeConversationId == target.targetId,
      NotificationTargetKind.post =>
        activePostId != null &&
            activePostId!.isNotEmpty &&
            activePostId == target.targetId,
      NotificationTargetKind.discussion =>
        activeDiscussionId != null &&
            activeDiscussionId!.isNotEmpty &&
            activeDiscussionId == target.targetId,
      NotificationTargetKind.liveRoom =>
        activeLiveRoomId != null &&
            activeLiveRoomId!.isNotEmpty &&
            activeLiveRoomId == target.targetId,
      _ => false,
    };
  }
}

/// Host delegate bound by `AppScaffold` so [NotificationRouter] stays decoupled
/// from presentation widgets and easy to unit-test with fakes.
class NotificationRouterHost {
  const NotificationRouterHost({
    required this.isAuthenticated,
    required this.tier,
    required this.role,
    required this.onNavigateDestination,
    required this.onOpenPost,
    this.onOpenDiscussion,
    required this.onOpenProfile,
    required this.onOpenConversation,
    required this.onOpenLiveRoom,
    required this.onOpenTicker,
    required this.onOpenRecord,
    required this.onOpenReviewSheet,
    required this.onOpenMilestoneSheet,
    required this.onOpenSecuritySheet,
    required this.onOpenDigestSheet,
    required this.onOpenWhatsNewSheet,
    required this.onUpgradeRequired,
    required this.onAccessDenied,
    this.onMarkRead,
    this.onExternalRejected,
  });

  final bool Function() isAuthenticated;
  final AppTier Function() tier;
  final UserRole Function() role;
  final void Function(String destination) onNavigateDestination;
  final void Function(String postId, {String? commentId}) onOpenPost;
  final void Function(String discussionId, {String? replyId})? onOpenDiscussion;
  final void Function({String? userId, String? handle}) onOpenProfile;
  final void Function(String? conversationId) onOpenConversation;
  final void Function(String? roomId) onOpenLiveRoom;
  final void Function(String symbol) onOpenTicker;
  final void Function(NotificationTargetKind kind, String? recordId) onOpenRecord;
  final void Function(NotificationTarget target) onOpenReviewSheet;
  final void Function(NotificationTarget target) onOpenMilestoneSheet;
  final void Function(NotificationTarget target) onOpenSecuritySheet;
  final void Function(NotificationTarget target) onOpenDigestSheet;
  final void Function(NotificationTarget target) onOpenWhatsNewSheet;
  final void Function(AppEntitlement entitlement) onUpgradeRequired;
  final void Function(String reason) onAccessDenied;
  final Future<void> Function(String notificationId)? onMarkRead;
  final void Function()? onExternalRejected;
}

/// Outcome returned by [NotificationRouter.openTarget] for telemetry and tests.
enum NotificationRouteOutcome {
  routed,
  queuedForAuth,
  deduplicated,
  blockedEntitlement,
  blockedRole,
  rejectedExternal,
  noHost,
}

typedef NotificationRowFetcher = Future<Map<String, dynamic>?> Function(
  String notificationId,
);

/// Unified entry-point router for ALL 6 notification surfaces:
/// 1. Cold-start FCM (`getInitialMessage`)
/// 2. Background/resume FCM (`onMessageOpenedApp`)
/// 3. Local notification / quick action tap
/// 4. In-app glassmorphic live notification banner tap
/// 5. Web Push service-worker `notificationclick` postMessage
/// 6. Notification Center & overlay row tap
class NotificationRouter {
  NotificationRouter._();

  static final NotificationRouter instance = NotificationRouter._();

  static const Duration dedupWindow = Duration(seconds: 3);
  static const Duration authQueueTtl = Duration(minutes: 10);

  NotificationRouterHost? _host;
  NotificationActiveContext _activeContext = const NotificationActiveContext();
  NotificationTarget? _pendingAuthTarget;
  DateTime? _pendingAuthQueuedAt;
  String? _lastDedupKey;
  DateTime? _lastDedupAt;
  DateTime Function() _clock = () => DateTime.now().toUtc();
  NotificationRowFetcher? _rowFetcher;

  NotificationActiveContext get activeContext => _activeContext;
  NotificationTarget? get pendingAuthTarget => _pendingAuthTarget;
  bool get hasHost => _host != null;

  void attachHost(NotificationRouterHost host) {
    _host = host;
  }

  void detachHost(NotificationRouterHost host) {
    if (identical(_host, host)) {
      _host = null;
    }
  }

  void updateActiveContext(NotificationActiveContext context) {
    _activeContext = context;
  }

  /// Whether a live foreground banner should be suppressed because the user is
  /// already viewing the exact destination.
  bool shouldSuppressBanner(CommunityNotificationItem item) {
    final target = targetFromItem(item);
    return _activeContext.suppresses(target);
  }

  /// Converts a [CommunityNotificationItem] into a normalized
  /// [NotificationTarget].
  static NotificationTarget targetFromItem(CommunityNotificationItem item) {
    final payload = <String, dynamic>{
      ...item.data,
      'notification_id': item.id,
      'type': item.rawType ?? item.type.wireValue,
      if (item.category != null) 'category': item.category,
      if (item.targetKind != null) 'target_kind': item.targetKind,
      if (item.targetId != null) 'target_id': item.targetId,
      if (item.deepLink != null) 'deep_link': item.deepLink,
      if (item.discussionId != null) 'discussion_id': item.discussionId,
      if (item.postId != null) 'post_id': item.postId,
      if (item.actor?.id != null && item.actor!.id.isNotEmpty)
        'actor_id': item.actor!.id,
      if (item.actor?.handle != null) 'actor_handle': item.actor!.handle,
      if (item.title != null) 'title': item.title,
      if (item.body != null) 'body': item.body,
    };
    final target = NotificationTarget.fromPayload(payload);
    final bool missingTargetId =
        target.targetId == null || target.targetId!.isEmpty;
    if (item.actor != null &&
        ((target.kind == NotificationTargetKind.profile && missingTargetId) ||
            (target.kind == NotificationTargetKind.post && missingTargetId) ||
            target.kind == NotificationTargetKind.notifications ||
            target.kind == NotificationTargetKind.unknown)) {
      return NotificationTarget(
        kind: NotificationTargetKind.profile,
        targetId: item.actor!.id,
        handle: item.actor!.handle,
        notificationId: item.id,
        rawType: target.rawType,
        category: target.category,
        title: item.title,
        body: item.body,
        deepLink: target.deepLink,
      );
    }
    return target;
  }

  /// Resolves an arbitrary push/local payload map (hydrating authoritative row
  /// fields via RLS when only `notification_id` is supplied).
  Future<NotificationRouteOutcome> openPayload(
    Map<String, dynamic> payload, {
    bool skipDedup = false,
  }) async {
    var target = NotificationTarget.fromPayload(payload);
    if (target.notificationId != null &&
        target.notificationId!.isNotEmpty &&
        (target.kind == NotificationTargetKind.notifications ||
            target.kind == NotificationTargetKind.unknown) &&
        !target.isExternalRejected) {
      final hydrated = await _hydrateById(target.notificationId!);
      if (hydrated != null) {
        target = hydrated;
      }
    }
    return openTarget(target, skipDedup: skipDedup);
  }

  /// Opens a verified notification row directly from the Notification Center or
  /// foreground banner.
  Future<NotificationRouteOutcome> openItem(
    CommunityNotificationItem item, {
    bool skipDedup = false,
  }) {
    return openTarget(targetFromItem(item), skipDedup: skipDedup);
  }

  /// Resolves a notification by ID (e.g. `/open/notification/<id>`).
  Future<NotificationRouteOutcome> openById(String notificationId) async {
    final trimmed = notificationId.trim();
    if (trimmed.isEmpty) {
      return openTarget(
        const NotificationTarget(kind: NotificationTargetKind.notifications),
      );
    }
    final hydrated = await _hydrateById(trimmed);
    return openTarget(
      hydrated ??
          NotificationTarget(
            kind: NotificationTargetKind.notifications,
            notificationId: trimmed,
          ),
    );
  }

  Future<NotificationTarget?> _hydrateById(String notificationId) async {
    final host = _host;
    if (host != null && !host.isAuthenticated()) return null;
    try {
      final fetcher = _rowFetcher ?? _defaultFetchRow;
      final row = await fetcher(notificationId);
      if (row == null || row.isEmpty) return null;
      final data = row['data'] is Map<String, dynamic>
          ? row['data'] as Map<String, dynamic>
          : const <String, dynamic>{};
      return NotificationTarget.fromPayload(<String, dynamic>{
        ...data,
        'notification_id': row['id']?.toString() ?? notificationId,
        'type': row['type'],
        'category': row['category'],
        'target_kind': row['target_kind'],
        'target_id': row['target_id'],
        'deep_link': row['deep_link'],
        'title': row['title'],
        'body': row['body'],
      });
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>?> _defaultFetchRow(
    String notificationId,
  ) async {
    final client = SupabaseConfig.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) return null;
    return await client
        .from('notifications')
        .select('id,type,category,target_kind,target_id,deep_link,title,body,data')
        .eq('id', notificationId)
        .eq('user_id', user.id)
        .maybeSingle();
  }

  Future<NotificationRouteOutcome> openTarget(
    NotificationTarget target, {
    bool skipDedup = false,
  }) async {
    final now = _clock();
    if (!skipDedup &&
        _lastDedupKey == target.dedupKey &&
        _lastDedupAt != null &&
        now.difference(_lastDedupAt!) < dedupWindow) {
      return NotificationRouteOutcome.deduplicated;
    }

    final host = _host;
    if (host == null) {
      _queuePending(target, now);
      return NotificationRouteOutcome.noHost;
    }

    if (!host.isAuthenticated()) {
      _queuePending(target, now);
      return NotificationRouteOutcome.queuedForAuth;
    }

    if (target.isExternalRejected) {
      _recordDedup(target.dedupKey, now);
      host.onExternalRejected?.call();
      return NotificationRouteOutcome.rejectedExternal;
    }

    final tier = host.tier();
    final role = host.role();
    final isAdmin = role == UserRole.userAdmin;

    // 1. Role guard — never route non-admin users into admin console surfaces.
    if (target.kind == NotificationTargetKind.admin && !isAdmin) {
      _recordDedup(target.dedupKey, now);
      host.onAccessDenied('Admin access is required to open that notification.');
      return NotificationRouteOutcome.blockedRole;
    }

    // 2. Entitlement guards — strictly enforce Free vs Basic/Pro BEFORE
    // navigating or mounting paid screens.
    if (target.kind == NotificationTargetKind.conversation &&
        !isAdmin &&
        !AppEntitlement.messages.allows(tier)) {
      _recordDedup(target.dedupKey, now);
      _optimisticMarkRead(host, target.notificationId);
      host.onUpgradeRequired(AppEntitlement.messages);
      return NotificationRouteOutcome.blockedEntitlement;
    }

    if ((target.kind == NotificationTargetKind.ticker ||
            target.kind == NotificationTargetKind.market) &&
        !isAdmin &&
        !AppEntitlement.marketIntelligence.allows(tier)) {
      _recordDedup(target.dedupKey, now);
      _optimisticMarkRead(host, target.notificationId);
      host.onUpgradeRequired(AppEntitlement.marketIntelligence);
      return NotificationRouteOutcome.blockedEntitlement;
    }

    _recordDedup(target.dedupKey, now);
    _optimisticMarkRead(host, target.notificationId);

    switch (target.kind) {
      case NotificationTargetKind.post:
        if (target.targetId != null && target.targetId!.isNotEmpty) {
          host.onOpenPost(target.targetId!, commentId: target.commentId);
        } else {
          host.onNavigateDestination('community_feed');
        }
      case NotificationTargetKind.discussion:
        if (target.targetId != null &&
            target.targetId!.isNotEmpty &&
            host.onOpenDiscussion != null) {
          host.onOpenDiscussion!(target.targetId!, replyId: target.commentId);
        } else {
          host.onNavigateDestination('community_discussions');
        }
      case NotificationTargetKind.profile:
        if ((target.targetId != null && target.targetId!.isNotEmpty) ||
            (target.handle != null && target.handle!.isNotEmpty)) {
          host.onOpenProfile(userId: target.targetId, handle: target.handle);
        } else {
          host.onNavigateDestination('community_feed');
        }
      case NotificationTargetKind.liveRoom:
        host.onOpenLiveRoom(target.targetId);
      case NotificationTargetKind.conversation:
        host.onOpenConversation(target.targetId);
      case NotificationTargetKind.ticker:
        final sym = target.symbol ?? target.targetId;
        if (sym != null && sym.isNotEmpty) {
          host.onOpenTicker(sym);
        } else {
          host.onNavigateDestination('market');
        }
      case NotificationTargetKind.market:
        host.onNavigateDestination('market');
      case NotificationTargetKind.journal:
        host.onOpenRecord(NotificationTargetKind.journal, target.targetId);
      case NotificationTargetKind.note:
        host.onOpenRecord(NotificationTargetKind.note, target.targetId);
      case NotificationTargetKind.strategy:
        host.onOpenRecord(NotificationTargetKind.strategy, target.targetId);
      case NotificationTargetKind.aiCopilot:
        host.onNavigateDestination('ai_copilot');
      case NotificationTargetKind.billing:
        host.onNavigateDestination('settings_billing');
      case NotificationTargetKind.affiliate:
        host.onNavigateDestination('affiliate_application');
      case NotificationTargetKind.privacyExport:
        host.onNavigateDestination('settings_privacy');
      case NotificationTargetKind.security:
        host.onOpenSecuritySheet(target);
      case NotificationTargetKind.admin:
        host.onNavigateDestination('admin_console');
      case NotificationTargetKind.appReview:
        host.onOpenReviewSheet(target);
      case NotificationTargetKind.milestone:
        host.onOpenMilestoneSheet(target);
      case NotificationTargetKind.followerDigest:
        host.onOpenDigestSheet(target);
      case NotificationTargetKind.whatsNew:
        host.onOpenWhatsNewSheet(target);
      case NotificationTargetKind.workspace:
        host.onNavigateDestination('workspace');
      case NotificationTargetKind.notifications:
      case NotificationTargetKind.unknown:
        host.onNavigateDestination('notifications');
    }

    return NotificationRouteOutcome.routed;
  }

  /// Replays a notification queued prior to sign-in if still within the 10-min
  /// TTL window.
  Future<NotificationRouteOutcome?> replayPendingIfEligible() async {
    final pending = _pendingAuthTarget;
    final queuedAt = _pendingAuthQueuedAt;
    if (pending == null || queuedAt == null) return null;
    final host = _host;
    if (host == null || !host.isAuthenticated()) return null;
    _pendingAuthTarget = null;
    _pendingAuthQueuedAt = null;
    if (_clock().difference(queuedAt) > authQueueTtl) {
      return null;
    }
    if (pending.notificationId != null &&
        pending.notificationId!.isNotEmpty &&
        pending.kind == NotificationTargetKind.notifications) {
      final hydrated = await _hydrateById(pending.notificationId!);
      if (hydrated != null) {
        return openTarget(hydrated, skipDedup: true);
      }
    }
    return openTarget(pending, skipDedup: true);
  }

  /// Clears queued targets and dedup state on sign-out so User A's pending
  /// notification can never open in User B's session.
  void clearForSignOut() {
    _pendingAuthTarget = null;
    _pendingAuthQueuedAt = null;
    _lastDedupKey = null;
    _lastDedupAt = null;
    _activeContext = const NotificationActiveContext();
  }

  void _queuePending(NotificationTarget target, DateTime now) {
    _pendingAuthTarget = target;
    _pendingAuthQueuedAt = now;
  }

  void _recordDedup(String key, DateTime now) {
    _lastDedupKey = key;
    _lastDedupAt = now;
  }

  void _optimisticMarkRead(NotificationRouterHost host, String? notificationId) {
    if (notificationId == null || notificationId.isEmpty) return;
    host.onMarkRead?.call(notificationId).catchError((Object _) {});
  }

  @visibleForTesting
  void configureForTest({
    DateTime Function()? clock,
    NotificationRowFetcher? rowFetcher,
  }) {
    if (clock != null) _clock = clock;
    _rowFetcher = rowFetcher;
  }

  @visibleForTesting
  void resetForTest() {
    _host = null;
    _rowFetcher = null;
    _clock = () => DateTime.now().toUtc();
    clearForSignOut();
  }
}
