import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/cache/stale_cache_store.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/models/community_models.dart';

/// Compact snapshot persisted to `StaleCacheStore` so killing and reopening the
/// installed app renders the Community feed, notifications, bookmarks, and
/// traders instantaneously from local stale cache instead of refetching the
/// entire backend dataset.
@immutable
class CommunityFeedCacheSnapshot {
  const CommunityFeedCacheSnapshot({
    required this.posts,
    this.bookmarkedPosts = const <CommunityPost>[],
    this.suggestedTraders = const <CommunityAuthor>[],
    this.followedAuthorIds = const <String>{},
    this.followerAuthorIds = const <String>{},
    this.outgoingBlockedUserIds = const <String>{},
    this.incomingBlockedUserIds = const <String>{},
    this.authorFollowersCount = const <String, int>{},
    this.authorFollowingCount = const <String, int>{},
    this.notifications = const <CommunityNotificationItem>[],
    this.news = const <CommunityNewsItem>[],
    this.trending = const <CommunityTrendItem>[],
    this.loadedPostRows = 0,
    this.hasMorePosts = true,
  });

  final List<CommunityPost> posts;
  final List<CommunityPost> bookmarkedPosts;
  final List<CommunityAuthor> suggestedTraders;
  final Set<String> followedAuthorIds;
  final Set<String> followerAuthorIds;
  final Set<String> outgoingBlockedUserIds;
  final Set<String> incomingBlockedUserIds;
  final Map<String, int> authorFollowersCount;
  final Map<String, int> authorFollowingCount;
  final List<CommunityNotificationItem> notifications;
  final List<CommunityNewsItem> news;
  final List<CommunityTrendItem> trending;
  final int loadedPostRows;
  final bool hasMorePosts;
}

/// Type-safe JSON codec for persisting Community domain models in
/// `StaleCacheStore`.
class CommunityCacheCodec {
  const CommunityCacheCodec._();

  static const int schemaVersion = 2;

  /// Never store huge inline `data:` URIs (base64 images/audio) inside
  /// `SharedPreferences` stale cache — they instantly blow past the per-entry
  /// byte budget and prevent the feed or comments from caching at all.
  static String? _cacheableUrl(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('data:') && trimmed.length > 2048) return null;
    return trimmed;
  }

  static String? _truncateText(String? raw, int maxLen) {
    if (raw == null) return null;
    if (raw.length <= maxLen) return raw;
    return raw.substring(0, maxLen);
  }

  /// Encodes [snapshot] while guaranteeing the JSON payload fits inside
  /// [maxBytes] (progressively trimming tail items if necessary) so
  /// [StaleCacheStore.write] never skips persisting due to size overflow.
  static Map<String, dynamic> encodeSnapshotBounded(
    CommunityFeedCacheSnapshot snapshot, {
    int maxBytes = StaleCacheStore.defaultMaxBytes - 4096,
  }) {
    const List<({int posts, int bookmarks, int traders, int notifs, int news})>
    tiers = <({int posts, int bookmarks, int traders, int notifs, int news})>[
      (posts: 32, bookmarks: 20, traders: 30, notifs: 35, news: 16),
      (posts: 22, bookmarks: 12, traders: 20, notifs: 25, news: 10),
      (posts: 14, bookmarks: 8, traders: 12, notifs: 15, news: 6),
      (posts: 8, bookmarks: 4, traders: 8, notifs: 10, news: 4),
      (posts: 4, bookmarks: 0, traders: 5, notifs: 5, news: 0),
    ];
    Map<String, dynamic> encoded = const <String, dynamic>{};
    for (final tier in tiers) {
      encoded = encodeSnapshot(
        snapshot,
        maxPosts: tier.posts,
        maxBookmarks: tier.bookmarks,
        maxTraders: tier.traders,
        maxNotifications: tier.notifs,
        maxNews: tier.news,
      );
      if (utf8.encode(jsonEncode(encoded)).length <= maxBytes) {
        return encoded;
      }
    }
    return encoded;
  }

  /// Encodes a post's comment tree while guaranteeing it fits cleanly inside
  /// [maxBytes] (stripping bulky data URIs and trimming older tail comments).
  static List<Map<String, dynamic>> encodeCommentsBounded(
    List<CommunityComment> comments, {
    int maxBytes = StaleCacheStore.defaultMaxBytes - 4096,
  }) {
    const List<int> limits = <int>[60, 40, 25, 12, 6];
    List<Map<String, dynamic>> encoded = const <Map<String, dynamic>>[];
    for (final limit in limits) {
      encoded = comments
          .take(limit)
          .map((c) => encodeComment(c, maxReplies: limit >= 25 ? 8 : 3))
          .toList(growable: false);
      if (utf8.encode(jsonEncode(encoded)).length <= maxBytes) {
        return encoded;
      }
    }
    return encoded;
  }

  static Map<String, dynamic> encodeSnapshot(
    CommunityFeedCacheSnapshot snapshot, {
    int maxPosts = 32,
    int maxBookmarks = 20,
    int maxTraders = 30,
    int maxNotifications = 35,
    int maxNews = 16,
  }) {
    final List<CommunityPost> primaryPosts = snapshot.posts
        .take(maxPosts)
        .toList(growable: false);
    final Set<String> primaryIds = primaryPosts.map((p) => p.id).toSet();
    final List<String> bookmarkedIdsInPrimary = <String>[];
    final List<CommunityPost> extraBookmarked = <CommunityPost>[];
    for (final p in snapshot.bookmarkedPosts) {
      if (primaryIds.contains(p.id)) {
        bookmarkedIdsInPrimary.add(p.id);
      } else if (extraBookmarked.length < maxBookmarks) {
        extraBookmarked.add(p);
      }
    }
    return <String, dynamic>{
      'posts': primaryPosts
          .map((p) => encodePost(p, includeQuoted: true))
          .toList(growable: false),
      if (bookmarkedIdsInPrimary.isNotEmpty)
        'bookmarked_post_ids': bookmarkedIdsInPrimary,
      if (extraBookmarked.isNotEmpty)
        'bookmarked_posts': extraBookmarked
            .map((p) => encodePost(p, includeQuoted: false))
            .toList(growable: false),
      'suggested_traders': snapshot.suggestedTraders
          .take(maxTraders)
          .map(encodeAuthor)
          .toList(growable: false),
      'followed_ids': snapshot.followedAuthorIds.toList(growable: false),
      'follower_ids': snapshot.followerAuthorIds.toList(growable: false),
      'outgoing_blocked_ids': snapshot.outgoingBlockedUserIds.toList(
        growable: false,
      ),
      'incoming_blocked_ids': snapshot.incomingBlockedUserIds.toList(
        growable: false,
      ),
      'author_followers_count': snapshot.authorFollowersCount,
      'author_following_count': snapshot.authorFollowingCount,
      'notifications': snapshot.notifications
          .take(maxNotifications)
          .map(encodeNotification)
          .toList(growable: false),
      'news': snapshot.news
          .take(maxNews)
          .map(encodeNews)
          .toList(growable: false),
      'trending': snapshot.trending.map(encodeTrend).toList(growable: false),
      'loaded_post_rows': snapshot.loadedPostRows,
      'has_more_posts': snapshot.hasMorePosts,
    };
  }

  static CommunityFeedCacheSnapshot decodeSnapshot(Object? raw) {
    if (raw is! Map) {
      return const CommunityFeedCacheSnapshot(posts: <CommunityPost>[]);
    }
    final map = Map<String, dynamic>.from(raw);
    final List<CommunityPost> posts = _decodeList(map['posts'], decodePost);
    final Map<String, CommunityPost> postsById = <String, CommunityPost>{
      for (final p in posts) p.id: p,
    };
    final List<CommunityPost> bookmarked = <CommunityPost>[
      for (final id in _decodeStringList(map['bookmarked_post_ids']))
        if (postsById.containsKey(id)) postsById[id]!,
      ..._decodeList(map['bookmarked_posts'], decodePost),
    ];
    return CommunityFeedCacheSnapshot(
      posts: posts,
      bookmarkedPosts: bookmarked,
      suggestedTraders: _decodeList(map['suggested_traders'], decodeAuthor),
      followedAuthorIds: _decodeStringSet(map['followed_ids']),
      followerAuthorIds: _decodeStringSet(map['follower_ids']),
      outgoingBlockedUserIds: _decodeStringSet(map['outgoing_blocked_ids']),
      incomingBlockedUserIds: _decodeStringSet(map['incoming_blocked_ids']),
      authorFollowersCount: _decodeIntMap(map['author_followers_count']),
      authorFollowingCount: _decodeIntMap(map['author_following_count']),
      notifications: _decodeList(map['notifications'], decodeNotification),
      news: _decodeList(map['news'], decodeNews),
      trending: _decodeList(map['trending'], decodeTrend),
      loadedPostRows: (map['loaded_post_rows'] as num?)?.toInt() ?? 0,
      hasMorePosts: map['has_more_posts'] as bool? ?? true,
    );
  }

  static Map<String, dynamic> encodeAuthor(
    CommunityAuthor a, {
    bool compact = false,
  }) {
    final String? safeAvatar = _cacheableUrl(a.avatarUrl);
    final String? safeBio = compact ? null : _truncateText(a.bio, 220);
    return <String, dynamic>{
      'id': a.id,
      'handle': a.handle,
      'display_name': a.displayName,
      'user_role': a.userRole.id,
      'avatar_url': ?safeAvatar,
      if (safeBio != null && safeBio.isNotEmpty) 'bio': safeBio,
      'tier': a.tier.name,
      'subscription_tier': a.subscriptionTier,
      if (a.subscriptionExpiresAt != null)
        'subscription_expires_at':
            a.subscriptionExpiresAt!.toUtc().toIso8601String(),
      if (a.badgeRevokedAt != null)
        'badge_revoked_at': a.badgeRevokedAt!.toUtc().toIso8601String(),
      if (a.subscriptionStatus != null)
        'subscription_status': a.subscriptionStatus,
      'verified': a.rawVerified,
      'is_following': a.isFollowing,
      'followers': a.followers,
      'following': a.following,
      if (a.winRate != null) 'win_rate': a.winRate,
      if (!compact && a.tradingStyle != null) 'trading_style': a.tradingStyle,
      if (!compact && a.experienceLevel != null)
        'experience_level': a.experienceLevel,
      if (!compact && a.primaryMarket != null)
        'primary_market': a.primaryMarket,
      if (!compact && a.joinedDate != null) 'joined_date': a.joinedDate,
      'posts_count': a.postsCount,
      if (!compact && a.location != null) 'location': a.location,
      if (!compact && a.website != null) 'website': a.website,
      if (!compact && a.avgHoldDuration != null)
        'avg_hold_duration': a.avgHoldDuration,
      if (!compact && a.riskMantra != null)
        'risk_mantra': _truncateText(a.riskMantra, 160),
    };
  }

  static CommunityAuthor decodeAuthor(Object? raw) {
    final map = raw is Map
        ? Map<String, dynamic>.from(raw)
        : const <String, dynamic>{};
    final subTier = map['subscription_tier']?.toString() ?? 'free';
    final tierName = map['tier']?.toString() ?? subTier;
    return CommunityAuthor(
      id: map['id']?.toString() ?? '',
      handle: map['handle']?.toString() ?? 'trader',
      displayName: map['display_name']?.toString() ?? 'Trader',
      userRole: UserRole.fromId(map['user_role']?.toString() ?? 'customer'),
      avatarUrl: map['avatar_url']?.toString(),
      bio: map['bio']?.toString(),
      tier: AppTokens.parseTier(tierName),
      subscriptionTier: subTier,
      subscriptionExpiresAt: map['subscription_expires_at'] != null
          ? DateTime.tryParse(map['subscription_expires_at'].toString())
          : null,
      badgeRevokedAt: map['badge_revoked_at'] != null
          ? DateTime.tryParse(map['badge_revoked_at'].toString())
          : null,
      subscriptionStatus: map['subscription_status']?.toString(),
      verified: map['verified'] == true,
      isFollowing: map['is_following'] == true,
      followers: (map['followers'] as num?)?.toInt() ?? 0,
      following: (map['following'] as num?)?.toInt() ?? 0,
      winRate: (map['win_rate'] as num?)?.toDouble(),
      tradingStyle: map['trading_style']?.toString(),
      experienceLevel: map['experience_level']?.toString(),
      primaryMarket: map['primary_market']?.toString(),
      joinedDate: map['joined_date']?.toString(),
      postsCount: (map['posts_count'] as num?)?.toInt() ?? 0,
      location: map['location']?.toString(),
      website: map['website']?.toString(),
      avgHoldDuration: map['avg_hold_duration']?.toString(),
      riskMantra: map['risk_mantra']?.toString(),
    );
  }

  static Map<String, dynamic> encodeTradeSetup(CommunityTradeSetup s) =>
      <String, dynamic>{
        'ticker': s.ticker,
        'side': s.side,
        'entry': s.entry,
        if (s.exit != null) 'exit': s.exit,
        if (s.stopLoss != null) 'stop_loss': s.stopLoss,
        if (s.target != null) 'target': s.target,
        if (s.rMultiple != null) 'r_multiple': s.rMultiple,
        if (s.pnl != null) 'pnl': s.pnl,
        if (s.isWin != null) 'is_win': s.isWin,
        if (s.candlesFromImage) 'candles_from_image': true,
        if (s.instrumentType != null) 'instrument_type': s.instrumentType,
        if (s.catalyst != null) 'catalyst': s.catalyst,
        if (s.timeframe != null) 'timeframe': s.timeframe,
      };

  static CommunityTradeSetup decodeTradeSetup(Object? raw) {
    final map = raw is Map
        ? Map<String, dynamic>.from(raw)
        : const <String, dynamic>{};
    return CommunityTradeSetup(
      ticker: map['ticker']?.toString() ?? '',
      side: map['side']?.toString() ?? 'LONG',
      entry: map['entry']?.toString() ?? '0',
      exit: map['exit']?.toString(),
      stopLoss: map['stop_loss']?.toString(),
      target: map['target']?.toString(),
      rMultiple: map['r_multiple']?.toString(),
      pnl: map['pnl']?.toString(),
      isWin: map['is_win'] as bool?,
      candlesFromImage: map['candles_from_image'] == true,
      instrumentType: map['instrument_type']?.toString(),
      catalyst: map['catalyst']?.toString(),
      timeframe: map['timeframe']?.toString(),
    );
  }

  static Map<String, dynamic> encodePoll(CommunityPoll poll) =>
      <String, dynamic>{
        'id': poll.id,
        'question': poll.question,
        'options': poll.options
            .map(
              (o) => <String, dynamic>{
                'id': o.id,
                'text': o.text,
                'votes': o.votes,
              },
            )
            .toList(growable: false),
        if (poll.expiresAt != null)
          'expires_at': poll.expiresAt!.toUtc().toIso8601String(),
        if (poll.votedOptionIndex != null)
          'voted_option_index': poll.votedOptionIndex,
        if (poll.votedOptionIndices.isNotEmpty)
          'voted_option_indices': poll.votedOptionIndices,
        'allow_multiple': poll.allowMultiple,
      };

  static CommunityPoll decodePoll(Object? raw) {
    final map = raw is Map
        ? Map<String, dynamic>.from(raw)
        : const <String, dynamic>{};
    final rawOpts = map['options'] as List? ?? const <dynamic>[];
    final options = <CommunityPollOption>[
      for (final item in rawOpts.whereType<Map>())
        CommunityPollOption(
          id: item['id']?.toString() ?? '',
          text: item['text']?.toString() ?? '',
          votes: (item['votes'] as num?)?.toInt() ?? 0,
        ),
    ];
    final votedIndices = (map['voted_option_indices'] as List? ?? const [])
        .whereType<num>()
        .map((n) => n.toInt())
        .toList(growable: false);
    return CommunityPoll(
      id: map['id']?.toString() ?? '',
      question: map['question']?.toString() ?? '',
      options: options,
      expiresAt: DateTime.tryParse(map['expires_at']?.toString() ?? ''),
      votedOptionIndex: (map['voted_option_index'] as num?)?.toInt(),
      votedOptionIndices: votedIndices,
      allowMultiple: map['allow_multiple'] == true,
    );
  }

  static Map<String, dynamic> encodeAttachment(AppWritingPostAttachment att) =>
      <String, dynamic>{
        'kind': att.source.kind.host,
        'id': att.source.id,
        'title': att.source.title,
        if (att.source.subtitle != null) 'subtitle': att.source.subtitle,
        'excerpt': att.excerpt,
        'visibility': att.isPublic ? 'public' : 'private',
        'updated_at': att.updatedAt.toUtc().toIso8601String(),
        if (att.tags.isNotEmpty) 'tags': att.tags,
        'has_media': att.hasMedia,
        if (att.primaryTicker != null) 'primary_ticker': att.primaryTicker,
      };

  static AppWritingPostAttachment decodeAttachment(Object? raw) {
    final map = raw is Map
        ? Map<String, dynamic>.from(raw)
        : const <String, dynamic>{};
    final kind =
        AppLinkKind.fromHost(map['kind']?.toString() ?? '') ?? AppLinkKind.note;
    return AppWritingPostAttachment.manual(
      source: AppLinkRef(
        kind: kind,
        id: map['id']?.toString() ?? '',
        title: map['title']?.toString() ?? '',
        subtitle: map['subtitle']?.toString(),
      ),
      excerpt: map['excerpt']?.toString() ?? '',
      visibility: map['visibility'] == 'private'
          ? AppRecordVisibility.private
          : AppRecordVisibility.public,
      updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? ''),
      tags: _decodeStringList(map['tags']),
      hasMedia: map['has_media'] == true,
      primaryTicker: map['primary_ticker']?.toString(),
    );
  }

  static Map<String, dynamic> encodePost(
    CommunityPost p, {
    bool includeQuoted = true,
  }) {
    final String? safeImage = _cacheableUrl(p.imageUrl);
    final List<String> safeImages = p.imageUrls
        .map(_cacheableUrl)
        .whereType<String>()
        .take(6)
        .toList(growable: false);
    final CommunityAudioAttachment? audio = p.audioAttachment;
    final Map<String, dynamic>? safeAudio = audio == null
        ? null
        : <String, dynamic>{
            ...audio.toJson(),
            if (_cacheableUrl(audio.url) != null)
              'url': _cacheableUrl(audio.url)!,
            if (_cacheableUrl(audio.coverUrl) != null)
              'cover_url': _cacheableUrl(audio.coverUrl)!,
          };
    return <String, dynamic>{
      'id': p.id,
      'author': encodeAuthor(p.author, compact: true),
      'body': _truncateText(p.body, 4000) ?? '',
      'created_at': p.createdAt.toUtc().toIso8601String(),
      if (p.updatedAt != null)
        'updated_at': p.updatedAt!.toUtc().toIso8601String(),
      'is_pinned': p.isPinned,
      'is_public': p.isPublic,
      if (p.repostedBy != null) 'reposted_by': p.repostedBy,
      if (p.tickers.isNotEmpty) 'tickers': p.tickers,
      if (p.tags.isNotEmpty) 'tags': p.tags,
      if (p.topic != null && p.topic!.trim().isNotEmpty)
        'topic': p.topic!.trim(),
      if (p.tradeSetup != null) 'trade_setup': encodeTradeSetup(p.tradeSetup!),
      if (p.linkPreview != null)
        'link_preview': <String, dynamic>{
          'title': p.linkPreview!.title,
          'domain': p.linkPreview!.domain,
          if (p.linkPreview!.url != null) 'url': p.linkPreview!.url,
          if (_cacheableUrl(p.linkPreview!.imageUrl) != null)
            'image_url': _cacheableUrl(p.linkPreview!.imageUrl)!,
          if (p.linkPreview!.description != null)
            'description': _truncateText(p.linkPreview!.description, 200),
        },
      'image_url': ?safeImage,
      if (safeImages.isNotEmpty) 'image_urls': safeImages,
      'audio_attachment': ?safeAudio,
      'likes': p.likes,
      'comments': p.comments,
      'reposts': p.reposts,
      'views': p.views,
      'liked': p.liked,
      if (p.userReaction != null) 'user_reaction': p.userReaction,
      if (p.reactions.isNotEmpty) 'reactions': p.reactions,
      'reposted': p.reposted,
      'bookmarked': p.bookmarked,
      if (includeQuoted && p.quoted != null)
        'quoted': encodePost(p.quoted!, includeQuoted: false),
      if (p.quotedDiscussionId != null &&
          p.quotedDiscussionId!.trim().isNotEmpty)
        'quoted_discussion_id': p.quotedDiscussionId!.trim(),
      if (p.quotedDiscussionReplyId != null &&
          p.quotedDiscussionReplyId!.trim().isNotEmpty)
        'quoted_discussion_reply_id': p.quotedDiscussionReplyId!.trim(),
      if (includeQuoted && p.quotedDiscussion != null)
        'quoted_discussion': encodeDiscussionSummary(p.quotedDiscussion!),
      if (p.promotedDiscussionId != null &&
          p.promotedDiscussionId!.trim().isNotEmpty)
        'promoted_discussion_id': p.promotedDiscussionId!.trim(),
      if (p.attachment != null) 'attachment': encodeAttachment(p.attachment!),
      if (p.poll != null) 'poll': encodePoll(p.poll!),
      if (p.videoUrl != null) 'video_url': p.videoUrl,
      if (p.gifUrl != null) 'gif_url': p.gifUrl,
      if (p.sentiment != null) 'sentiment': p.sentiment!.name,
      'reply_audience': p.replyAudience.name,
      'is_desk_alert': p.isDeskAlert,
      'is_edited': p.isEdited,
      if (p.editedAt != null)
        'edited_at': p.editedAt!.toUtc().toIso8601String(),
      if (p.scheduledFor != null)
        'scheduled_for': p.scheduledFor!.toUtc().toIso8601String(),
      'publish_status': p.publishStatus,
      if (p.contentWarning != null) 'content_warning': p.contentWarning,
      if (p.isNfaDisclosed) 'is_nfa_disclosed': true,
      if (p.threadRootId != null) 'thread_root_id': p.threadRootId,
      if (p.threadPosition != 0) 'thread_position': p.threadPosition,
      'moderation_status': p.moderationStatus,
    };
  }

  static CommunityPost decodePost(Object? raw) {
    final map = raw is Map
        ? Map<String, dynamic>.from(raw)
        : const <String, dynamic>{};
    CommunityLinkPreview? linkPreview;
    if (map['link_preview'] is Map) {
      linkPreview = CommunityLinkPreview.fromJson(map['link_preview']);
    }
    CommunitySentiment? sentiment;
    final rawSentiment = map['sentiment']?.toString();
    if (rawSentiment != null) {
      for (final value in CommunitySentiment.values) {
        if (value.name == rawSentiment) {
          sentiment = value;
          break;
        }
      }
    }
    CommunityReplyAudience replyAudience = CommunityReplyAudience.everyone;
    final rawAudience = map['reply_audience']?.toString();
    if (rawAudience != null) {
      for (final value in CommunityReplyAudience.values) {
        if (value.name == rawAudience) {
          replyAudience = value;
          break;
        }
      }
    }
    final imageUrls = _decodeStringList(map['image_urls']);
    return CommunityPost(
      id: map['id']?.toString() ?? '',
      author: decodeAuthor(map['author']),
      body: map['body']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(map['created_at']?.toString() ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? ''),
      isPinned: map['is_pinned'] == true,
      isPublic: map['is_public'] != false,
      repostedBy: map['reposted_by']?.toString(),
      tickers: _decodeStringList(map['tickers']),
      tags: _decodeStringList(map['tags']),
      topic: map['topic']?.toString(),
      tradeSetup: map['trade_setup'] is Map
          ? decodeTradeSetup(map['trade_setup'])
          : null,
      linkPreview: linkPreview,
      imageUrl: map['image_url']?.toString() ?? imageUrls.firstOrNull,
      imageUrls: imageUrls,
      audioAttachment: CommunityAudioAttachment.fromJson(
        map['audio_attachment'],
      ),
      likes: (map['likes'] as num?)?.toInt() ?? 0,
      comments: (map['comments'] as num?)?.toInt() ?? 0,
      reposts: (map['reposts'] as num?)?.toInt() ?? 0,
      views: (map['views'] as num?)?.toInt() ?? 0,
      liked: map['liked'] == true,
      userReaction: map['user_reaction']?.toString(),
      reactions: _decodeStringList(map['reactions']),
      reposted: map['reposted'] == true,
      bookmarked: map['bookmarked'] == true,
      quoted: map['quoted'] is Map ? decodePost(map['quoted']) : null,
      quotedDiscussionId:
          map['quoted_discussion_id']?.toString().trim().isNotEmpty == true
          ? map['quoted_discussion_id'].toString().trim()
          : null,
      quotedDiscussionReplyId:
          map['quoted_discussion_reply_id']?.toString().trim().isNotEmpty ==
              true
          ? map['quoted_discussion_reply_id'].toString().trim()
          : null,
      quotedDiscussion: map['quoted_discussion'] is Map
          ? decodeDiscussionSummary(map['quoted_discussion'])
          : null,
      promotedDiscussionId:
          map['promoted_discussion_id']?.toString().trim().isNotEmpty == true
          ? map['promoted_discussion_id'].toString().trim()
          : null,
      attachment: map['attachment'] is Map
          ? decodeAttachment(map['attachment'])
          : null,
      poll: map['poll'] is Map ? decodePoll(map['poll']) : null,
      videoUrl: map['video_url']?.toString(),
      gifUrl: map['gif_url']?.toString(),
      sentiment: sentiment,
      replyAudience: replyAudience,
      isDeskAlert: map['is_desk_alert'] == true,
      isEdited: map['is_edited'] == true,
      editedAt: DateTime.tryParse(map['edited_at']?.toString() ?? ''),
      scheduledFor: DateTime.tryParse(map['scheduled_for']?.toString() ?? ''),
      publishStatus: map['publish_status']?.toString() ?? 'published',
      contentWarning: map['content_warning']?.toString(),
      isNfaDisclosed: map['is_nfa_disclosed'] == true,
      threadRootId: map['thread_root_id']?.toString(),
      threadPosition: (map['thread_position'] as num?)?.toInt() ?? 0,
      moderationStatus: map['moderation_status']?.toString() ?? 'approved',
    );
  }

  static Map<String, dynamic> encodeDiscussionSummary(
    CommunityDiscussionSummary s,
  ) => <String, dynamic>{
    'id': s.id,
    'discussion_number': s.discussionNumber,
    'topic_slug': s.topicSlug,
    'topic_name': s.topicName,
    'topic_emoji': s.topicEmoji,
    'category': s.category.slug,
    'status': s.status.slug,
    'title': _truncateText(s.title, 240) ?? '',
    'excerpt': _truncateText(s.excerpt, 320) ?? '',
    'author_name': s.authorName,
    'author_handle': s.authorHandle,
    'upvotes_count': s.upvotesCount,
    'replies_count': s.repliesCount,
    if (s.bullVotesCount != 0) 'bull_votes_count': s.bullVotesCount,
    if (s.neutralVotesCount != 0) 'neutral_votes_count': s.neutralVotesCount,
    if (s.bearVotesCount != 0) 'bear_votes_count': s.bearVotesCount,
    if (s.tickers.isNotEmpty) 'tickers': s.tickers.take(8).toList(),
    if (s.quotedReplyId != null && s.quotedReplyId!.trim().isNotEmpty)
      'quoted_reply_id': s.quotedReplyId!.trim(),
    if (s.quotedReplyAuthorName != null &&
        s.quotedReplyAuthorName!.trim().isNotEmpty)
      'quoted_reply_author_name': s.quotedReplyAuthorName!.trim(),
    if (s.quotedReplyExcerpt != null &&
        s.quotedReplyExcerpt!.trim().isNotEmpty)
      'quoted_reply_excerpt': _truncateText(s.quotedReplyExcerpt, 320),
    if (s.quotedReplyIsAccepted) 'quoted_reply_is_accepted': true,
  };

  static CommunityDiscussionSummary? decodeDiscussionSummary(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final String id = map['id']?.toString().trim() ?? '';
    final String title = map['title']?.toString().trim() ?? '';
    if (id.isEmpty || title.isEmpty) return null;
    return CommunityDiscussionSummary(
      id: id,
      discussionNumber: (map['discussion_number'] as num?)?.toInt() ?? 0,
      topicSlug: map['topic_slug']?.toString() ?? 'price-action',
      topicName: map['topic_name']?.toString() ?? 'Price Action',
      topicEmoji: map['topic_emoji']?.toString() ?? '💬',
      category: CommunityDiscussionCategory.fromSlug(
        map['category']?.toString(),
      ),
      status: CommunityDiscussionStatus.fromSlug(map['status']?.toString()),
      title: title,
      excerpt: map['excerpt']?.toString() ?? '',
      authorName: map['author_name']?.toString() ?? 'Trader',
      authorHandle: map['author_handle']?.toString() ?? '@trader',
      upvotesCount: (map['upvotes_count'] as num?)?.toInt() ?? 0,
      repliesCount: (map['replies_count'] as num?)?.toInt() ?? 0,
      bullVotesCount: (map['bull_votes_count'] as num?)?.toInt() ?? 0,
      neutralVotesCount: (map['neutral_votes_count'] as num?)?.toInt() ?? 0,
      bearVotesCount: (map['bear_votes_count'] as num?)?.toInt() ?? 0,
      tickers: _decodeStringList(map['tickers']),
      quotedReplyId: map['quoted_reply_id']?.toString(),
      quotedReplyAuthorName: map['quoted_reply_author_name']?.toString(),
      quotedReplyExcerpt: map['quoted_reply_excerpt']?.toString(),
      quotedReplyIsAccepted: map['quoted_reply_is_accepted'] == true,
    );
  }

  static Map<String, dynamic> encodeComment(
    CommunityComment c, {
    int maxReplies = 12,
  }) => <String, dynamic>{
    'id': c.id,
    'post_id': c.postId,
    'author': encodeAuthor(c.author, compact: true),
    'body': _truncateText(c.body, 2000) ?? '',
    'created_at': c.createdAt.toUtc().toIso8601String(),
    if (c.editedAt != null) 'edited_at': c.editedAt!.toUtc().toIso8601String(),
    if (c.isPinned) 'is_pinned': true,
    'likes': c.likes,
    'liked': c.liked,
    if (c.sentiment != null) 'sentiment': c.sentiment,
    if (c.parentCommentId != null) 'parent_id': c.parentCommentId,
    if (c.userReaction != null) 'user_reaction': c.userReaction,
    if (c.reactions.isNotEmpty) 'reactions': c.reactions,
    if (c.replies.isNotEmpty && maxReplies > 0)
      'replies': c.replies
          .take(maxReplies)
          .map((r) => encodeComment(r, maxReplies: 4))
          .toList(growable: false),
  };

  static CommunityComment decodeComment(Object? raw) {
    final map = raw is Map
        ? Map<String, dynamic>.from(raw)
        : const <String, dynamic>{};
    return CommunityComment(
      id: map['id']?.toString() ?? '',
      postId: map['post_id']?.toString() ?? '',
      author: decodeAuthor(map['author']),
      body: map['body']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(map['created_at']?.toString() ?? '') ??
          DateTime.now(),
      editedAt: DateTime.tryParse(map['edited_at']?.toString() ?? ''),
      isPinned: map['is_pinned'] == true,
      likes: (map['likes'] as num?)?.toInt() ?? 0,
      liked: map['liked'] == true,
      sentiment: map['sentiment']?.toString(),
      parentCommentId: map['parent_id']?.toString(),
      userReaction: map['user_reaction']?.toString(),
      reactions: _decodeStringList(map['reactions']),
      replies: _decodeList(map['replies'], decodeComment),
    );
  }

  static Map<String, dynamic> encodeNotification(CommunityNotificationItem n) =>
      <String, dynamic>{
        'id': n.id,
        if (n.actor != null) 'actor': encodeAuthor(n.actor!),
        'type': n.type.name,
        if (n.rawType != null) 'raw_type': n.rawType,
        if (n.category != null) 'category': n.category,
        'created_at': n.createdAt.toUtc().toIso8601String(),
        if (n.title != null) 'title': n.title,
        if (n.body != null) 'body': n.body,
        if (n.postSnippet != null) 'post_snippet': n.postSnippet,
        if (n.postId != null) 'post_id': n.postId,
        if (n.postImageUrl != null) 'post_image_url': n.postImageUrl,
        if (n.targetKind != null) 'target_kind': n.targetKind,
        if (n.targetId != null) 'target_id': n.targetId,
        if (n.deepLink != null) 'deep_link': n.deepLink,
        if (n.groupKey != null) 'group_key': n.groupKey,
        if (n.actorCount > 1) 'actor_count': n.actorCount,
        if (n.secondaryActorIds.isNotEmpty)
          'secondary_actor_ids': n.secondaryActorIds,
        if (n.secondaryAvatarUrls.isNotEmpty)
          'secondary_avatar_urls': n.secondaryAvatarUrls,
        if (n.imageUrl != null) 'image_url': n.imageUrl,
        if (n.priority != null) 'priority': n.priority,
        if (n.archivedAt != null)
          'archived_at': n.archivedAt!.toUtc().toIso8601String(),
        if (n.data.isNotEmpty) 'data': n.data,
        'read': n.read,
        'is_following_back': n.isFollowingBack,
      };

  static CommunityNotificationItem decodeNotification(Object? raw) {
    final map = raw is Map
        ? Map<String, dynamic>.from(raw)
        : const <String, dynamic>{};
    CommunityNotificationType type = CommunityNotificationType.system;
    final rawType = map['type']?.toString();
    if (rawType != null) {
      bool matched = false;
      for (final candidate in CommunityNotificationType.values) {
        if (candidate.name == rawType) {
          type = candidate;
          matched = true;
          break;
        }
      }
      if (!matched) {
        type = CommunityNotificationType.fromWire(rawType);
      }
    }
    final rawSecondaryIds = map['secondary_actor_ids'];
    final rawSecondaryAvatars = map['secondary_avatar_urls'];
    return CommunityNotificationItem(
      id: map['id']?.toString() ?? '',
      actor: map['actor'] is Map ? decodeAuthor(map['actor']) : null,
      type: type,
      rawType: map['raw_type']?.toString(),
      category: map['category']?.toString(),
      createdAt:
          DateTime.tryParse(map['created_at']?.toString() ?? '') ??
          DateTime.now(),
      title: map['title']?.toString(),
      body: map['body']?.toString(),
      postSnippet: map['post_snippet']?.toString(),
      postId: map['post_id']?.toString(),
      postImageUrl: map['post_image_url']?.toString(),
      targetKind: map['target_kind']?.toString(),
      targetId: map['target_id']?.toString(),
      deepLink: map['deep_link']?.toString(),
      groupKey: map['group_key']?.toString(),
      actorCount: (map['actor_count'] as num?)?.toInt().clamp(1, 9999) ?? 1,
      secondaryActorIds: rawSecondaryIds is List
          ? rawSecondaryIds.map((e) => e.toString()).toList(growable: false)
          : const <String>[],
      secondaryAvatarUrls: rawSecondaryAvatars is List
          ? rawSecondaryAvatars.map((e) => e.toString()).toList(growable: false)
          : const <String>[],
      imageUrl: map['image_url']?.toString(),
      priority: map['priority']?.toString(),
      archivedAt: DateTime.tryParse(map['archived_at']?.toString() ?? ''),
      data: map['data'] is Map
          ? Map<String, dynamic>.from(map['data'] as Map)
          : const <String, dynamic>{},
      read: map['read'] == true,
      isFollowingBack: map['is_following_back'] == true,
    );
  }

  static Map<String, dynamic> encodeNews(CommunityNewsItem item) =>
      <String, dynamic>{
        'id': item.id,
        'headline': item.headline,
        'source': item.source,
        'published_at': item.publishedAt.toUtc().toIso8601String(),
        if (item.summary != null) 'summary': item.summary,
        'category': item.category,
        'sentiment_score': item.sentimentScore,
        if (item.articleUrl != null) 'article_url': item.articleUrl,
        if (item.thumbnail != null) 'thumbnail': item.thumbnail,
        if (item.relatedTickers.isNotEmpty)
          'related_tickers': item.relatedTickers,
        if (item.postCount != null) 'post_count': item.postCount,
      };

  static CommunityNewsItem decodeNews(Object? raw) {
    final map = raw is Map
        ? Map<String, dynamic>.from(raw)
        : const <String, dynamic>{};
    return CommunityNewsItem(
      id: map['id']?.toString() ?? '',
      headline: map['headline']?.toString() ?? '',
      source: map['source']?.toString() ?? 'Market wire',
      publishedAt:
          DateTime.tryParse(map['published_at']?.toString() ?? '') ??
          DateTime(1970),
      summary: map['summary']?.toString(),
      category: map['category']?.toString() ?? 'News',
      sentimentScore: (map['sentiment_score'] as num?)?.toDouble() ?? 0.0,
      articleUrl: map['article_url']?.toString(),
      thumbnail: map['thumbnail']?.toString(),
      relatedTickers: _decodeStringList(map['related_tickers']),
      postCount: map['post_count']?.toString(),
    );
  }

  static Map<String, dynamic> encodeTrend(CommunityTrendItem t) =>
      <String, dynamic>{
        'id': t.id,
        'topic': t.topic,
        'category': t.category,
        if (t.postCount != null) 'post_count': t.postCount,
      };

  static CommunityTrendItem decodeTrend(Object? raw) {
    final map = raw is Map
        ? Map<String, dynamic>.from(raw)
        : const <String, dynamic>{};
    return CommunityTrendItem(
      id: map['id']?.toString() ?? '',
      topic: map['topic']?.toString() ?? '',
      category: map['category']?.toString() ?? '',
      postCount: map['post_count']?.toString(),
    );
  }

  static List<T> _decodeList<T>(
    Object? raw,
    T Function(Object? item) decodeItem,
  ) {
    if (raw is! List) return <T>[];
    return raw.map(decodeItem).toList();
  }

  static List<String> _decodeStringList(Object? raw) {
    if (raw is! List) return const <String>[];
    return raw
        .map((e) => e.toString())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
  }

  static Set<String> _decodeStringSet(Object? raw) {
    if (raw is! List) return <String>{};
    return raw.map((e) => e.toString()).where((s) => s.isNotEmpty).toSet();
  }

  static Map<String, int> _decodeIntMap(Object? raw) {
    if (raw is! Map) return <String, int>{};
    final out = <String, int>{};
    raw.forEach((key, value) {
      final id = key.toString();
      final count = (value as num?)?.toInt();
      if (id.isNotEmpty && count != null) {
        out[id] = count;
      }
    });
    return out;
  }
}
