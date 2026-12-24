import 'package:flutter/foundation.dart';

/// Canonical deep-link target kinds emitted by database notification triggers,
/// `push-dispatch`, local reminders, and `/open/...` universal links.
enum NotificationTargetKind {
  post,
  discussion,
  profile,
  liveRoom,
  conversation,
  ticker,
  market,
  journal,
  note,
  strategy,
  aiCopilot,
  billing,
  affiliate,
  privacyExport,
  security,
  admin,
  appReview,
  milestone,
  followerDigest,
  whatsNew,
  notifications,
  workspace,
  unknown,
}

/// Allowed web origins matching AGENTS.md §6 CORS/Universal Link allowlist.
const Set<String> kAllowedNotificationOrigins = <String>{
  'https://alphajournal.in',
  'https://www.alphajournal.in',
  'https://app.alphajournal.in',
  'https://community.alphajournal.in',
  'https://affiliate.alphajournal.in',
  'https://admin.alphajournal.in',
};

/// Normalized, verified notification routing target.
@immutable
class NotificationTarget {
  const NotificationTarget({
    required this.kind,
    this.targetId,
    this.notificationId,
    this.rawType,
    this.category,
    this.title,
    this.body,
    this.deepLink,
    this.handle,
    this.symbol,
    this.commentId,
    this.isExternalRejected = false,
  });

  final NotificationTargetKind kind;
  final String? targetId;
  final String? notificationId;
  final String? rawType;
  final String? category;
  final String? title;
  final String? body;
  final Uri? deepLink;
  final String? handle;
  final String? symbol;
  final String? commentId;
  final bool isExternalRejected;

  /// Canonical deduplication fingerprint used to drop duplicate taps within 3s.
  String get dedupKey {
    if (notificationId != null && notificationId!.isNotEmpty) {
      return 'nid:$notificationId';
    }
    return '${kind.name}:${targetId ?? symbol ?? handle ?? deepLink?.path ?? ''}';
  }

  /// Parses & validates an incoming URL against the 6 approved HTTPS origins
  /// or the native `alphajournal://` scheme. Returns `null` if invalid or
  /// pointing to an untrusted external origin.
  static Uri? parseAllowedUri(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https') {
      if (uri.userInfo.isNotEmpty) return null;
      final origin = 'https://${uri.host.toLowerCase()}${uri.hasPort ? ':${uri.port}' : ''}';
      if (kAllowedNotificationOrigins.contains(origin)) return uri;
      return null;
    }
    if (scheme == 'alphajournal') {
      return uri;
    }
    // Allow app-relative paths such as `/community/post/<id>` or `/open/review`.
    if (!uri.hasScheme && trimmed.startsWith('/') && !trimmed.startsWith('//')) {
      return Uri.tryParse('https://app.alphajournal.in$trimmed');
    }
    return null;
  }

  /// Parses a wire `target_kind` string to [NotificationTargetKind].
  static NotificationTargetKind parseKind(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    return switch (normalized) {
      'post' || 'community_post' || 'poll' || 'article' || 'setup' =>
        NotificationTargetKind.post,
      'community_discussion' || 'discussion' || 'discussions' =>
        NotificationTargetKind.discussion,
      'profile' || 'user' || 'trader' => NotificationTargetKind.profile,
      'live_room' || 'live' || 'room' => NotificationTargetKind.liveRoom,
      'conversation' || 'message' || 'thread' || 'chat' =>
        NotificationTargetKind.conversation,
      'ticker' || 'symbol' || 'price_alert' || 'stock' || 'asset' =>
        NotificationTargetKind.ticker,
      'market' || 'market_brief' || 'markets' => NotificationTargetKind.market,
      'journal' || 'journal_entry' || 'trade' => NotificationTargetKind.journal,
      'note' || 'notes' || 'trader_note' => NotificationTargetKind.note,
      'strategy' || 'strategies' => NotificationTargetKind.strategy,
      'ai' || 'ai_copilot' || 'copilot' => NotificationTargetKind.aiCopilot,
      'billing' || 'subscription' || 'settings_billing' =>
        NotificationTargetKind.billing,
      'affiliate' || 'partner' || 'payout' => NotificationTargetKind.affiliate,
      'privacy_export' || 'export' || 'data_export' =>
        NotificationTargetKind.privacyExport,
      'security' || 'settings_security' => NotificationTargetKind.security,
      'admin' || 'admin_console' || 'affiliate_review' || 'admin_review' =>
        NotificationTargetKind.admin,
      'app_review' || 'review' => NotificationTargetKind.appReview,
      'milestone' => NotificationTargetKind.milestone,
      'follower_digest' || 'digest' => NotificationTargetKind.followerDigest,
      'whats_new' || 'release_notes' => NotificationTargetKind.whatsNew,
      'notifications' || 'notification' => NotificationTargetKind.notifications,
      'workspace' || 'home' || 'dashboard' => NotificationTargetKind.workspace,
      _ => NotificationTargetKind.unknown,
    };
  }

  /// Infers a [NotificationTarget] from a push/local payload map.
  factory NotificationTarget.fromPayload(Map<String, dynamic> payload) {
    final rawLink =
        payload['deep_link']?.toString() ?? payload['url']?.toString();
    Uri? safeUri;
    bool externalRejected = false;
    if (rawLink != null && rawLink.trim().isNotEmpty) {
      safeUri = parseAllowedUri(rawLink);
      if (safeUri == null) {
        externalRejected = true;
      }
    }

    final notificationId =
        payload['notification_id']?.toString().trim().isNotEmpty == true
            ? payload['notification_id']?.toString().trim()
            : (payload['id']?.toString().trim().isNotEmpty == true
                  ? payload['id']?.toString().trim()
                  : null);
    final rawType = payload['type']?.toString().trim().toLowerCase();
    final category = payload['category']?.toString().trim().toLowerCase();
    final explicitKind = parseKind(payload['target_kind']?.toString());
    final rawTargetId = payload['target_id']?.toString().trim();
    final actorId = payload['actor_id']?.toString().trim();
    final discussionId = payload['discussion_id']?.toString().trim();
    final postId = payload['post_id']?.toString().trim();
    final conversationId = payload['conversation_id']?.toString().trim();
    final roomId = payload['room_id']?.toString().trim();
    final symbol = payload['symbol']?.toString().trim();
    final rawHandle =
        payload['handle']?.toString().trim() ??
        payload['actor_handle']?.toString().trim();
    final handle = rawHandle?.replaceFirst(RegExp(r'^@+'), '');
    final commentId =
        payload['comment_id']?.toString().trim() ??
        payload['reply_id']?.toString().trim();
    final title = payload['title']?.toString();
    final body = payload['body']?.toString();

    if (externalRejected && explicitKind == NotificationTargetKind.unknown) {
      return NotificationTarget(
        kind: NotificationTargetKind.notifications,
        notificationId: notificationId,
        rawType: rawType,
        category: category,
        title: title,
        body: body,
        isExternalRejected: true,
      );
    }

    if (explicitKind != NotificationTargetKind.unknown) {
      final preferredFallback = explicitKind == NotificationTargetKind.discussion
          ? (discussionId?.isNotEmpty == true ? discussionId : postId)
          : explicitKind == NotificationTargetKind.profile
              ? (actorId?.isNotEmpty == true ? actorId : null)
              : (postId?.isNotEmpty == true
                    ? postId
                    : (discussionId ?? conversationId ?? roomId));
      return NotificationTarget(
        kind: explicitKind,
        targetId: rawTargetId?.isNotEmpty == true
            ? rawTargetId
            : preferredFallback,
        notificationId: notificationId,
        rawType: rawType,
        category: category,
        title: title,
        body: body,
        deepLink: safeUri,
        handle: handle,
        symbol: symbol ??
            (explicitKind == NotificationTargetKind.ticker ? rawTargetId : null),
        commentId: commentId,
        isExternalRejected: externalRejected,
      );
    }

    // Try deriving target from the verified deep link path.
    if (safeUri != null) {
      final fromUri = NotificationTarget.fromUri(
        safeUri,
        notificationId: notificationId,
        rawType: rawType,
        category: category,
        title: title,
        body: body,
      );
      if (fromUri != null && fromUri.kind != NotificationTargetKind.unknown) {
        return fromUri;
      }
    }

    // Infer from notification type/category.
    var inferred = inferKindFromType(rawType, category);
    if (inferred == NotificationTargetKind.notifications ||
        inferred == NotificationTargetKind.unknown) {
      if (discussionId?.isNotEmpty == true) {
        inferred = NotificationTargetKind.discussion;
      } else if (postId?.isNotEmpty == true) {
        inferred = NotificationTargetKind.post;
      } else if (conversationId?.isNotEmpty == true) {
        inferred = NotificationTargetKind.conversation;
      } else if (roomId?.isNotEmpty == true) {
        inferred = NotificationTargetKind.liveRoom;
      } else if (symbol?.isNotEmpty == true) {
        inferred = NotificationTargetKind.ticker;
      } else if (actorId?.isNotEmpty == true || handle?.isNotEmpty == true) {
        inferred = NotificationTargetKind.profile;
      }
    }
    final inferredFallback = inferred == NotificationTargetKind.discussion
        ? (discussionId?.isNotEmpty == true ? discussionId : postId)
        : inferred == NotificationTargetKind.profile
            ? (actorId?.isNotEmpty == true ? actorId : null)
            : (postId?.isNotEmpty == true
                  ? postId
                  : (discussionId ?? conversationId ?? roomId));
    return NotificationTarget(
      kind: inferred,
      targetId: rawTargetId?.isNotEmpty == true
          ? rawTargetId
          : inferredFallback,
      notificationId: notificationId,
      rawType: rawType,
      category: category,
      title: title,
      body: body,
      deepLink: safeUri,
      handle: handle,
      symbol: symbol,
      commentId: commentId,
      isExternalRejected: externalRejected,
    );
  }

  /// Derives a [NotificationTarget] from an allowlisted HTTPS or
  /// `alphajournal://` URI.
  static NotificationTarget? fromUri(
    Uri uri, {
    String? notificationId,
    String? rawType,
    String? category,
    String? title,
    String? body,
  }) {
    final segments = uri.scheme == 'alphajournal'
        ? <String>[
            if (uri.host.isNotEmpty) uri.host,
            ...uri.pathSegments.where((s) => s.isNotEmpty),
          ]
        : uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return null;

    final first = segments[0].toLowerCase();
    if (first == 'open' && segments.length >= 2) {
      final second = segments[1].toLowerCase();
      final third = segments.length >= 3 ? segments[2] : null;
      if (second == 'notification' && third != null && third.isNotEmpty) {
        return NotificationTarget(
          kind: NotificationTargetKind.notifications,
          notificationId: third,
          rawType: rawType,
          category: category,
          title: title,
          body: body,
          deepLink: uri,
        );
      }
      if (second == 'review') {
        return NotificationTarget(
          kind: NotificationTargetKind.appReview,
          notificationId: notificationId,
          rawType: rawType ?? 'experience_checkin_2h',
          category: category,
          title: title,
          body: body,
          deepLink: uri,
        );
      }
      final kind = parseKind(second);
      if (kind != NotificationTargetKind.unknown) {
        return NotificationTarget(
          kind: kind,
          targetId: third,
          notificationId: notificationId,
          rawType: rawType,
          category: category,
          title: title,
          body: body,
          deepLink: uri,
          symbol: kind == NotificationTargetKind.ticker ? third : null,
          handle: kind == NotificationTargetKind.profile
              ? third?.replaceFirst(RegExp(r'^@+'), '')
              : null,
        );
      }
    }

    if (segments[0].startsWith('@') && segments[0].length > 1) {
      return NotificationTarget(
        kind: NotificationTargetKind.profile,
        handle: segments[0].substring(1),
        notificationId: notificationId,
        deepLink: uri,
      );
    }

    if ((first == 'p' || first == 'post' || first == 'posts') &&
        segments.length >= 2) {
      return NotificationTarget(
        kind: NotificationTargetKind.post,
        targetId: segments[1],
        commentId: uri.queryParameters['comment'],
        notificationId: notificationId,
        deepLink: uri,
      );
    }

    if (first == 'community' && segments.length >= 3 && segments[1] == 'post') {
      return NotificationTarget(
        kind: NotificationTargetKind.post,
        targetId: segments[2],
        commentId: uri.queryParameters['comment'],
        notificationId: notificationId,
        deepLink: uri,
      );
    }

    if ((first == 'discussion' || first == 'discussions') &&
        segments.length >= 2) {
      return NotificationTarget(
        kind: NotificationTargetKind.discussion,
        targetId: segments[1],
        commentId: uri.queryParameters['reply'],
        notificationId: notificationId,
        deepLink: uri,
      );
    }

    if (first == 'community_discussions' ||
        (first == 'community' &&
            segments.length >= 2 &&
            (segments[1] == 'discussion' || segments[1] == 'discussions'))) {
      return NotificationTarget(
        kind: NotificationTargetKind.discussion,
        targetId: segments.length >= 3 ? segments[2] : null,
        commentId: uri.queryParameters['reply'],
        notificationId: notificationId,
        deepLink: uri,
      );
    }

    if (first == 'community_live' ||
        (first == 'community' &&
            segments.length >= 2 &&
            segments[1] == 'live')) {
      return NotificationTarget(
        kind: NotificationTargetKind.liveRoom,
        targetId: segments.length >= 3 ? segments[2] : uri.queryParameters['room'],
        notificationId: notificationId,
        deepLink: uri,
      );
    }

    if (first == 'messages' || first == 'message' || first == 'thread') {
      return NotificationTarget(
        kind: NotificationTargetKind.conversation,
        targetId: segments.length >= 2
            ? segments[1]
            : uri.queryParameters['thread'],
        notificationId: notificationId,
        deepLink: uri,
      );
    }

    if (first == 'market' || first.startsWith('market_')) {
      final sym = segments.length >= 2
          ? segments[1]
          : uri.queryParameters['symbol'];
      return NotificationTarget(
        kind: sym != null && sym.isNotEmpty
            ? NotificationTargetKind.ticker
            : NotificationTargetKind.market,
        targetId: sym,
        symbol: sym,
        notificationId: notificationId,
        deepLink: uri,
      );
    }

    if (first == 'journal') {
      return NotificationTarget(
        kind: NotificationTargetKind.journal,
        targetId: segments.length >= 2 ? segments[1] : null,
        notificationId: notificationId,
        deepLink: uri,
      );
    }
    if (first == 'note' || first == 'notes') {
      return NotificationTarget(
        kind: NotificationTargetKind.note,
        targetId: segments.length >= 2 ? segments[1] : null,
        notificationId: notificationId,
        deepLink: uri,
      );
    }
    if (first == 'strategy' || first == 'strategies') {
      return NotificationTarget(
        kind: NotificationTargetKind.strategy,
        targetId: segments.length >= 2 ? segments[1] : null,
        notificationId: notificationId,
        deepLink: uri,
      );
    }
    if (first == 'ai' || first == 'copilot' || first == 'ai_copilot') {
      return NotificationTarget(
        kind: NotificationTargetKind.aiCopilot,
        notificationId: notificationId,
        deepLink: uri,
      );
    }
    if (first == 'settings_billing') {
      return NotificationTarget(
        kind: NotificationTargetKind.billing,
        notificationId: notificationId,
        deepLink: uri,
      );
    }
    if (first == 'settings_security') {
      return NotificationTarget(
        kind: NotificationTargetKind.security,
        notificationId: notificationId,
        deepLink: uri,
      );
    }
    if (first == 'settings_privacy') {
      return NotificationTarget(
        kind: NotificationTargetKind.privacyExport,
        notificationId: notificationId,
        deepLink: uri,
      );
    }
    if (first.startsWith('affiliate_') && first != 'affiliate_reviews' ||
        first == 'referrals' ||
        first == 'payouts') {
      return NotificationTarget(
        kind: NotificationTargetKind.affiliate,
        notificationId: notificationId,
        deepLink: uri,
      );
    }
    if (first == 'admin_console' ||
        first == 'affiliate_reviews' ||
        first.startsWith('admin_') ||
        first.startsWith('org_')) {
      return NotificationTarget(
        kind: NotificationTargetKind.admin,
        notificationId: notificationId,
        deepLink: uri,
      );
    }
    if (first == 'notifications') {
      return NotificationTarget(
        kind: NotificationTargetKind.notifications,
        notificationId: notificationId,
        deepLink: uri,
      );
    }
    if (first == 'workspace') {
      return NotificationTarget(
        kind: NotificationTargetKind.workspace,
        notificationId: notificationId,
        deepLink: uri,
      );
    }
    return null;
  }

  static NotificationTargetKind inferKindFromType(
    String? rawType,
    String? category,
  ) {
    final t = (rawType ?? '').toLowerCase();
    final c = (category ?? '').toLowerCase();
    if (c == 'security' ||
        t == 'security' ||
        t == 'security_login' ||
        t == 'password_changed' ||
        t == 'e2ee_reset') {
      return NotificationTargetKind.security;
    }
    if (t == 'export_ready') return NotificationTargetKind.privacyExport;
    if (t == 'message' ||
        t == 'message_request' ||
        t == 'group_added' ||
        t == 'group_renamed' ||
        t == 'message_reaction' ||
        c == 'message') {
      return NotificationTargetKind.conversation;
    }
    if (t.startsWith('live_room_')) return NotificationTargetKind.liveRoom;
    if (t == 'follow' || t == 'follow_back' || t == 'follow_request') {
      return NotificationTargetKind.profile;
    }
    if (t == 'follower_note') return NotificationTargetKind.note;
    if (t == 'follower_journal') return NotificationTargetKind.journal;
    if (t == 'follower_strategy') return NotificationTargetKind.strategy;
    if (t == 'discussion_reply' ||
        t == 'discussion_accepted_answer' ||
        t == 'discussion_mention' ||
        t == 'discussion_shared' ||
        t.startsWith('discussion_')) {
      return NotificationTargetKind.discussion;
    }
    if (t == 'like' ||
        t == 'comment' ||
        t == 'reply' ||
        t == 'repost' ||
        t == 'mention' ||
        t == 'poll_ended' ||
        t == 'record_comment' ||
        t == 'record_reply' ||
        t == 'record_like' ||
        (t.startsWith('follower_') && t != 'follower_milestone')) {
      return NotificationTargetKind.post;
    }
    if (t == 'price_alert' ||
        t == 'watchlist_mover' ||
        t == 'volume_spike' ||
        t == 'signal' ||
        t == 'margin_alert') {
      return NotificationTargetKind.ticker;
    }
    if (t == 'market_brief' || t == 'ticker_news') {
      return NotificationTargetKind.market;
    }
    if (t == 'trade_execution' ||
        t == 'pre_market_reminder' ||
        t == 'post_market_reminder' ||
        t == 'streak_saver' ||
        t == 'discipline_nudge') {
      return NotificationTargetKind.journal;
    }
    if (t == 'weekly_reflection_reminder') return NotificationTargetKind.note;
    if (t.startsWith('ai_')) return NotificationTargetKind.aiCopilot;
    if (c == 'billing' ||
        t.startsWith('subscription_') ||
        t == 'payment_failed' ||
        t == 'badge_revoked') {
      return NotificationTargetKind.billing;
    }
    if (c == 'affiliate' || t.startsWith('affiliate_')) {
      return NotificationTargetKind.affiliate;
    }
    if (c == 'admin' || t.startsWith('admin_')) {
      return NotificationTargetKind.admin;
    }
    if (t.startsWith('experience_checkin') || t == 'review_resolved') {
      return NotificationTargetKind.appReview;
    }
    if (t.endsWith('_milestone')) return NotificationTargetKind.milestone;
    if (t == 'follower_digest') return NotificationTargetKind.followerDigest;
    return NotificationTargetKind.notifications;
  }
}
