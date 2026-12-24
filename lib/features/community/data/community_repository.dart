import 'package:alphajournal/core/cache/stale_cache_store.dart';
import 'package:alphajournal/core/config/record_access.dart';
import 'package:alphajournal/core/data/app_entitlements.dart';
import 'package:alphajournal/core/data/app_session.dart';
import 'package:alphajournal/core/data/owned_record_writer.dart';
import 'community_cache_codec.dart';
import 'community_discussions_repository.dart';
import 'community_post_writer.dart';
import '../models/community_activity.dart';
import 'workspace_attachment_service.dart';
import 'package:alphajournal/features/workspace/data/workspace_post_service.dart';
import 'package:alphajournal/core/config/customer_data_policy.dart';
import 'package:alphajournal/core/config/customer_limitations.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:alphajournal/features/market_data/data/asset_market_repository.dart';
import 'package:alphajournal/features/market_data/models/market_snapshot.dart';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/config/supabase_storage_egress.dart';
import 'package:alphajournal/core/data/demo_data_source.dart';
import 'package:alphajournal/core/utils/app_visibility.dart';
import 'package:alphajournal/features/auth/data/services/auth_backend_service.dart';
import 'package:alphajournal/features/auth/data/services/supabase_auth_backend_service.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/linking/entity_ticker_links_repository.dart';
import 'package:alphajournal/core/utils/attachment_compression_service.dart';
import 'package:uuid/uuid.dart';

part 'community_activity_repository.dart';

/// Reactive repository backing the community platform with live Supabase sync
/// and offline resilience.
class CommunityRepository extends ChangeNotifier {
  CommunityRepository({bool autoFetch = true}) {
    _initSeedData();
    if (autoFetch && SupabaseConfig.isConfigured) {
      unawaited(init());
    }
  }

  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  final Map<String, List<CommunityReaction>> _networkReactions = {};
  late final Map<String, List<CommunityAuthor>> _networkReposts = {};
  int _networkRequest = 0;
  Future<List<CommunityReaction>> fetchReactions(
    String targetId, {
    bool comment = false,
  }) => _fetchReactions(targetId, comment: comment);
  static const int _postsPageSize = 30;
  static const Duration _realtimeDebounce = Duration(seconds: 5);
  static const Duration _realtimeConnectedPollInterval = Duration(minutes: 3);
  static const Duration _realtimeDegradedPollInterval = Duration(seconds: 45);
  static const Duration _newPostPublishGraceWindow = Duration(seconds: 90);
  static const Duration _feedFreshTtl = Duration(minutes: 2);
  static const Duration _feedMaxStaleAge = Duration(days: 7);
  static const Duration _newPostsCheckCooldown = Duration(seconds: 12);
  static const Duration _countersSyncCooldown = Duration(seconds: 30);
  static const Duration _bookmarksFreshTtl = Duration(minutes: 10);
  static const Duration _commentsFreshTtl = Duration(minutes: 2);
  static const String _feedCacheNamespace = 'community_feed';
  static const String _commentsCacheNamespacePrefix = 'community_comments:';
  static const String _viewedPostsNamespace = 'community_viewed_posts';

  bool _initialized = false;
  bool _subscribedToRealtime = false;
  bool _isRealtimeConnected = false;
  bool _visibilityListenerAttached = false;
  bool _hasCompletedInitialFeedFetch = false;
  bool _hydratedFromCache = false;
  bool _isLoading = false;
  bool _isLoadingMore = false;
  bool _isLoadingNewPosts = false;
  bool _isRefreshingIncremental = false;
  bool _checkingForNewPosts = false;
  bool _syncingVisibleCounters = false;
  bool _hasLoadedFollows = false;
  String _followLoadedForUserId = '';
  bool _pendingFollowRefresh = false;
  DateTime? _lastFeedSyncedAt;
  DateTime? _lastNewPostsCheckAt;
  DateTime? _lastCountersSyncAt;
  DateTime? _lastBookmarksSyncedAt;
  Future<void>? _bookmarksLoadFuture;
  final Map<String, DateTime> _commentsSyncedAtByPost = <String, DateTime>{};
  final Map<String, Future<List<CommunityComment>>> _commentLoadsByPost =
      <String, Future<List<CommunityComment>>>{};
  final Map<String, List<String>> _pendingNewReplyIdsByPost =
      <String, List<String>>{};
  final Map<String, bool> _loadingNewRepliesByPost = <String, bool>{};
  final Set<String> _locallyCreatedCommentIds = <String>{};
  RealtimeChannel? _activeCommentsChannel;
  String? _activeCommentsPostId;
  bool _persistCacheScheduled = false;
  final Set<String> _pendingViewFlushIds = <String>{};
  final Set<String> _pendingViewedCacheIds = <String>{};
  Timer? _viewFlushTimer;
  final Set<String> _pendingFollowWrites = <String>{};
  final Set<String> _loadedAuthorPostIds = <String>{};
  final Map<String, Future<void>> _authorPostLoads = <String, Future<void>>{};
  final Set<String> _locallyCreatedPostIds = <String>{};
  final Set<String> _deletedPostIds = <String>{};
  final Set<String> _unavailablePostIds = <String>{};
  final List<String> _pendingNewPostIds = <String>[];
  final Map<String, CommunityAuthor> _pendingNewPostAuthorsById =
      <String, CommunityAuthor>{};
  DateTime? _feedWatermarkCreatedAt;
  int _newPostsWatchers = 0;
  Timer? _newPostsPollTimer;
  bool _hasMorePosts = true;
  int _loadedPostRows = 0;
  RealtimeChannel? _realtimeChannel;
  RealtimeChannel? _followsChannel;
  Timer? _realtimeDebounceTimer;
  Timer? _postContentSyncTimer;
  bool _pendingRealtimeRefresh = false;
  DateTime? _suppressRealtimeUntil;

  /// Enables periodic polling timer even when Supabase is not configured (tests).
  @visibleForTesting
  bool enablePollingWithoutSupabase = false;

  /// Overrideable poll interval for deterministic widget/unit tests.
  @visibleForTesting
  Duration? newPostsPollIntervalOverride;

  bool get isLoading => _isLoading;
  bool get isLoadingMore => _isLoadingMore;
  bool get isLoadingNewPosts => _isLoadingNewPosts;
  bool get isRefreshingIncremental => _isRefreshingIncremental;
  bool isPostUnavailable(String postId) =>
      _unavailablePostIds.contains(postId);
  bool get hydratedFromCache => _hydratedFromCache;
  DateTime? get lastFeedSyncedAt => _lastFeedSyncedAt;
  bool get isRealtimeConnected => _isRealtimeConnected;
  bool get hasLoadedFollows => _hasLoadedFollows;
  bool get hasMorePosts => _hasMorePosts;
  int get pendingNewPostsCount => _pendingNewPostIds.length;
  int pendingNewRepliesCount(String postId) =>
      _pendingNewReplyIdsByPost[postId]?.length ?? 0;
  bool isLoadingNewReplies(String postId) =>
      _loadingNewRepliesByPost[postId] ?? false;
  bool hasLoadedCommentsForPost(String postId) =>
      _commentsSyncedAtByPost.containsKey(postId) ||
      (_commentsByPost[postId]?.isNotEmpty ?? false);
  bool isLoadingCommentsForPost(String postId) =>
      _commentLoadsByPost.containsKey(postId.trim());

  /// Returns true while replies for [postId] are actively being fetched or
  /// before an initial remote load has completed for a post known to have
  /// replies (`expectedCount > 0`), preventing a misleading "No comments yet"
  /// flash when tapping "1 reply" / "3 replies".
  bool isLoadingComments(String postId, {int expectedCount = 0}) {
    final cleanId = postId.trim();
    if (cleanId.isEmpty) return false;
    if (_commentLoadsByPost.containsKey(cleanId)) return true;
    if (SupabaseConfig.isConfigured &&
        _isUuid(cleanId) &&
        expectedCount > 0 &&
        !hasLoadedCommentsForPost(cleanId)) {
      return true;
    }
    return false;
  }
  List<String> get pendingNewPostIds =>
      List<String>.unmodifiable(_pendingNewPostIds);
  List<CommunityAuthor> get pendingNewPostAuthors {
    final Set<String> seen = <String>{};
    final List<CommunityAuthor> authors = <CommunityAuthor>[];
    for (final String postId in _pendingNewPostIds) {
      final CommunityAuthor? author = _pendingNewPostAuthorsById[postId];
      if (author != null && seen.add(author.id)) {
        authors.add(author);
        if (authors.length >= 5) break;
      }
    }
    return List<CommunityAuthor>.unmodifiable(authors);
  }
  RealtimeChannel? get realtimeChannel => _realtimeChannel;

  // -------------------------------------------------------------------------
  // Community Topics & Real Memberships
  // -------------------------------------------------------------------------
  final Map<String, CommunityTopic> _topicsBySlug = <String, CommunityTopic>{
    for (final t in CommunityTopic.curatedDefaults) t.slug: t,
  };
  final Set<String> _joinedTopicSlugs = <String>{};
  bool _topicsLoadedFromRemote = false;

  List<CommunityTopic> get topics {
    final Map<String, int> postCounts = <String, int>{};
    for (final p in _forYouPosts) {
      final raw = p.topic?.trim();
      if (raw != null && raw.isNotEmpty) {
        final slug = CommunityTopic.normalizeSlug(raw);
        postCounts[slug] = (postCounts[slug] ?? 0) + 1;
      }
    }
    return _topicsBySlug.values
        .map(
          (t) => t.copyWith(
            postsCount: postCounts[t.slug] ?? t.postsCount,
            isJoined: _joinedTopicSlugs.contains(t.slug),
          ),
        )
        .toList(growable: false);
  }

  Set<String> get joinedTopicSlugs => Set<String>.unmodifiable(_joinedTopicSlugs);

  bool isTopicJoined(String slugOrName) =>
      _joinedTopicSlugs.contains(CommunityTopic.normalizeSlug(slugOrName));

  CommunityTopic resolveTopic(String slugOrName) {
    final base = CommunityTopic.resolve(
      slugOrName,
      available: _topicsBySlug.values,
    );
    final int postCount = fetchTopicPosts(base.name).length;
    return base.copyWith(
      postsCount: postCount > base.postsCount ? postCount : base.postsCount,
      isJoined: _joinedTopicSlugs.contains(base.slug),
    );
  }

  List<CommunityPost> fetchTopicPosts(String topicNameOrSlug) {
    final targetSlug = CommunityTopic.normalizeSlug(topicNameOrSlug);
    final targetLower = topicNameOrSlug
        .trim()
        .replaceAll(RegExp(r'^[#$]+'), '')
        .toLowerCase();
    if (targetLower.isEmpty) return const <CommunityPost>[];
    return _forYouPosts
        .where((p) {
          final pTopic = p.topic?.trim();
          if (pTopic != null && pTopic.isNotEmpty) {
            if (CommunityTopic.normalizeSlug(pTopic) == targetSlug ||
                pTopic.toLowerCase() == targetLower) {
              return true;
            }
          }
          return p.tags.any(
            (t) =>
                CommunityTopic.normalizeSlug(t) == targetSlug ||
                t.toLowerCase() == targetLower,
          );
        })
        .toList(growable: false);
  }

  Future<void> fetchTopicsFromSupabase({bool force = false}) async {
    if (_disposed || !SupabaseConfig.isConfigured) return;
    if (_topicsLoadedFromRemote && !force) return;
    try {
      final client = SupabaseConfig.client!;
      dynamic rows;
      try {
        rows = await client
            .from('community_topics')
            .select(
              'slug, name, emoji, description, category, members_count, posts_count, is_verified',
            )
            .order('members_count', ascending: false)
            .limit(80);
      } catch (_) {
        rows = await client
            .from('community_topics')
            .select('slug, name, emoji, description, members_count')
            .order('members_count', ascending: false)
            .limit(80);
      }
      if (rows is List) {
        for (final item in rows.whereType<Map>()) {
          final map = Map<String, dynamic>.from(item);
          final slug = map['slug']?.toString().trim() ?? '';
          final name = map['name']?.toString().trim() ?? '';
          if (slug.isEmpty || name.isEmpty) continue;
          _topicsBySlug[slug] = CommunityTopic(
            slug: slug,
            name: name,
            emoji: map['emoji']?.toString().trim().isNotEmpty == true
                ? map['emoji'].toString().trim()
                : '💬',
            description: map['description']?.toString() ?? '',
            category: map['category']?.toString().trim().isNotEmpty == true
                ? map['category'].toString().trim()
                : 'markets',
            membersCount: (map['members_count'] as num?)?.toInt() ?? 0,
            postsCount: (map['posts_count'] as num?)?.toInt() ?? 0,
            isJoined: _joinedTopicSlugs.contains(slug),
            isVerified: map['is_verified'] == true,
          );
        }
      }
      final String actor = _resolveUserId();
      if (_isUuid(actor)) {
        final dynamic memberRows = await client
            .from('community_topic_memberships')
            .select('topic_slug')
            .eq('user_id', actor);
        if (memberRows is List) {
          _joinedTopicSlugs
            ..clear()
            ..addAll(
              memberRows
                  .whereType<Map>()
                  .map((m) => m['topic_slug']?.toString().trim() ?? '')
                  .where((s) => s.isNotEmpty),
            );
        }
      }
      _topicsLoadedFromRemote = true;
      if (!_disposed) notifyListeners();
    } catch (e) {
      debugPrint('[CommunityRepository] fetchTopicsFromSupabase skipped: $e');
    }
  }

  /// Creates or fetches an existing Community Topic (and auto-joins the creator).
  /// When [linkedStrategyId] is supplied or [isStrategyTopic] is true, links
  /// the topic hub to the trader's strategy playbook.
  Future<CommunityTopic> createOrGetTopic({
    required String name,
    String emoji = '💬',
    String description = '',
    String category = 'markets',
    String? linkedStrategyId,
    bool isStrategyTopic = false,
  }) async {
    final String cleanName = name.trim();
    if (cleanName.length < 2 || cleanName.length > 48) {
      throw ArgumentError('Topic name must be between 2 and 48 characters.');
    }
    final String slug = CommunityTopic.normalizeSlug(cleanName);
    final String cleanEmoji = emoji.trim().isEmpty ? '💬' : emoji.trim();
    final String cleanDesc = description.trim();
    final String cleanCategory =
        category.trim().isEmpty
            ? (isStrategyTopic ? 'strategies' : 'markets')
            : category.trim();
    final String? cleanStrategyId =
        linkedStrategyId != null && linkedStrategyId.trim().isNotEmpty
            ? linkedStrategyId.trim()
            : null;
    final bool effectiveStrategyTopic =
        isStrategyTopic || cleanStrategyId != null;

    CommunityTopic result = CommunityTopic(
      slug: slug,
      name: cleanName,
      emoji: cleanEmoji,
      description: cleanDesc,
      category: cleanCategory,
      membersCount: 1,
      isJoined: true,
      linkedStrategyId: cleanStrategyId,
      isStrategyTopic: effectiveStrategyTopic,
    );

    if (SupabaseConfig.isConfigured) {
      final client = SupabaseConfig.client!;
      final String? actor = client.auth.currentUser?.id;
      if (actor == null || !_isUuid(actor)) {
        throw StateError('Sign in to create a topic.');
      }
      try {
        dynamic rpcRes;
        if (effectiveStrategyTopic) {
          try {
            rpcRes = await client.rpc(
              'create_community_strategy_topic',
              params: <String, dynamic>{
                'p_name': cleanName,
                'p_emoji': cleanEmoji,
                'p_description': cleanDesc,
                'p_category': cleanCategory,
                'p_strategy_id': cleanStrategyId,
              },
            );
          } on PostgrestException catch (err) {
            if (err.code != 'PGRST202' && err.code != '42883') rethrow;
            rpcRes = await client.rpc(
              'create_or_get_community_topic',
              params: <String, dynamic>{
                'p_name': cleanName,
                'p_emoji': cleanEmoji,
                'p_description': cleanDesc,
                'p_category': cleanCategory,
              },
            );
          }
        } else {
          rpcRes = await client.rpc(
            'create_or_get_community_topic',
            params: <String, dynamic>{
              'p_name': cleanName,
              'p_emoji': cleanEmoji,
              'p_description': cleanDesc,
              'p_category': cleanCategory,
            },
          );
        }
        final Map<String, dynamic>? row = rpcRes is List && rpcRes.isNotEmpty
            ? Map<String, dynamic>.from(rpcRes.first as Map)
            : (rpcRes is Map ? Map<String, dynamic>.from(rpcRes) : null);
        if (row != null && (row['slug']?.toString().isNotEmpty ?? false)) {
          result = CommunityTopic(
            slug: row['slug'].toString(),
            name: row['name']?.toString() ?? cleanName,
            emoji: row['emoji']?.toString() ?? cleanEmoji,
            description: row['description']?.toString() ?? cleanDesc,
            category: row['category']?.toString() ?? cleanCategory,
            membersCount: (row['members_count'] as num?)?.toInt() ?? 1,
            postsCount: (row['posts_count'] as num?)?.toInt() ?? 0,
            isJoined: true,
            isVerified: row['is_verified'] == true,
            linkedStrategyId:
                row['linked_strategy_id']?.toString() ?? cleanStrategyId,
            isStrategyTopic:
                row['is_strategy_topic'] == true || effectiveStrategyTopic,
          );
        }
      } on PostgrestException catch (error) {
        // Re-throw rate-limit or validation errors from RPC; only fall back if
        // the RPC does not exist yet on an older backend.
        if (error.code != 'PGRST202' && error.code != '42883') rethrow;
        await client.from('community_topics').upsert({
          'slug': slug,
          'name': cleanName,
          'emoji': cleanEmoji,
          'description': cleanDesc,
          'created_by': actor,
          'members_count': 0,
        }, onConflict: 'slug', ignoreDuplicates: true);
        await client.from('community_topic_memberships').upsert({
          'topic_slug': slug,
          'user_id': actor,
        }, onConflict: 'topic_slug,user_id');
      }
    }

    _topicsBySlug[result.slug] = result;
    _joinedTopicSlugs.add(result.slug);
    if (!_disposed) notifyListeners();
    return result;
  }

  // -------------------------------------------------------------------------
  // Community Hashtags Directory, Search & Creation
  // -------------------------------------------------------------------------
  final Map<String, CommunityTag> _tagsBySlug = <String, CommunityTag>{
    for (final t in CommunityTag.curatedDefaults) t.slug: t,
  };
  bool _tagsLoadedFromRemote = false;

  /// All known hashtags sorted by usage count and featured status.
  List<CommunityTag> get trendingTags {
    final Map<String, CommunityTag> merged = Map<String, CommunityTag>.from(
      _tagsBySlug,
    );
    for (final post in _forYouPosts) {
      for (final raw in post.tags) {
        final display = CommunityTag.sanitizeDisplayName(raw);
        final slug = display.toLowerCase();
        if (slug.length < 2) continue;
        final existing = merged[slug];
        if (existing == null) {
          merged[slug] = CommunityTag(
            slug: slug,
            displayName: display,
            usageCount: 1,
          );
        } else if (existing.usageCount == 0) {
          merged[slug] = CommunityTag(
            slug: existing.slug,
            displayName: existing.displayName,
            category: existing.category,
            usageCount: 1,
            isFeatured: existing.isFeatured,
          );
        }
      }
    }
    final list = merged.values.toList();
    list.sort((a, b) {
      final usageCmp = b.usageCount.compareTo(a.usageCount);
      if (usageCmp != 0) return usageCmp;
      if (a.isFeatured != b.isFeatured) return a.isFeatured ? -1 : 1;
      return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
    });
    return list;
  }

  Future<void> fetchTagsFromSupabase({bool force = false}) async {
    if (_disposed || !SupabaseConfig.isConfigured) return;
    if (_tagsLoadedFromRemote && !force) return;
    try {
      final client = SupabaseConfig.client!;
      final dynamic rows = await client
          .from('community_tags')
          .select('slug, display_name, category, usage_count, is_featured')
          .order('usage_count', ascending: false)
          .limit(100);
      if (rows is List) {
        for (final item in rows.whereType<Map>()) {
          final map = Map<String, dynamic>.from(item);
          final slug = map['slug']?.toString().trim().toLowerCase() ?? '';
          final display = map['display_name']?.toString().trim() ?? '';
          if (slug.isEmpty || display.isEmpty) continue;
          _tagsBySlug[slug] = CommunityTag(
            slug: slug,
            displayName: display,
            category: map['category']?.toString().trim() ?? 'general',
            usageCount: (map['usage_count'] as num?)?.toInt() ?? 0,
            isFeatured: map['is_featured'] == true,
          );
        }
      }
      _tagsLoadedFromRemote = true;
      if (!_disposed) notifyListeners();
    } catch (e) {
      debugPrint('[CommunityRepository] fetchTagsFromSupabase skipped: $e');
    }
  }

  Future<List<CommunityTag>> searchTagsRemote(
    String query, {
    int limit = 12,
  }) async {
    final String clean = CommunityTag.normalizeSlug(query);
    final Map<String, CommunityTag> results = <String, CommunityTag>{};

    if (SupabaseConfig.isConfigured) {
      try {
        final client = SupabaseConfig.client!;
        dynamic rows;
        try {
          rows = await client.rpc(
            'search_community_tags',
            params: <String, dynamic>{'p_query': clean, 'p_limit': limit},
          );
        } catch (_) {
          var q = client
              .from('community_tags')
              .select('slug, display_name, category, usage_count, is_featured');
          if (clean.isNotEmpty) {
            q = q.ilike('slug', '%$clean%');
          }
          rows = await q
              .order('usage_count', ascending: false)
              .limit(limit);
        }
        if (rows is List) {
          for (final item in rows.whereType<Map>()) {
            final map = Map<String, dynamic>.from(item);
            final slug = map['slug']?.toString().trim().toLowerCase() ?? '';
            final display = map['display_name']?.toString().trim() ?? '';
            if (slug.isEmpty || display.isEmpty) continue;
            final tag = CommunityTag(
              slug: slug,
              displayName: display,
              category: map['category']?.toString().trim() ?? 'general',
              usageCount: (map['usage_count'] as num?)?.toInt() ?? 0,
              isFeatured: map['is_featured'] == true,
            );
            _tagsBySlug[slug] = tag;
            results[slug] = tag;
          }
        }
      } catch (e) {
        debugPrint('[CommunityRepository] searchTagsRemote fallback: $e');
      }
    }

    for (final tag in trendingTags) {
      if (results.containsKey(tag.slug)) continue;
      if (clean.isEmpty ||
          tag.slug.contains(clean) ||
          tag.displayName.toLowerCase().contains(clean)) {
        results[tag.slug] = tag;
      }
    }

    final list = results.values.toList();
    list.sort((a, b) {
      if (clean.isNotEmpty) {
        final aExact = a.slug == clean ? 0 : (a.slug.startsWith(clean) ? 1 : 2);
        final bExact = b.slug == clean ? 0 : (b.slug.startsWith(clean) ? 1 : 2);
        if (aExact != bExact) return aExact.compareTo(bExact);
      }
      final usageCmp = b.usageCount.compareTo(a.usageCount);
      if (usageCmp != 0) return usageCmp;
      return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
    });
    return list.take(limit).toList(growable: false);
  }

  /// Creates or returns an existing normalized `#hashtag` in `community_tags`.
  Future<CommunityTag> createTag(
    String rawName, {
    String category = 'general',
  }) async {
    final String display = CommunityTag.sanitizeDisplayName(rawName);
    final String slug = display.toLowerCase();
    if (slug.length < 2 || slug.length > 40) {
      throw ArgumentError(
        'Tag must be 2–40 characters using letters, numbers, hyphens, or underscores.',
      );
    }
    final CommunityTag? existing = _tagsBySlug[slug];
    if (existing != null) return existing;

    final String cleanCategory =
        category.trim().isEmpty ? 'general' : category.trim();
    final CommunityTag created = CommunityTag(
      slug: slug,
      displayName: display,
      category: cleanCategory,
      usageCount: 0,
      isFeatured: false,
    );

    if (SupabaseConfig.isConfigured) {
      final client = SupabaseConfig.client!;
      final String? actor = client.auth.currentUser?.id;
      if (actor != null && _isUuid(actor)) {
        try {
          await client.from('community_tags').upsert({
            'slug': slug,
            'display_name': display,
            'category': cleanCategory,
            'created_by': actor,
            'usage_count': 0,
            'recent_7d_count': 0,
            'is_featured': false,
          }, onConflict: 'slug', ignoreDuplicates: true);
        } catch (e) {
          debugPrint('[CommunityRepository] createTag remote upsert skipped: $e');
        }
      }
    }

    _tagsBySlug[slug] = created;
    if (!_disposed) notifyListeners();
    return created;
  }

  // -------------------------------------------------------------------------
  // Remote Mentions, Handle Lookup, Tickers, Post Search & Link Previews
  // -------------------------------------------------------------------------
  final Map<String, CommunityAuthor> _authorsByHandleCache =
      <String, CommunityAuthor>{};
  final Map<String, CommunityLinkPreview?> _linkPreviewCache =
      <String, CommunityLinkPreview?>{};
  final Map<String, Future<CommunityLinkPreview?>> _inFlightLinkPreviews =
      <String, Future<CommunityLinkPreview?>>{};

  /// Resolves an `@handle` to a [CommunityAuthor], checking local caches first
  /// and falling back to the server `get_profile_by_handle` RPC.
  Future<CommunityAuthor?> fetchAuthorByHandle(String rawHandle) async {
    final String clean = rawHandle
        .trim()
        .replaceFirst(RegExp(r'^@+'), '')
        .toLowerCase();
    if (clean.isEmpty) return null;

    if (currentAuthor.cleanHandle.toLowerCase() == clean) {
      return currentAuthor;
    }
    final CommunityAuthor? memHit = _authorsByHandleCache[clean];
    if (memHit != null) return memHit;

    for (final author in allKnownAuthors) {
      if (author.cleanHandle.toLowerCase() == clean) {
        _authorsByHandleCache[clean] = author;
        return author;
      }
    }

    if (!SupabaseConfig.isConfigured) return null;
    try {
      final client = SupabaseConfig.client!;
      Map<String, dynamic>? row;
      try {
        final dynamic rpcRes = await client.rpc(
          'get_profile_by_handle',
          params: <String, dynamic>{'p_handle': clean},
        );
        if (rpcRes is List && rpcRes.isNotEmpty && rpcRes.first is Map) {
          row = Map<String, dynamic>.from(rpcRes.first as Map);
        } else if (rpcRes is Map) {
          row = Map<String, dynamic>.from(rpcRes);
        }
      } catch (_) {
        final dynamic directRes = await client
            .from('profiles')
            .select(
              'id, handle, display_name, avatar_url, bio, role, verified, '
              'subscription_tier, followers_count, following_count, posts_count',
            )
            .ilike('handle', clean)
            .maybeSingle();
        if (directRes is Map) {
          row = Map<String, dynamic>.from(directRes);
        }
      }
      if (row == null) return null;
      final String authorId = row['id']?.toString() ?? '';
      if (authorId.isEmpty || _blockedUsers.contains(authorId)) return null;
      final CommunityAuthor author = mapProfileToCommunityAuthor(
        authorId: authorId,
        authorProfile: row,
        isFollowing: _followedAuthorIds.contains(authorId),
      );
      _authorsByHandleCache[clean] = author;
      return author;
    } catch (e) {
      debugPrint('[CommunityRepository] fetchAuthorByHandle error: $e');
      return null;
    }
  }

  /// Searches community user profiles remotely via `search_community_mentions`
  /// RPC, merged with locally known authors for instant responsiveness.
  Future<List<CommunityAuthor>> searchProfilesRemote(
    String query, {
    int limit = 10,
  }) async {
    final String clean = query
        .trim()
        .replaceFirst(RegExp(r'^@+'), '')
        .toLowerCase();
    final Map<String, CommunityAuthor> byId = <String, CommunityAuthor>{};

    if (SupabaseConfig.isConfigured && clean.isNotEmpty) {
      try {
        final client = SupabaseConfig.client!;
        dynamic rows;
        try {
          rows = await client.rpc(
            'search_community_mentions',
            params: <String, dynamic>{'p_query': clean, 'p_limit': limit},
          );
        } catch (_) {
          rows = await client
              .from('profiles')
              .select(
                'id, handle, display_name, avatar_url, role, verified, subscription_tier',
              )
              .or('handle.ilike.%$clean%,display_name.ilike.%$clean%')
              .limit(limit);
        }
        if (rows is List) {
          for (final item in rows.whereType<Map>()) {
            final map = Map<String, dynamic>.from(item);
            final String id = map['id']?.toString() ?? '';
            if (id.isEmpty || _blockedUsers.contains(id)) continue;
            final author = mapProfileToCommunityAuthor(
              authorId: id,
              authorProfile: map,
              isFollowing: _followedAuthorIds.contains(id),
            );
            byId[id] = author;
            if (author.cleanHandle.isNotEmpty) {
              _authorsByHandleCache[author.cleanHandle.toLowerCase()] = author;
            }
          }
        }
      } catch (e) {
        debugPrint('[CommunityRepository] searchProfilesRemote fallback: $e');
      }
    }

    for (final author in allKnownAuthors) {
      if (byId.containsKey(author.id) || _blockedUsers.contains(author.id)) {
        continue;
      }
      if (clean.isEmpty ||
          author.cleanHandle.toLowerCase().contains(clean) ||
          author.displayName.toLowerCase().contains(clean)) {
        byId[author.id] = author;
      }
    }

    final list = byId.values.toList();
    list.sort((a, b) {
      final aFollowed = _followedAuthorIds.contains(a.id) ? 0 : 1;
      final bFollowed = _followedAuthorIds.contains(b.id) ? 0 : 1;
      if (aFollowed != bFollowed) return aFollowed.compareTo(bFollowed);
      if (clean.isNotEmpty) {
        final aStarts = a.cleanHandle.toLowerCase().startsWith(clean) ? 0 : 1;
        final bStarts = b.cleanHandle.toLowerCase().startsWith(clean) ? 0 : 1;
        if (aStarts != bStarts) return aStarts.compareTo(bStarts);
      }
      return b.followers.compareTo(a.followers);
    });
    return list.take(limit).toList(growable: false);
  }

  static const List<({String ticker, String name, String exchange})>
  _curatedCommunityTickers = <({String ticker, String name, String exchange})>[
    (ticker: 'NIFTY', name: 'Nifty 50 Index', exchange: 'NSE'),
    (ticker: 'BANKNIFTY', name: 'Nifty Bank Index', exchange: 'NSE'),
    (ticker: 'SENSEX', name: 'BSE Sensex', exchange: 'BSE'),
    (ticker: 'RELIANCE', name: 'Reliance Industries', exchange: 'NSE'),
    (ticker: 'HDFCBANK', name: 'HDFC Bank', exchange: 'NSE'),
    (ticker: 'ICICIBANK', name: 'ICICI Bank', exchange: 'NSE'),
    (ticker: 'TCS', name: 'Tata Consultancy Services', exchange: 'NSE'),
    (ticker: 'INFY', name: 'Infosys', exchange: 'NSE'),
    (ticker: 'SBIN', name: 'State Bank of India', exchange: 'NSE'),
    (ticker: 'BAJFINANCE', name: 'Bajaj Finance', exchange: 'NSE'),
    (ticker: 'M&M', name: 'Mahindra & Mahindra', exchange: 'NSE'),
    (ticker: 'L&T', name: 'Larsen & Toubro', exchange: 'NSE'),
    (ticker: 'TATAMOTORS', name: 'Tata Motors', exchange: 'NSE'),
    (ticker: 'AAPL', name: 'Apple Inc.', exchange: 'NASDAQ'),
    (ticker: 'NVDA', name: 'NVIDIA Corp.', exchange: 'NASDAQ'),
    (ticker: 'MSFT', name: 'Microsoft Corp.', exchange: 'NASDAQ'),
    (ticker: 'TSLA', name: 'Tesla Inc.', exchange: 'NASDAQ'),
    (ticker: 'SPY', name: 'SPDR S&P 500 ETF', exchange: 'NYSE'),
    (ticker: 'BTC', name: 'Bitcoin', exchange: 'CRYPTO'),
    (ticker: 'ETH', name: 'Ethereum', exchange: 'CRYPTO'),
    (ticker: 'SOL', name: 'Solana', exchange: 'CRYPTO'),
    (ticker: 'XAUUSD', name: 'Gold Spot / USD', exchange: 'FX'),
    (ticker: 'EURUSD', name: 'Euro / US Dollar', exchange: 'FX'),
  ];

  /// Searches tradable `$tickers` for Community autocomplete while respecting
  /// Market Intelligence tier boundaries (Free users stay on the curated
  /// Community preview catalog without querying full Market Intelligence).
  Future<List<({String ticker, String name, String exchange})>>
  searchMarketTickersRemote(String query, {int limit = 10}) async {
    final String clean = query
        .trim()
        .replaceFirst(RegExp(r'^\$+'), '')
        .toUpperCase();
    final Map<String, ({String ticker, String name, String exchange})> results =
        <String, ({String ticker, String name, String exchange})>{};

    // Full Market Intelligence ticker directory lookup is restricted to
    // Basic/Pro subscribers; Free users use the Community preview catalog.
    final bool canQueryFullMarket = AppEntitlement.marketIntelligence.allows(
      AppSession.instance.tier.value,
    );
    if (SupabaseConfig.isConfigured && canQueryFullMarket && clean.isNotEmpty) {
      try {
        final client = SupabaseConfig.client!;
        final dynamic rows = await client
            .from('tickers')
            .select('symbol, name, exchange')
            .or('symbol.ilike.%$clean%,name.ilike.%$clean%')
            .limit(limit);
        if (rows is List) {
          for (final item in rows.whereType<Map>()) {
            final symbol = item['symbol']?.toString().trim().toUpperCase() ?? '';
            if (symbol.isEmpty) continue;
            results[symbol] = (
              ticker: symbol,
              name: item['name']?.toString().trim() ?? symbol,
              exchange: item['exchange']?.toString().trim() ?? 'MKT',
            );
          }
        }
      } catch (e) {
        debugPrint('[CommunityRepository] searchMarketTickersRemote fallback: $e');
      }
    }

    for (final item in _curatedCommunityTickers) {
      if (results.containsKey(item.ticker)) continue;
      if (clean.isEmpty ||
          item.ticker.contains(clean) ||
          item.name.toUpperCase().contains(clean)) {
        results[item.ticker] = item;
      }
    }
    for (final post in _forYouPosts) {
      for (final t in post.tickers) {
        final sym = t.trim().replaceFirst(RegExp(r'^\$+'), '').toUpperCase();
        if (sym.isEmpty || results.containsKey(sym)) continue;
        if (clean.isEmpty || sym.contains(clean)) {
          results[sym] = (ticker: sym, name: 'Community ticker', exchange: 'FEED');
        }
      }
    }

    final list = results.values.toList();
    list.sort((a, b) {
      if (clean.isNotEmpty) {
        final aRank = a.ticker == clean ? 0 : (a.ticker.startsWith(clean) ? 1 : 2);
        final bRank = b.ticker == clean ? 0 : (b.ticker.startsWith(clean) ? 1 : 2);
        if (aRank != bRank) return aRank.compareTo(bRank);
      }
      return a.ticker.compareTo(b.ticker);
    });
    return list.take(limit).toList(growable: false);
  }

  /// Searches posts server-side across full history using `search_community_posts`
  /// RPC, hydrating matching post IDs and falling back to local filtering.
  Future<List<CommunityPost>> searchPostsRemote({
    String? query,
    String? tag,
    String? topic,
    String? ticker,
    int limit = 30,
    int offset = 0,
  }) async {
    final String? cleanQuery =
        query?.trim().isNotEmpty == true ? query!.trim() : null;
    final String? cleanTag = tag?.trim().isNotEmpty == true
        ? CommunityTag.normalizeSlug(tag!)
        : null;
    final String? cleanTopic =
        topic?.trim().isNotEmpty == true ? topic!.trim() : null;
    final String? cleanTicker = ticker?.trim().isNotEmpty == true
        ? ticker!.trim().replaceFirst(RegExp(r'^\$+'), '').toUpperCase()
        : null;

    if (SupabaseConfig.isConfigured) {
      try {
        final client = SupabaseConfig.client!;
        final dynamic rows = await client.rpc(
          'search_community_posts',
          params: <String, dynamic>{
            'p_query': cleanQuery,
            'p_tag': cleanTag,
            'p_topic': cleanTopic,
            'p_ticker': cleanTicker,
            'p_limit': limit,
            'p_offset': offset,
          },
        );
        if (rows is List) {
          final List<String> matchedIds = rows
              .whereType<Map>()
              .map((m) => m['id']?.toString() ?? '')
              .where((id) => id.isNotEmpty)
              .toList(growable: false);
          if (matchedIds.isEmpty) return const <CommunityPost>[];

          final Map<String, CommunityPost> hydrated = <String, CommunityPost>{};
          final List<String> missingIds = <String>[];
          for (final id in matchedIds) {
            final cached = findPost(id);
            if (cached != null) {
              hydrated[id] = cached;
            } else {
              missingIds.add(id);
            }
          }
          if (missingIds.isNotEmpty) {
            final page = await _fetchPostsPage(
              client: client,
              targetUserId: _resolveUserId(),
              offset: 0,
              limit: missingIds.length,
              postIds: missingIds,
            );
            for (final post in page.posts) {
              hydrated[post.id] = post;
            }
          }
          return matchedIds
              .map((id) => hydrated[id])
              .whereType<CommunityPost>()
              .toList(growable: false);
        }
      } catch (e) {
        debugPrint('[CommunityRepository] searchPostsRemote fallback: $e');
      }
    }

    // Local fallback across loaded posts
    final qLower = cleanQuery?.toLowerCase();
    return _forYouPosts
        .where((p) {
          if (_blockedUsers.contains(p.author.id)) return false;
          if (cleanTag != null) {
            final matchesTag =
                p.tags.any((t) => CommunityTag.normalizeSlug(t) == cleanTag) ||
                p.body.toLowerCase().contains('#$cleanTag');
            if (!matchesTag) return false;
          }
          if (cleanTopic != null) {
            final matchesTopic =
                (p.topic != null &&
                    CommunityTopic.normalizeSlug(p.topic!) ==
                        CommunityTopic.normalizeSlug(cleanTopic)) ||
                p.tags.any(
                  (t) =>
                      CommunityTopic.normalizeSlug(t) ==
                      CommunityTopic.normalizeSlug(cleanTopic),
                );
            if (!matchesTopic) return false;
          }
          if (cleanTicker != null) {
            final matchesTicker =
                p.tickers.any(
                  (t) =>
                      t.replaceFirst(RegExp(r'^\$+'), '').toUpperCase() ==
                      cleanTicker,
                ) ||
                p.body.toUpperCase().contains('\$$cleanTicker');
            if (!matchesTicker) return false;
          }
          if (qLower != null) {
            final hay =
                '${p.body} ${p.author.displayName} ${p.author.handle} ${p.tags.join(' ')} ${p.tickers.join(' ')}'
                    .toLowerCase();
            if (!hay.contains(qLower)) return false;
          }
          return true;
        })
        .skip(offset)
        .take(limit)
        .toList(growable: false);
  }

  /// Fetches cached OpenGraph metadata for an external HTTPS URL via the
  /// `fetch-link-preview` Supabase Edge Function (deduplicated in memory).
  Future<CommunityLinkPreview?> fetchLinkPreview(String rawUrl) async {
    final String trimmed = rawUrl.trim();
    final Uri? uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.trim().isEmpty) {
      return null;
    }
    final String normalized = uri.toString();
    if (_linkPreviewCache.containsKey(normalized)) {
      return _linkPreviewCache[normalized];
    }
    final Future<CommunityLinkPreview?>? existing =
        _inFlightLinkPreviews[normalized];
    if (existing != null) return existing;

    final Future<CommunityLinkPreview?> task = () async {
      if (!SupabaseConfig.isConfigured) {
        final fallback = CommunityLinkPreview(
          title: uri.host,
          domain: uri.host,
          url: normalized,
        );
        _linkPreviewCache[normalized] = fallback;
        return fallback;
      }
      try {
        final client = SupabaseConfig.client!;
        final FunctionResponse res = await client.functions.invoke(
          'fetch-link-preview',
          body: <String, dynamic>{'url': normalized},
        );
        final dynamic data = res.data;
        if (data is Map) {
          final map = Map<String, dynamic>.from(data);
          final preview = CommunityLinkPreview.fromJson(<String, dynamic>{
            ...map,
            'url': map['url'] ?? normalized,
          });
          _linkPreviewCache[normalized] = preview;
          return preview;
        }
      } catch (e) {
        debugPrint('[CommunityRepository] fetchLinkPreview skipped: $e');
      }
      _linkPreviewCache[normalized] = null;
      return null;
    }();

    _inFlightLinkPreviews[normalized] = task;
    try {
      return await task;
    } finally {
      _inFlightLinkPreviews.remove(normalized);
    }
  }

  Future<bool> toggleJoinTopic(CommunityTopic topic) async {
    final String slug = CommunityTopic.normalizeSlug(topic.slug);
    final bool wasJoined = _joinedTopicSlugs.contains(slug);
    final CommunityTopic existing =
        _topicsBySlug[slug] ?? topic.copyWith(isJoined: wasJoined);

    void apply(bool joined) {
      if (joined) {
        _joinedTopicSlugs.add(slug);
      } else {
        _joinedTopicSlugs.remove(slug);
      }
      final int delta = joined == wasJoined ? 0 : (joined ? 1 : -1);
      final int nextMembers = (existing.membersCount + delta).clamp(0, 9999999);
      _topicsBySlug[slug] = existing.copyWith(
        membersCount: nextMembers,
        isJoined: joined,
      );
      if (!_disposed) notifyListeners();
    }

    apply(!wasJoined);

    if (!SupabaseConfig.isConfigured) {
      return !wasJoined;
    }
    final client = SupabaseConfig.client!;
    final String? actor = client.auth.currentUser?.id;
    if (actor == null || !_isUuid(actor)) {
      return !wasJoined;
    }
    try {
      // Ensure custom topic exists in public.community_topics before joining.
      try {
        await client.from('community_topics').upsert({
          'slug': slug,
          'name': existing.name,
          'emoji': existing.emoji,
          'description': existing.description,
          'created_by': actor,
        }, onConflict: 'slug', ignoreDuplicates: true);
      } catch (_) {}

      if (wasJoined) {
        await client
            .from('community_topic_memberships')
            .delete()
            .eq('topic_slug', slug)
            .eq('user_id', actor);
      } else {
        await client.from('community_topic_memberships').upsert({
          'topic_slug': slug,
          'user_id': actor,
        }, onConflict: 'topic_slug,user_id');
      }
      return !wasJoined;
    } catch (e) {
      debugPrint('[CommunityRepository] toggleJoinTopic error: $e');
      apply(wasJoined);
      return wasJoined;
    }
  }

  /// Suppresses self-triggered realtime refetches briefly after local mutations.
  void suppressRealtimeEcho([Duration duration = const Duration(seconds: 3)]) {
    _suppressRealtimeUntil = DateTime.now().add(duration);
  }

  String _resolveUserId() {
    if (SupabaseConfig.isConfigured) {
      final user = SupabaseConfig.client?.auth.currentUser;
      if (user != null && user.id.isNotEmpty) {
        return user.id;
      }
      final sessionUser = SupabaseConfig.client?.auth.currentSession?.user;
      if (sessionUser != null && sessionUser.id.isNotEmpty) {
        return sessionUser.id;
      }
    }
    final stored =
        SupabaseAuthBackendService.instance.currentUserProfile?.id ??
        AuthBackendService.instance.currentUserProfile?.id;
    if (stored != null && stored.isNotEmpty) {
      return stored;
    }
    return '';
  }

  bool _isUuid(String? id) => id != null && _uuidRegex.hasMatch(id);

  static const String _commentReactionsPrefsPrefix = 'alphajournal_comment_rx_';

  Future<Map<String, String>> _loadLocalCommentReactions(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final effectiveId = userId.trim().isEmpty ? 'guest' : userId.trim();
      final raw = prefs.getString('$_commentReactionsPrefsPrefix$effectiveId');
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        return decoded.map((k, v) => MapEntry(k, v.toString()));
      }
    } catch (_) {}
    return {};
  }

  Future<void> _saveLocalCommentReaction(
    String userId,
    String commentId,
    String? reaction,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final effectiveId = userId.trim().isEmpty ? 'guest' : userId.trim();
      final key = '$_commentReactionsPrefsPrefix$effectiveId';
      final current = await _loadLocalCommentReactions(effectiveId);
      if (reaction != null && reaction.isNotEmpty) {
        current[commentId] = reaction;
      } else {
        current.remove(commentId);
      }
      await prefs.setString(key, jsonEncode(current));
    } catch (_) {}
  }

  Duration get _effectivePollInterval {
    if (newPostsPollIntervalOverride != null) {
      return newPostsPollIntervalOverride!;
    }
    return _isRealtimeConnected
        ? _realtimeConnectedPollInterval
        : _realtimeDegradedPollInterval;
  }

  /// Hydrates the feed, follows, notifications, news, and recent viewed IDs
  /// from persistent storage so cold app restarts render instantaneously
  /// without re-downloading entire backend collections.
  Future<bool> hydrateFromPersistentCache({String? actorOverride}) async {
    final String actor = actorOverride ?? _resolveUserId();
    try {
      final viewed = await StaleCacheStore.readRecentIdSet(
        _viewedPostsNamespace,
        actor: actor,
      );
      if (viewed.isNotEmpty) {
        _viewedPostIds.addAll(viewed);
      }

      final envelope = await StaleCacheStore.read<CommunityFeedCacheSnapshot>(
        _feedCacheNamespace,
        actor: actor,
        decode: CommunityCacheCodec.decodeSnapshot,
        expectedVersion: CommunityCacheCodec.schemaVersion,
        maxAge: _feedMaxStaleAge,
      );
      if (envelope == null || _disposed) return false;
      final snap = envelope.data;
      if (snap.posts.isEmpty && snap.notifications.isEmpty) return false;

      _forYouPosts = List<CommunityPost>.from(snap.posts);
      if (snap.bookmarkedPosts.isNotEmpty) {
        _bookmarkedPosts = List<CommunityPost>.from(snap.bookmarkedPosts);
      }
      if (snap.suggestedTraders.isNotEmpty) {
        _suggestedTraders = List<CommunityAuthor>.from(snap.suggestedTraders);
        _leaderboard = _rankLeaderboardEntries(
          authors: _suggestedTraders,
          period: '1M',
        );
        _leaderboardByPeriod['1M'] = _leaderboard;
      }
      if (snap.followedAuthorIds.isNotEmpty ||
          snap.followerAuthorIds.isNotEmpty) {
        _followedAuthorIds
          ..clear()
          ..addAll(snap.followedAuthorIds);
        _followerAuthorIds
          ..clear()
          ..addAll(snap.followerAuthorIds);
        _hasLoadedFollows = true;
        _followLoadedForUserId = actor;
      }
      if (snap.outgoingBlockedUserIds.isNotEmpty ||
          snap.incomingBlockedUserIds.isNotEmpty) {
        _outgoingBlockedUserIds = Set<String>.from(snap.outgoingBlockedUserIds);
        _incomingBlockedUserIds = Set<String>.from(snap.incomingBlockedUserIds);
        _blockedUsers = <String>{
          ..._outgoingBlockedUserIds,
          ..._incomingBlockedUserIds,
        };
      }
      _authorFollowersCount.addAll(snap.authorFollowersCount);
      _authorFollowingCount.addAll(snap.authorFollowingCount);
      if (snap.notifications.isNotEmpty) {
        _notifications = List<CommunityNotificationItem>.from(
          snap.notifications,
        );
      }
      if (snap.news.isNotEmpty) {
        _news = List<CommunityNewsItem>.from(snap.news);
      }
      if (snap.trending.isNotEmpty) {
        _trending = List<CommunityTrendItem>.from(snap.trending);
      }
      _loadedPostRows = snap.loadedPostRows > 0
          ? snap.loadedPostRows
          : _forYouPosts.length;
      _hasMorePosts = snap.hasMorePosts;
      _feedWatermarkCreatedAt =
          envelope.watermark ?? _computeNewestPostCreatedAt(_forYouPosts);
      _lastFeedSyncedAt = envelope.cachedAt;
      _hydratedFromCache = true;
      _hasCompletedInitialFeedFetch = _forYouPosts.isNotEmpty;
      _rebuildDerivedFeedCollections();
      _rebuildBookmarks();
      if (!_disposed) notifyListeners();
      return true;
    } catch (e) {
      debugPrint('[CommunityRepository] hydrateFromPersistentCache error: $e');
      return false;
    }
  }

  /// Schedules a coalesced disk write of the current community state without
  /// holding a long-lived timer open across widget test tearDown boundaries.
  void _schedulePersistCache() {
    if (_disposed || _persistCacheScheduled) return;
    _persistCacheScheduled = true;
    scheduleMicrotask(() {
      _persistCacheScheduled = false;
      if (!_disposed) {
        unawaited(persistCacheNow());
      }
    });
  }

  /// Immediately persists the current community snapshot to `StaleCacheStore`.
  Future<bool> persistCacheNow({String? actorOverride}) async {
    if (_disposed) return false;
    final String actor = actorOverride ?? _resolveUserId();
    if (_pendingViewedCacheIds.isNotEmpty) {
      final List<String> viewedBatch = _pendingViewedCacheIds.toList();
      _pendingViewedCacheIds.clear();
      await StaleCacheStore.addToRecentIdSet(
        _viewedPostsNamespace,
        viewedBatch,
        actor: actor,
      );
    }
    final snapshot = CommunityFeedCacheSnapshot(
      posts: _forYouPosts,
      bookmarkedPosts: _bookmarkedPosts,
      suggestedTraders: _suggestedTraders,
      followedAuthorIds: _followedAuthorIds,
      followerAuthorIds: _followerAuthorIds,
      outgoingBlockedUserIds: _outgoingBlockedUserIds,
      incomingBlockedUserIds: _incomingBlockedUserIds,
      authorFollowersCount: _authorFollowersCount,
      authorFollowingCount: _authorFollowingCount,
      notifications: _notifications,
      news: _news,
      trending: _trending,
      loadedPostRows: _loadedPostRows,
      hasMorePosts: _hasMorePosts,
    );
    final watermark =
        _feedWatermarkCreatedAt ?? _computeNewestPostCreatedAt(_forYouPosts);
    return StaleCacheStore.write(
      _feedCacheNamespace,
      actor: actor,
      data: CommunityCacheCodec.encodeSnapshotBounded(snapshot),
      watermark: watermark,
      version: CommunityCacheCodec.schemaVersion,
    );
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    final bool hydrated = await hydrateFromPersistentCache();
    if (_disposed) return;

    if (SupabaseConfig.isConfigured) {
      _initRealtime();
      subscribeToRealtimeNotifications();
      unawaited(fetchTopicsFromSupabase());
      unawaited(fetchTagsFromSupabase());
      final bool invalidatedByFreshLaunch =
          StaleCacheStore.isInvalidatedByFreshLaunch(_lastFeedSyncedAt);
      if (hydrated && _forYouPosts.isNotEmpty && !invalidatedByFreshLaunch) {
        // Warm SWR path (not a fresh open): keep showing cached feed and
        // surface any newly published posts via the "X new posts" pill.
        unawaited(checkForNewPostsNow());
        final bool isFresh =
            _lastFeedSyncedAt != null &&
            DateTime.now().toUtc().difference(_lastFeedSyncedAt!) <=
                _feedFreshTtl;
        unawaited(syncVisibleAuthorProfiles(force: !isFresh));
        // Reconcile cached IDs even while the general feed snapshot is fresh:
        // hard-deleted rows are absent from the server response and must not
        // remain visible just because the realtime delete broadcast was missed.
        unawaited(syncVisiblePostCounters());
        if (!isFresh) {
          unawaited(fetchNewNotificationsFromSupabase());
        }
      } else {
        // Fresh app/web open (or empty cache): automatically refresh the live
        // feed, notifications, and author profiles while keeping hydrated
        // cached posts visible as instant first paint / offline fallback.
        await fetchFromSupabase();
        if (!_disposed) {
          unawaited(fetchNewNotificationsFromSupabase());
          unawaited(syncVisibleAuthorProfiles(force: true));
        }
      }
    }
  }

  void _ensureVisibilityListener() {
    if (_visibilityListenerAttached || _disposed) return;
    _visibilityListenerAttached = true;
    AppVisibility.instance.addListener(_onVisibilityChanged);
  }

  void _onVisibilityChanged(bool isVisible) {
    if (_disposed) return;
    if (!isVisible) {
      _newPostsPollTimer?.cancel();
      _newPostsPollTimer = null;
      _countersPollTimer?.cancel();
      _countersPollTimer = null;
      return;
    }
    if (_newPostsWatchers > 0 && _newPostsPollTimer == null) {
      _startNewPostsPollTimer();
    }
    if (SupabaseConfig.isConfigured && !_isRealtimeConnected) {
      _resubscribeRealtimeOnResume();
    }
    if (_pendingRealtimeRefresh) {
      _pendingRealtimeRefresh = false;
      _scheduleRealtimeRefresh();
    }
    if (_newPostsWatchers > 0 &&
        (SupabaseConfig.isConfigured || enablePollingWithoutSupabase)) {
      unawaited(checkForNewPosts());
      unawaited(syncVisiblePostCounters());
    }
  }

  void _resubscribeRealtimeOnResume() {
    if (_disposed || !SupabaseConfig.isConfigured) return;
    final client = SupabaseConfig.client;
    if (client == null) return;
    final oldFeed = _realtimeChannel;
    final oldFollows = _followsChannel;
    final oldNotifs = _notificationsChannel;
    final String? activeCommentsPost = _activeCommentsPostId;
    _realtimeChannel = null;
    _followsChannel = null;
    _notificationsChannel = null;
    _notificationsSubscribedUserId = null;
    _subscribedToRealtime = false;
    if (oldFeed != null) {
      unawaited(client.removeChannel(oldFeed).catchError((_) => ''));
    }
    if (oldFollows != null) {
      unawaited(client.removeChannel(oldFollows).catchError((_) => ''));
    }
    if (oldNotifs != null) {
      unawaited(client.removeChannel(oldNotifs).catchError((_) => ''));
    }
    _initRealtime();
    subscribeToRealtimeNotifications();
    if (activeCommentsPost != null) {
      unwatchPostComments();
      watchPostComments(activeCommentsPost);
    }
  }

  /// Registers an active feed watcher so new posts are checked while the feed
  /// is visible (supplementing Supabase Realtime push events at a low-egress
  /// safety-net cadence).
  void beginNewPostsPolling() {
    if (_disposed) return;
    _newPostsWatchers++;
    _ensureVisibilityListener();
    if (_newPostsWatchers == 1) {
      _startNewPostsPollTimer();
      if ((SupabaseConfig.isConfigured || enablePollingWithoutSupabase) &&
          _hasCompletedInitialFeedFetch &&
          AppVisibility.instance.isVisible) {
        unawaited(checkForNewPosts());
      }
    }
  }

  /// Unregisters an active feed watcher and stops the poll timer when none remain.
  void endNewPostsPolling() {
    if (_newPostsWatchers <= 0) return;
    _newPostsWatchers--;
    if (_newPostsWatchers == 0) {
      _newPostsPollTimer?.cancel();
      _newPostsPollTimer = null;
      _countersPollTimer?.cancel();
      _countersPollTimer = null;
    }
  }

  void _startNewPostsPollTimer() {
    if (_disposed || _newPostsWatchers <= 0) return;
    if (!SupabaseConfig.isConfigured && !enablePollingWithoutSupabase) return;
    _newPostsPollTimer?.cancel();
    _newPostsPollTimer = Timer.periodic(_effectivePollInterval, (_) {
      if (_disposed || _newPostsWatchers <= 0) {
        _newPostsPollTimer?.cancel();
        _newPostsPollTimer = null;
        return;
      }
      if (!AppVisibility.instance.isVisible ||
          _isLoading ||
          _isLoadingNewPosts) {
        return;
      }
      unawaited(checkForNewPosts());
      unawaited(syncVisiblePostCounters());
    });
    // Safety net so counters never stay stale for minutes while Realtime is
    // connected: a compact counters-only RPC every 45s while the feed is visible.
    _countersPollTimer?.cancel();
    _countersPollTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (_disposed || _newPostsWatchers <= 0) {
        _countersPollTimer?.cancel();
        _countersPollTimer = null;
        return;
      }
      if (!AppVisibility.instance.isVisible || _isLoading) return;
      unawaited(syncVisiblePostCounters());
    });
  }

  DateTime? _computeNewestPostCreatedAt(List<CommunityPost> posts) {
    DateTime? newest;
    for (final CommunityPost p in posts) {
      final utc = p.createdAt.toUtc();
      if (newest == null || utc.isAfter(newest)) {
        newest = utc;
      }
    }
    return newest;
  }

  CommunityAuthor? _findCachedAuthor(String authorId) {
    if (authorId.isEmpty) return null;
    for (final CommunityAuthor a in _suggestedTraders) {
      if (a.id == authorId) return a;
    }
    for (final CommunityPost p in _forYouPosts) {
      if (p.author.id == authorId) return p.author;
    }
    return null;
  }

  bool _queuePendingNewPost(String postId, {CommunityAuthor? author}) {
    if (postId.isEmpty ||
        _locallyCreatedPostIds.contains(postId) ||
        _forYouPosts.any((p) => p.id == postId)) {
      return false;
    }
    bool changed = false;
    if (!_pendingNewPostIds.contains(postId)) {
      _pendingNewPostIds.insert(0, postId);
      changed = true;
    }
    if (author != null) {
      final existing = _pendingNewPostAuthorsById[postId];
      if (existing == null || existing.avatarUrl != author.avatarUrl) {
        _pendingNewPostAuthorsById[postId] = author;
        changed = true;
      }
    }
    return changed;
  }

  bool _removePendingNewPost(String postId) {
    if (postId.isEmpty) return false;
    final removedId = _pendingNewPostIds.remove(postId);
    final removedAuthor = _pendingNewPostAuthorsById.remove(postId) != null;
    return removedId || removedAuthor;
  }

  /// Removes a post and every in-memory or persistent feed reference to it.
  ///
  /// A hard-deleted row is absent from counter/delta queries, so callers must
  /// treat absence as removal instead of retaining stale cached content.
  bool _removePostFromLocalState(
    String postId, {
    bool deleted = false,
  }) {
    if (postId.isEmpty) return false;
    _unavailablePostIds.add(postId);
    if (deleted) _deletedPostIds.add(postId);
    bool changed = _removePendingNewPost(postId);
    bool removeFrom(List<CommunityPost> posts) {
      final int before = posts.length;
      posts.removeWhere((CommunityPost post) => post.id == postId);
      return before != posts.length;
    }

    changed = removeFrom(_forYouPosts) || changed;
    changed = removeFrom(_followingPosts) || changed;
    changed = removeFrom(_signalPosts) || changed;
    changed = removeFrom(_bookmarkedPosts) || changed;
    changed = _commentsByPost.remove(postId) != null || changed;
    changed = _commentsSyncedAtByPost.remove(postId) != null || changed;
    changed = _pendingNewReplyIdsByPost.remove(postId) != null || changed;
    changed = _loadingNewRepliesByPost.remove(postId) != null || changed;
    changed = _networkReactions.remove(postId) != null || changed;
    changed = _networkReposts.remove(postId) != null || changed;
    _locallyCreatedPostIds.remove(postId);

    if (_activeCommentsPostId == postId) {
      unwatchPostComments(postId);
    }
    _rebuildDerivedFeedCollections();
    _rebuildBookmarks();
    unawaited(
      StaleCacheStore.remove(
        '$_commentsCacheNamespacePrefix$postId',
        actor: _resolveUserId(),
      ),
    );
    unawaited(
      EntityTickerLinksRepository.instance.removeLinks(
        entityType: 'community_post',
        entityId: postId,
      ),
    );
    _schedulePersistCache();
    return changed;
  }

  void _rebuildDerivedFeedCollections() {
    _followingPosts = _forYouPosts
        .where(
          (p) =>
              _followedAuthorIds.contains(p.author.id) ||
              followedReactionsForPost(p.id).isNotEmpty ||
              followedRepostsForPost(p.id).isNotEmpty,
        )
        .toList();
    _signalPosts = _forYouPosts.where((p) => p.tradeSetup != null).toList();
  }

  static const String feedBroadcastTopic = 'community:feed_updates';
  static const String feedBroadcastPostPublishedEvent = 'post_published';
  static const String feedBroadcastPostDeletedEvent = 'post_deleted';
  static const String feedBroadcastPostUpdatedEvent = 'post_updated';

  /// Lightweight ping sent whenever someone likes, comments on, or reposts a
  /// post so every other viewer refreshes that single post's counters live.
  static const String feedBroadcastPostEngagementEvent = 'post_engagement';

  final Set<String> _pendingCounterSyncIds = <String>{};
  Timer? _counterSyncTimer;
  Timer? _countersPollTimer;

  /// Coalesces engagement signals (broadcast pings, live notifications) into a
  /// single bounded counters RPC for just the affected posts.
  @visibleForTesting
  void scheduleTargetedCounterSync(String postId) {
    final String id = postId.trim();
    if (_disposed || id.isEmpty || !SupabaseConfig.isConfigured) return;
    _pendingCounterSyncIds.add(id);
    _counterSyncTimer?.cancel();
    _counterSyncTimer = Timer(const Duration(milliseconds: 600), () {
      _counterSyncTimer = null;
      if (_disposed || _pendingCounterSyncIds.isEmpty) return;
      final Set<String> ids = Set<String>.of(_pendingCounterSyncIds);
      _pendingCounterSyncIds.clear();
      unawaited(syncVisiblePostCounters(onlyIds: ids));
    });
  }

  void _broadcastEngagement(String postId) {
    if (postId.isEmpty) return;
    _broadcastFeedEvent(
      event: feedBroadcastPostEngagementEvent,
      payload: <String, dynamic>{'id': postId},
    );
  }

  /// Processes a lightweight Realtime Broadcast ping on `community:feed_updates`
  /// (replacing unfiltered `postgres_changes` WAL fanout on `community_posts`).
  @visibleForTesting
  void handleBroadcastPostEvent({
    required String event,
    required Map<String, dynamic> payload,
  }) {
    if (_disposed) return;
    final dynamic nested = payload['payload'];
    final Map<String, dynamic> record = nested is Map
        ? Map<String, dynamic>.from(nested)
        : Map<String, dynamic>.from(payload);
    if (event == feedBroadcastPostUpdatedEvent) {
      _schedulePostContentSync();
      return;
    }
    if (event == feedBroadcastPostEngagementEvent) {
      scheduleTargetedCounterSync(record['id']?.toString() ?? '');
      return;
    }
    final String rawEventType =
        record['event_type']?.toString().toUpperCase().trim() ?? '';
    final PostgresChangeEvent eventType =
        event == feedBroadcastPostDeletedEvent || rawEventType == 'DELETE'
        ? PostgresChangeEvent.delete
        : (rawEventType == 'UPDATE'
              ? PostgresChangeEvent.update
              : PostgresChangeEvent.insert);
    handleRealtimePostChange(
      eventType: eventType,
      newRecord: eventType == PostgresChangeEvent.delete
          ? const <String, dynamic>{}
          : record,
      oldRecord: eventType == PostgresChangeEvent.delete
          ? record
          : const <String, dynamic>{},
    );
  }

  void _broadcastFeedEvent({
    required String event,
    required Map<String, dynamic> payload,
  }) {
    final RealtimeChannel? channel = _realtimeChannel;
    if (!SupabaseConfig.isConfigured ||
        channel == null ||
        !_isRealtimeConnected) {
      return;
    }
    try {
      unawaited(
        channel
            .sendBroadcastMessage(event: event, payload: payload)
            .then<void>((_) {}, onError: (_) {}),
      );
    } catch (_) {}
  }

  void _schedulePostContentSync() {
    _postContentSyncTimer?.cancel();
    _postContentSyncTimer = Timer(const Duration(seconds: 2), () {
      _postContentSyncTimer = null;
      if (!_disposed && SupabaseConfig.isConfigured) {
        unawaited(syncVisiblePostCounters());
      }
    });
  }

  /// Processes a Supabase Realtime event on `public.community_posts` without
  /// triggering a disruptive full-feed reload.
  @visibleForTesting
  void handleRealtimePostChange({
    required PostgresChangeEvent eventType,
    required Map<String, dynamic> newRecord,
    Map<String, dynamic> oldRecord = const <String, dynamic>{},
  }) {
    if (_disposed) return;

    final String postId =
        (newRecord['id'] ?? oldRecord['id'])?.toString().trim() ?? '';
    if (postId.isEmpty) return;

    if (eventType == PostgresChangeEvent.delete) {
      _removePostFromLocalState(postId, deleted: true);
      if (!_disposed) notifyListeners();
      return;
    }

    final String authorId = newRecord['author_id']?.toString().trim() ?? '';
    final String targetUserId = _resolveUserId();
    final bool isPublic = newRecord['is_public'] == true;
    final String moderationStatus =
        newRecord['moderation_status']?.toString().toLowerCase().trim() ??
        'approved';
    final bool isVisibleToViewer =
        (isPublic && moderationStatus != 'rejected') ||
        (authorId.isNotEmpty && authorId == targetUserId);

    if (!isVisibleToViewer || _blockedUsers.contains(authorId)) {
      _removePendingNewPost(postId);
      if (authorId != targetUserId) {
        _removePostFromLocalState(postId);
      }
      if (!_disposed) notifyListeners();
      return;
    }
    _unavailablePostIds.remove(postId);

    // If this post is already rendered in the feed, update counters/flags in place
    // so the user's scroll position and pending-new-posts pill stay undisturbed.
    final int existingIndex = _forYouPosts.indexWhere((p) => p.id == postId);
    if (existingIndex >= 0) {
      final CommunityPost current = _forYouPosts[existingIndex];
      final int nextLikes =
          (newRecord['likes_count'] as num?)?.toInt() ?? current.likes;
      final int nextComments =
          (newRecord['comments_count'] as num?)?.toInt() ?? current.comments;
      final int nextReposts =
          (newRecord['reposts_count'] as num?)?.toInt() ?? current.reposts;
      final int nextViews =
          (newRecord['views_count'] as num?)?.toInt() ?? current.views;
      final bool nextPinned =
          newRecord['is_pinned'] as bool? ?? current.isPinned;
      final bool nextPublic =
          newRecord['is_public'] as bool? ?? current.isPublic;
      final String nextModStatus =
          newRecord['moderation_status']?.toString() ??
          current.moderationStatus;

      if (nextLikes != current.likes ||
          nextComments != current.comments ||
          nextReposts != current.reposts ||
          nextViews != current.views ||
          nextPinned != current.isPinned ||
          nextPublic != current.isPublic ||
          nextModStatus != current.moderationStatus) {
        final updated = current.copyWith(
          likes: nextLikes,
          comments: nextComments,
          reposts: nextReposts,
          views: nextViews,
          isPinned: nextPinned,
          isPublic: nextPublic,
          moderationStatus: nextModStatus,
        );
        _forYouPosts = List<CommunityPost>.of(_forYouPosts)
          ..[existingIndex] = updated;
        _rebuildDerivedFeedCollections();
        _schedulePersistCache();
        if (!_disposed) notifyListeners();
      }
      return;
    }

    // Never flag posts created locally in this session tab or still unpublished.
    if (!isPublic ||
        moderationStatus == 'rejected' ||
        _locallyCreatedPostIds.contains(postId)) {
      return;
    }

    // If this is an UPDATE on a post that was ALREADY public before (e.g. a like
    // or view counter increment on an older unpaginated post), ignore it.
    if (eventType == PostgresChangeEvent.update &&
        oldRecord.containsKey('is_public') &&
        oldRecord['is_public'] == true) {
      return;
    }

    // Guard against counter-update noise on older posts when oldRecord is empty.
    final DateTime? createdAt = DateTime.tryParse(
      newRecord['created_at']?.toString() ?? '',
    )?.toUtc();
    final DateTime? watermark =
        _feedWatermarkCreatedAt ?? _computeNewestPostCreatedAt(_forYouPosts);
    if (watermark != null &&
        createdAt != null &&
        createdAt.isBefore(watermark.subtract(_newPostPublishGraceWindow))) {
      return;
    }

    final CommunityAuthor? cachedAuthor = _findCachedAuthor(authorId);
    final bool queued = _queuePendingNewPost(postId, author: cachedAuthor);
    if (queued && !_disposed) {
      notifyListeners();
      if (cachedAuthor == null && SupabaseConfig.isConfigured) {
        unawaited(checkForNewPostsNow());
      }
    }
  }

  /// Lightweight, bounded check for newly published public posts that have not
  /// yet been fetched into the local feed. Uses the compact server delta RPC
  /// (`community_feed_delta_check`) first to minimize egress & PostgREST logs,
  /// and falls back to a slim column query if the RPC is not yet deployed.
  Future<int> checkForNewPosts() => _checkForNewPostsInternal(force: false);

  /// Forces a delta check immediately, bypassing the local cooldown window.
  Future<int> checkForNewPostsNow() => _checkForNewPostsInternal(force: true);

  Future<int> _checkForNewPostsInternal({required bool force}) async {
    if (_disposed ||
        _checkingForNewPosts ||
        _isLoading ||
        _isLoadingNewPosts ||
        !SupabaseConfig.isConfigured ||
        !_hasCompletedInitialFeedFetch) {
      return 0;
    }
    if (!force &&
        !enablePollingWithoutSupabase &&
        _lastNewPostsCheckAt != null &&
        DateTime.now().difference(_lastNewPostsCheckAt!) <
            _newPostsCheckCooldown) {
      return 0;
    }
    _checkingForNewPosts = true;
    _lastNewPostsCheckAt = DateTime.now();
    try {
      final client = SupabaseConfig.client;
      if (client == null) return 0;
      final DateTime? watermark =
          _feedWatermarkCreatedAt ?? _computeNewestPostCreatedAt(_forYouPosts);
      final String? sinceIso = watermark
          ?.subtract(_newPostPublishGraceWindow)
          .toUtc()
          .toIso8601String();

      final List<Map<String, dynamic>> rows = <Map<String, dynamic>>[];
      bool usedRpc = false;
      try {
        final List<dynamic> rpcRes = await client.rpc<List<dynamic>>(
          'community_feed_delta_check',
          params: <String, dynamic>{
            'p_since': sinceIso,
            'p_limit': _postsPageSize,
          },
        );
        for (final Object? item in rpcRes) {
          if (item is Map) {
            rows.add(Map<String, dynamic>.from(item));
          }
        }
        usedRpc = true;
      } on PostgrestException catch (error) {
        if (error.code != 'PGRST202' &&
            error.code != '42883' &&
            error.code != '42P01') {
          rethrow;
        }
      }

      if (!usedRpc) {
        var query = client
            .from('community_posts')
            .select(
              'id, author_id, created_at, '
              'profiles!community_posts_author_id_fkey(id, handle, display_name, avatar_url, role, verified, subscription_tier)',
            )
            .eq('is_public', true)
            .eq('moderation_status', 'approved');
        if (sinceIso != null) {
          query = query.gte('created_at', sinceIso);
        }
        final List<Map<String, dynamic>> res = await query
            .order('created_at', ascending: false)
            .limit(_postsPageSize);
        for (final Map<String, dynamic> item in res) {
          rows.add(item);
        }
      }

      if (_disposed) return 0;

      final Set<String> existingIds = _forYouPosts.map((p) => p.id).toSet();
      final List<MapEntry<String, CommunityAuthor>> discovered =
          <MapEntry<String, CommunityAuthor>>[];

      for (final Map<String, dynamic> row in rows) {
        final String id = row['id']?.toString().trim() ?? '';
        final String authorId = row['author_id']?.toString().trim() ?? '';
        if (id.isEmpty ||
            existingIds.contains(id) ||
            _locallyCreatedPostIds.contains(id) ||
            _blockedUsers.contains(authorId)) {
          continue;
        }
        final Object? rawProfile = row['profiles'];
        final Map<String, dynamic>? profileMap = usedRpc
            ? <String, dynamic>{
                'id': authorId,
                'handle': row['author_handle'],
                'display_name': row['author_display_name'],
                'avatar_url': row['author_avatar_url'],
                'role': row['author_role'],
                'verified': row['author_verified'],
                'subscription_tier': row['author_subscription_tier'],
              }
            : (rawProfile is Map
                  ? Map<String, dynamic>.from(rawProfile)
                  : null);
        final CommunityAuthor author = mapProfileToCommunityAuthor(
          authorId: authorId,
          authorProfile: profileMap,
          isFollowing: _followedAuthorIds.contains(authorId),
        );
        discovered.add(MapEntry<String, CommunityAuthor>(id, author));
      }

      bool changed = false;
      int newlyAdded = 0;
      // Iterate oldest-to-newest so inserting at index 0 keeps newest first.
      for (final MapEntry<String, CommunityAuthor> item in discovered.reversed) {
        final bool wasAlreadyPending = _pendingNewPostIds.contains(item.key);
        if (_queuePendingNewPost(item.key, author: item.value)) {
          changed = true;
          if (!wasAlreadyPending) newlyAdded++;
        }
      }

      if (changed && !_disposed) {
        notifyListeners();
      }
      return newlyAdded;
    } catch (e) {
      final String errText = e.toString();
      if (errText.contains('Client is already closed')) {
        // Underlying HTTP client was shut down (e.g. session reset/hot-restart);
        // stop the periodic timer cleanly so it cannot spam errors.
        _newPostsPollTimer?.cancel();
        _newPostsPollTimer = null;
        return 0;
      }
      debugPrint('[CommunityRepository] checkForNewPosts error: $e');
      return 0;
    } finally {
      _checkingForNewPosts = false;
    }
  }

  /// Pull-to-refresh incremental sync: fetches ONLY newly published posts,
  /// updates live engagement counters for currently cached posts in a single
  /// compact RPC, and delta-fetches any newer notifications instead of
  /// re-downloading the entire feed + comments + profiles + bookmarks.
  Future<({int newPostsLoaded, bool updatedCounters})>
  refreshFeedIncremental() async {
    refreshError = null;
    if (_disposed) return (newPostsLoaded: 0, updatedCounters: false);
    if (!SupabaseConfig.isConfigured) {
      if (!CustomerDataPolicy.allowDemo) {
        refreshError = 'Sign in to refresh community posts.';
      }
      return (newPostsLoaded: 0, updatedCounters: false);
    }
    if (_forYouPosts.isEmpty) {
      await fetchFromSupabase();
      return (
        newPostsLoaded: _forYouPosts.length,
        updatedCounters: _forYouPosts.isNotEmpty,
      );
    }
    if (_isRefreshingIncremental) {
      return (newPostsLoaded: 0, updatedCounters: false);
    }
    _isRefreshingIncremental = true;
    notifyListeners();
    try {
      await checkForNewPostsNow();
      List<CommunityPost> loaded = const <CommunityPost>[];
      if (_pendingNewPostIds.isNotEmpty) {
        loaded = await loadPendingNewPosts();
      }
      final bool countersUpdated = await syncVisiblePostCounters();
      unawaited(syncVisibleAuthorProfiles(force: true));
      unawaited(fetchNewNotificationsFromSupabase());
      _lastFeedSyncedAt = DateTime.now().toUtc();
      _schedulePersistCache();
      return (newPostsLoaded: loaded.length, updatedCounters: countersUpdated);
    } catch (e) {
      refreshError = 'Could not check for new posts right now.';
      debugPrint('[CommunityRepository] refreshFeedIncremental error: $e');
      return (newPostsLoaded: 0, updatedCounters: false);
    } finally {
      _isRefreshingIncremental = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Refreshes live engagement counters (`likes`, `comments`, `reposts`,
  /// `views`, `is_pinned`, visibility) for cached feed posts in bounded
  /// batches using the compact `community_posts_counters_sync` RPC.
  Future<bool> syncVisiblePostCounters({
    Set<String>? onlyIds,
    bool force = false,
  }) async {
    if (_disposed ||
        !SupabaseConfig.isConfigured ||
        (_forYouPosts.isEmpty && _bookmarkedPosts.isEmpty)) {
      return false;
    }
    final bool isFullSync = onlyIds == null;
    if (isFullSync) {
      if (_syncingVisibleCounters) return false;
      if (!force &&
          _lastCountersSyncAt != null &&
          DateTime.now().difference(_lastCountersSyncAt!) <
              _countersSyncCooldown) {
        return false;
      }
    }
    final List<CommunityPost> cachedPosts = <CommunityPost>[
      ..._forYouPosts,
      ..._bookmarkedPosts,
    ].where((p) => onlyIds == null || onlyIds.contains(p.id)).toList();
    final Set<String> requestedIds = cachedPosts
        .map((p) => p.id)
        .where(_isUuid)
        .toSet();
    final List<String> ids = requestedIds.toList(growable: false);
    if (ids.isEmpty) return false;

    if (isFullSync) {
      _syncingVisibleCounters = true;
      _lastCountersSyncAt = DateTime.now();
    }
    try {
      final client = SupabaseConfig.client;
      if (client == null) return false;
      final List<Map<String, dynamic>> rows = <Map<String, dynamic>>[];
      for (int start = 0; start < ids.length; start += 40) {
        final List<String> chunk = ids.skip(start).take(40).toList();
        try {
          final List<dynamic> rpcRes = await client.rpc<List<dynamic>>(
            'community_posts_counters_sync',
            params: <String, dynamic>{'p_post_ids': chunk},
          );
          for (final Object? item in rpcRes) {
            if (item is Map) {
              rows.add(Map<String, dynamic>.from(item));
            }
          }
        } on PostgrestException catch (error) {
          if (error.code != 'PGRST202' && error.code != '42883') rethrow;
          final List<Map<String, dynamic>> fallbackRes = await client
              .from('community_posts')
              .select(
                'id, likes_count, comments_count, reposts_count, views_count, '
                'is_pinned, is_public, moderation_status, updated_at',
              )
              .inFilter('id', chunk);
          rows.addAll(fallbackRes);
        }
      }

      if (_disposed) return false;
      final Map<String, Map<String, dynamic>> byId =
          <String, Map<String, dynamic>>{
            for (final r in rows)
              if ((r['id']?.toString() ?? '').isNotEmpty) r['id'].toString(): r,
          };

      final Set<String> contentChangedIds = <String>{};
      final Set<String> checkedContentIds = <String>{};
      for (final CommunityPost post in cachedPosts) {
        if (!checkedContentIds.add(post.id)) continue;
        final DateTime? serverUpdatedAt = DateTime.tryParse(
          byId[post.id]?['updated_at']?.toString() ?? '',
        );
        if (serverUpdatedAt != null &&
            (post.updatedAt == null ||
                !serverUpdatedAt.isAtSameMomentAs(post.updatedAt!))) {
          contentChangedIds.add(post.id);
        }
      }
      final Map<String, CommunityPost> refreshedContent =
          <String, CommunityPost>{};
      final Set<String> fetchedContentIds = <String>{};
      final List<String> contentIds = contentChangedIds.toList(
        growable: false,
      );
      for (int start = 0; start < contentIds.length; start += _postsPageSize) {
        final List<String> chunk = contentIds
            .skip(start)
            .take(_postsPageSize)
            .toList();
        try {
          final page = await _fetchPostsPage(
            client: client,
            targetUserId: _resolveUserId(),
            offset: 0,
            limit: chunk.length,
            postIds: chunk,
          );
          fetchedContentIds.addAll(chunk);
          for (final CommunityPost post in page.posts) {
            refreshedContent[post.id] = post;
          }
        } catch (e) {
          debugPrint('[CommunityRepository] sync edited posts error: $e');
        }
      }

      final String currentUid = _resolveUserId();
      bool changed = false;
      final List<CommunityPost> nextPosts = <CommunityPost>[];
      final Set<String> removedPostIds = <String>{};
      for (final CommunityPost p in _forYouPosts) {
        final Map<String, dynamic>? fresh = byId[p.id];
        if (fresh == null) {
          if (!requestedIds.contains(p.id)) {
            // A post arrived after the current sync request began.
            nextPosts.add(p);
            continue;
          }
          // The ID was included in this sync request. No visible row means the
          // post was deleted or is no longer readable, so don't retain it.
          removedPostIds.add(p.id);
          changed = true;
          continue;
        }
        final bool nextPublic = fresh['is_public'] as bool? ?? p.isPublic;
        final String nextMod =
            fresh['moderation_status']?.toString() ?? p.moderationStatus;
        final bool visible =
            (nextPublic && nextMod.toLowerCase() != 'rejected') ||
            (p.author.id.isNotEmpty && p.author.id == currentUid);
        if (!visible) {
          removedPostIds.add(p.id);
          changed = true;
          continue;
        }
        final CommunityPost? refreshed = refreshedContent[p.id];
        if (contentChangedIds.contains(p.id)) {
          if (refreshed == null) {
            if (fetchedContentIds.contains(p.id)) {
              removedPostIds.add(p.id);
              changed = true;
            } else {
              // Chunk fetch failed transiently (e.g. mobile network drop);
              // keep the existing post instead of deleting it.
              nextPosts.add(p);
            }
            continue;
          }
          nextPosts.add(refreshed);
          changed = true;
          continue;
        }
        final int nextLikes = (fresh['likes_count'] as num?)?.toInt() ?? p.likes;
        final int nextComments =
            (fresh['comments_count'] as num?)?.toInt() ?? p.comments;
        final int nextReposts =
            (fresh['reposts_count'] as num?)?.toInt() ?? p.reposts;
        final int nextViews =
            (fresh['views_count'] as num?)?.toInt() ?? p.views;
        final bool nextPinned = fresh['is_pinned'] as bool? ?? p.isPinned;
        if (nextLikes != p.likes ||
            nextComments != p.comments ||
            nextReposts != p.reposts ||
            nextViews != p.views ||
            nextPinned != p.isPinned ||
            nextPublic != p.isPublic ||
            nextMod != p.moderationStatus) {
          nextPosts.add(
            p.copyWith(
              likes: nextLikes,
              comments: nextComments,
              reposts: nextReposts,
              views: nextViews,
              isPinned: nextPinned,
              isPublic: nextPublic,
              moderationStatus: nextMod,
            ),
          );
          changed = true;
        } else {
          nextPosts.add(p);
        }
      }

      for (final CommunityPost post in _bookmarkedPosts) {
        final Map<String, dynamic>? fresh = byId[post.id];
        if (fresh == null && !requestedIds.contains(post.id)) continue;
        final bool isPublic = fresh?['is_public'] as bool? ?? post.isPublic;
        final String moderationStatus =
            fresh?['moderation_status']?.toString().toLowerCase() ??
            post.moderationStatus.toLowerCase();
        final bool visible =
            (isPublic && moderationStatus != 'rejected') ||
            post.author.id == currentUid;
        if ((fresh == null && requestedIds.contains(post.id)) || !visible) {
          removedPostIds.add(post.id);
          changed = true;
        }
      }

      if (refreshedContent.isNotEmpty) changed = true;
      _lastFeedSyncedAt = DateTime.now().toUtc();
      if (changed || refreshedContent.isNotEmpty) {
        CommunityPost replaceUpdatedReferences(CommunityPost post) {
          final CommunityPost updated = refreshedContent[post.id] ?? post;
          final CommunityPost? updatedQuote =
              updated.quoted == null
                  ? null
                  : refreshedContent[updated.quoted!.id];
          return updatedQuote == null
              ? updated
              : updated.copyWith(quoted: updatedQuote);
        }

        _forYouPosts = nextPosts
            .where((post) => !removedPostIds.contains(post.id))
            .map(replaceUpdatedReferences)
            .toList();
        _bookmarkedPosts = _bookmarkedPosts
            .where((post) => !removedPostIds.contains(post.id))
            .map(replaceUpdatedReferences)
            .toList();
        for (final String removedId in removedPostIds) {
          _removePostFromLocalState(
            removedId,
            deleted: !byId.containsKey(removedId),
          );
        }
        _rebuildDerivedFeedCollections();
        _rebuildBookmarks();
        _schedulePersistCache();
        if (!_disposed) notifyListeners();
      }
      return changed;
    } catch (e) {
      debugPrint('[CommunityRepository] syncVisiblePostCounters error: $e');
      return false;
    } finally {
      if (isFullSync) {
        _syncingVisibleCounters = false;
      }
    }
  }

  /// Fetches ONLY the remaining pending new posts and prepends them to the feed
  /// without refreshing the whole page or resetting already-loaded posts.
  Future<List<CommunityPost>> loadPendingNewPosts() async {
    if (_disposed || _isLoadingNewPosts) return const <CommunityPost>[];

    if (_pendingNewPostIds.isEmpty) {
      await checkForNewPostsNow();
      if (_disposed || _pendingNewPostIds.isEmpty) {
        return const <CommunityPost>[];
      }
    }

    if (!SupabaseConfig.isConfigured) {
      _pendingNewPostIds.clear();
      _pendingNewPostAuthorsById.clear();
      if (!_disposed) notifyListeners();
      return const <CommunityPost>[];
    }

    _isLoadingNewPosts = true;
    notifyListeners();

    final List<String> idsToFetch = List<String>.from(_pendingNewPostIds);
    try {
      final client = SupabaseConfig.client!;
      final targetUserId = _resolveUserId();
      final List<CommunityPost> fetchedPosts = <CommunityPost>[];
      final Map<String, List<CommunityComment>> fetchedComments =
          <String, List<CommunityComment>>{};

      for (int start = 0; start < idsToFetch.length; start += _postsPageSize) {
        final List<String> chunk = idsToFetch.sublist(
          start,
          math.min(start + _postsPageSize, idsToFetch.length),
        );
        final page = await _fetchPostsPage(
          client: client,
          targetUserId: targetUserId,
          offset: 0,
          limit: chunk.length,
          postIds: chunk,
          includeComments: false,
        );
        if (_disposed) return const <CommunityPost>[];
        fetchedPosts.addAll(page.posts);
        fetchedComments.addAll(page.comments);
      }

      final Set<String> existingIds = _forYouPosts.map((p) => p.id).toSet();
      final List<CommunityPost> newPosts = fetchedPosts
          .where((p) => !existingIds.contains(p.id))
          .toList();

      if (newPosts.isNotEmpty) {
        _forYouPosts = <CommunityPost>[...newPosts, ..._forYouPosts]
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
        _loadedPostRows += newPosts.length;
        final newest = _computeNewestPostCreatedAt(_forYouPosts);
        if (newest != null &&
            (_feedWatermarkCreatedAt == null ||
                newest.isAfter(_feedWatermarkCreatedAt!))) {
          _feedWatermarkCreatedAt = newest;
        }
        _lastFeedSyncedAt = DateTime.now().toUtc();
        _applyAuthorCountsToCollections();
        await _fetchNetworkActivity(newPosts, merge: true);
        if (_disposed) return const <CommunityPost>[];
        _rebuildDerivedFeedCollections();
        _rebuildBookmarks();
        _schedulePersistCache();
      }

      if (fetchedComments.isNotEmpty) {
        _commentsByPost = <String, List<CommunityComment>>{
          ..._commentsByPost,
          ...fetchedComments,
        };
      }

      // Clear only the IDs we attempted to fetch so any post that arrived while
      // this request was in flight remains queued on the pill.
      final Set<String> handled = idsToFetch.toSet();
      _pendingNewPostIds.removeWhere(handled.contains);
      for (final String id in handled) {
        _pendingNewPostAuthorsById.remove(id);
      }

      return newPosts;
    } catch (e) {
      debugPrint('[CommunityRepository] loadPendingNewPosts error: $e');
      rethrow;
    } finally {
      _isLoadingNewPosts = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Lazily loads (or delta-refreshes) comments for a single [postId] only when
  /// the user opens that post or expands inline replies, avoiding downloading
  /// hundreds of unread comments on every feed load.
  Future<List<CommunityComment>> ensureCommentsLoaded(
    String postId, {
    bool forceDelta = false,
  }) async {
    final String cleanId = postId.trim();
    if (cleanId.isEmpty) return const <CommunityComment>[];

    final existingInFlight = _commentLoadsByPost[cleanId];
    if (existingInFlight != null) return existingInFlight;

    final load = _loadCommentsForPostInternal(cleanId, forceDelta: forceDelta);
    _commentLoadsByPost[cleanId] = load;
    scheduleMicrotask(() {
      if (!_disposed) notifyListeners();
    });
    return load.whenComplete(() {
      _commentLoadsByPost.remove(cleanId);
      if (!_disposed) notifyListeners();
    });
  }

  Future<List<CommunityComment>> _loadCommentsForPostInternal(
    String postId, {
    required bool forceDelta,
  }) async {
    final String actor = _resolveUserId();
    // 1. Hydrate per-post cached comments first so thread replies render instantly.
    if (!_commentsSyncedAtByPost.containsKey(postId)) {
      final cached = await StaleCacheStore.read<List<CommunityComment>>(
        '$_commentsCacheNamespacePrefix$postId',
        actor: actor,
        decode: (raw) => raw is List
            ? raw.map(CommunityCacheCodec.decodeComment).toList()
            : <CommunityComment>[],
        maxAge: _feedMaxStaleAge,
      );
      if (cached != null && !_disposed) {
        if ((_commentsByPost[postId]?.isEmpty ?? true) &&
            cached.data.isNotEmpty) {
          _commentsByPost = <String, List<CommunityComment>>{
            ..._commentsByPost,
            postId: cached.data,
          };
          notifyListeners();
        }
        _commentsSyncedAtByPost[postId] = cached.cachedAt;
      }
    }

    if (!SupabaseConfig.isConfigured || !_isUuid(postId)) {
      return commentsForPost(postId);
    }

    final DateTime? lastSynced = _commentsSyncedAtByPost[postId];
    final bool invalidatedByFreshLaunch =
        StaleCacheStore.isInvalidatedByFreshLaunch(lastSynced);
    if (!forceDelta &&
        !invalidatedByFreshLaunch &&
        lastSynced != null &&
        DateTime.now().toUtc().difference(lastSynced) <= _commentsFreshTtl) {
      return commentsForPost(postId);
    }

    final List<CommunityComment> existingFlat = _flattenCommentTree(
      commentsForPost(postId),
    );
    DateTime? newestCommentAt;
    for (final c in existingFlat) {
      final utc = c.createdAt.toUtc();
      if (newestCommentAt == null || utc.isAfter(newestCommentAt)) {
        newestCommentAt = utc;
      }
    }

    final List<CommunityComment> fetched;
    try {
      fetched = await _fetchCommentsQuery(
        postId: postId,
        afterCreatedAt: (!invalidatedByFreshLaunch && existingFlat.isNotEmpty)
            ? newestCommentAt
            : null,
        rethrowOnError: true,
      );
    } catch (e) {
      debugPrint('[CommunityRepository] ensureCommentsLoaded($postId) error: $e');
      return commentsForPost(postId);
    }
    if (_disposed) return commentsForPost(postId);

    if (invalidatedByFreshLaunch || fetched.isNotEmpty || existingFlat.isEmpty) {
      final Map<String, CommunityComment> mergedById = invalidatedByFreshLaunch
          ? <String, CommunityComment>{}
          : <String, CommunityComment>{
              for (final c in existingFlat) c.id: c.copyWith(replies: const []),
            };
      for (final c in fetched) {
        mergedById[c.id] = c.copyWith(replies: const []);
      }
      final List<CommunityComment> tree = buildCommunityCommentTree(
        mergedById.values.toList(),
      );
      _commentsByPost = <String, List<CommunityComment>>{
        ..._commentsByPost,
        postId: tree,
      };
      _pendingNewReplyIdsByPost.remove(postId);
      unawaited(
        StaleCacheStore.write(
          '$_commentsCacheNamespacePrefix$postId',
          actor: actor,
          data: CommunityCacheCodec.encodeCommentsBounded(tree),
          watermark: newestCommentAt,
        ),
      );
      notifyListeners();
    }
    _commentsSyncedAtByPost[postId] = DateTime.now().toUtc();
    return commentsForPost(postId);
  }

  List<CommunityComment> _flattenCommentTree(List<CommunityComment> roots) {
    final out = <CommunityComment>[];
    void walk(List<CommunityComment> list) {
      for (final item in list) {
        out.add(item);
        if (item.replies.isNotEmpty) walk(item.replies);
      }
    }

    walk(roots);
    return out;
  }

  Future<List<CommunityComment>> _fetchCommentsQuery({
    required String postId,
    DateTime? afterCreatedAt,
    List<String>? commentIds,
    bool rethrowOnError = false,
  }) async {
    final client = SupabaseConfig.client;
    if (client == null) return const <CommunityComment>[];
    final targetUserId = _resolveUserId();
    try {
      dynamic res;
      try {
        dynamic query = client
            .from('community_comments')
            .select(
              'id, post_id, author_id, parent_id, body, created_at, edited_at, is_pinned, deleted_at, likes_count, '
              'profiles!community_comments_author_id_fkey(id, handle, display_name, avatar_url, bio, role, verified, subscription_tier)',
            )
            .eq('post_id', postId);
        if (commentIds != null && commentIds.isNotEmpty) {
          query = query.inFilter('id', commentIds);
        } else if (afterCreatedAt != null) {
          query = query.gt('created_at', afterCreatedAt.toUtc().toIso8601String());
        }
        res = await query.order('created_at', ascending: true).limit(120);
      } on PostgrestException catch (error) {
        if (error.code != '42703' && error.code != 'PGRST204') rethrow;
        dynamic query = client
            .from('community_comments')
            .select(
              'id, post_id, author_id, parent_id, body, created_at, likes_count, '
              'profiles!community_comments_author_id_fkey(id, handle, display_name, avatar_url, bio, role, verified, subscription_tier)',
            )
            .eq('post_id', postId);
        if (commentIds != null && commentIds.isNotEmpty) {
          query = query.inFilter('id', commentIds);
        } else if (afterCreatedAt != null) {
          query = query.gt('created_at', afterCreatedAt.toUtc().toIso8601String());
        }
        res = await query.order('created_at', ascending: true).limit(120);
      }
      final rows = (res as List)
          .whereType<Map<String, dynamic>>()
          .where((r) => r['deleted_at'] == null)
          .toList();
      if (rows.isEmpty) return const <CommunityComment>[];

      final fetchedIds = rows
          .map((r) => r['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList(growable: false);
      final Map<String, String> userCommentLikes = <String, String>{};
      final Map<String, Set<String>> commentReactions = <String, Set<String>>{};
      if (targetUserId.isNotEmpty) {
        userCommentLikes.addAll(await _loadLocalCommentReactions(targetUserId));
      }
      if (fetchedIds.isNotEmpty) {
        final int reactionPreviewLimit = (fetchedIds.length * 10).clamp(
          50,
          500,
        );
        try {
          final List<List<dynamic>> likeResults =
              await Future.wait<List<dynamic>>(<Future<List<dynamic>>>[
                client
                    .from('community_comment_likes')
                    .select('comment_id, user_id, reaction')
                    .inFilter('comment_id', fetchedIds)
                    .limit(reactionPreviewLimit)
                    .then<List<dynamic>>((v) => v as List<dynamic>),
                if (targetUserId.isNotEmpty)
                  client
                      .from('community_comment_likes')
                      .select('comment_id, reaction')
                      .eq('user_id', targetUserId)
                      .inFilter('comment_id', fetchedIds)
                      .then<List<dynamic>>((v) => v as List<dynamic>),
              ]);
          if (targetUserId.isNotEmpty) userCommentLikes.clear();
          for (final r in likeResults[0]) {
            final cid = r['comment_id']?.toString();
            final uid = r['user_id']?.toString();
            final rx = r['reaction']?.toString().trim() ?? '👍';
            if (cid == null || cid.isEmpty) continue;
            if (rx.isNotEmpty) {
              (commentReactions[cid] ??= <String>{}).add(rx);
            }
            if (targetUserId.isNotEmpty && uid == targetUserId) {
              userCommentLikes[cid] = rx.isNotEmpty ? rx : '👍';
            }
          }
          if (likeResults.length > 1) {
            for (final r in likeResults[1]) {
              final cid = r['comment_id']?.toString();
              final rx = r['reaction']?.toString().trim() ?? '👍';
              if (cid == null || cid.isEmpty) continue;
              final eff = rx.isNotEmpty ? rx : '👍';
              userCommentLikes[cid] = eff;
              (commentReactions[cid] ??= <String>{}).add(eff);
            }
          }
        } catch (_) {}
      }

      final out = <CommunityComment>[];
      for (final row in rows) {
        final commentAuthorId = row['author_id']?.toString() ?? '';
        if (_blockedUsers.contains(commentAuthorId)) continue;
        final profile = row['profiles'] as Map<String, dynamic>?;
        final commentAuthor = mapProfileToCommunityAuthor(
          authorId: commentAuthorId,
          authorProfile: profile,
          isFollowing: _followedAuthorIds.contains(commentAuthorId),
        );
        final commentId = row['id']?.toString() ?? '';
        final userRx = userCommentLikes[commentId];
        final isLiked = userRx != null;
        final rxSet = commentReactions[commentId] ?? <String>{};
        if (userRx != null) rxSet.add(userRx);
        final serverLikes = (row['likes_count'] as num?)?.toInt() ?? 0;
        out.add(
          CommunityComment(
            id: commentId,
            postId: postId,
            author: commentAuthor,
            body: row['body'] as String? ?? '',
            createdAt:
                DateTime.tryParse(row['created_at']?.toString() ?? '') ??
                DateTime.now(),
            editedAt: DateTime.tryParse(row['edited_at']?.toString() ?? ''),
            isPinned: row['is_pinned'] == true,
            likes: isLiked && serverLikes == 0 ? 1 : serverLikes,
            liked: isLiked,
            userReaction: userRx,
            reactions: rxSet.toList(),
            parentCommentId: row['parent_id']?.toString(),
          ),
        );
      }
      return out;
    } catch (e) {
      debugPrint('[CommunityRepository] _fetchCommentsQuery error: $e');
      if (rethrowOnError) rethrow;
      return const <CommunityComment>[];
    }
  }

  /// Subscribes to live comment inserts/deletes for the currently open post
  /// thread so new replies appear via a sleek "X new replies" pill without
  /// interrupting scroll or re-downloading the entire thread.
  void watchPostComments(String postId) {
    final cleanId = postId.trim();
    if (_disposed ||
        cleanId.isEmpty ||
        !SupabaseConfig.isConfigured ||
        !_isUuid(cleanId)) {
      return;
    }
    if (_activeCommentsPostId == cleanId && _activeCommentsChannel != null) {
      return;
    }
    unwatchPostComments();
    _activeCommentsPostId = cleanId;
    try {
      final client = SupabaseConfig.client!;
      _activeCommentsChannel =
          client
              .channel('public:community_comments:$cleanId')
              .onPostgresChanges(
                event: PostgresChangeEvent.all,
                schema: 'public',
                table: 'community_comments',
                filter: PostgresChangeFilter(
                  type: PostgresChangeFilterType.eq,
                  column: 'post_id',
                  value: cleanId,
                ),
                callback: (PostgresChangePayload payload) {
                  handleRealtimeCommentChange(
                    eventType: payload.eventType,
                    newRecord: payload.newRecord,
                    oldRecord: payload.oldRecord,
                  );
                },
              )
            ..subscribe();
    } catch (e) {
      debugPrint('[CommunityRepository] watchPostComments error: $e');
    }
  }

  void unwatchPostComments([String? postId]) {
    if (postId != null && _activeCommentsPostId != postId.trim()) return;
    final channel = _activeCommentsChannel;
    _activeCommentsChannel = null;
    _activeCommentsPostId = null;
    if (channel != null && SupabaseConfig.isConfigured) {
      unawaited(
        SupabaseConfig.client?.removeChannel(channel).catchError((_) => ''),
      );
    }
  }

  @visibleForTesting
  void handleRealtimeCommentChange({
    required PostgresChangeEvent eventType,
    required Map<String, dynamic> newRecord,
    Map<String, dynamic> oldRecord = const <String, dynamic>{},
  }) {
    if (_disposed) return;
    final String postId =
        (newRecord['post_id'] ?? oldRecord['post_id'])?.toString().trim() ?? '';
    final String commentId =
        (newRecord['id'] ?? oldRecord['id'])?.toString().trim() ?? '';
    if (postId.isEmpty || commentId.isEmpty) return;

    if (eventType == PostgresChangeEvent.delete) {
      final list = _pendingNewReplyIdsByPost[postId];
      list?.remove(commentId);
      final existing = _flattenCommentTree(commentsForPost(postId));
      final remaining = existing.where((c) => c.id != commentId).toList();
      if (remaining.length != existing.length) {
        _commentsByPost = <String, List<CommunityComment>>{
          ..._commentsByPost,
          postId: buildCommunityCommentTree(
            remaining.map((c) => c.copyWith(replies: const [])).toList(),
          ),
        };
        notifyListeners();
      }
      return;
    }

    if (eventType != PostgresChangeEvent.insert) return;
    final String authorId = newRecord['author_id']?.toString().trim() ?? '';
    if (_blockedUsers.contains(authorId) ||
        _locallyCreatedCommentIds.contains(commentId)) {
      return;
    }
    final existingFlat = _flattenCommentTree(commentsForPost(postId));
    if (existingFlat.any((c) => c.id == commentId)) return;

    final pending = _pendingNewReplyIdsByPost.putIfAbsent(
      postId,
      () => <String>[],
    );
    if (!pending.contains(commentId)) {
      pending.add(commentId);
      notifyListeners();
    }
  }

  /// Fetches ONLY the pending new replies for [postId] and merges them into the
  /// cached comment tree without re-fetching existing comments.
  Future<List<CommunityComment>> loadPendingNewReplies(String postId) async {
    final cleanId = postId.trim();
    if (_disposed ||
        cleanId.isEmpty ||
        (_loadingNewRepliesByPost[cleanId] ?? false)) {
      return const <CommunityComment>[];
    }
    final List<String> pendingIds = List<String>.from(
      _pendingNewReplyIdsByPost[cleanId] ?? const <String>[],
    );
    if (pendingIds.isEmpty) {
      return ensureCommentsLoaded(cleanId, forceDelta: true);
    }
    if (!SupabaseConfig.isConfigured) {
      _pendingNewReplyIdsByPost.remove(cleanId);
      notifyListeners();
      return const <CommunityComment>[];
    }

    _loadingNewRepliesByPost[cleanId] = true;
    notifyListeners();
    try {
      final fetched = await _fetchCommentsQuery(
        postId: cleanId,
        commentIds: pendingIds,
      );
      if (_disposed) return const <CommunityComment>[];
      if (fetched.isNotEmpty) {
        final existingFlat = _flattenCommentTree(commentsForPost(cleanId));
        final Map<String, CommunityComment> merged = <String, CommunityComment>{
          for (final c in existingFlat) c.id: c.copyWith(replies: const []),
          for (final c in fetched) c.id: c.copyWith(replies: const []),
        };
        final tree = buildCommunityCommentTree(merged.values.toList());
        _commentsByPost = <String, List<CommunityComment>>{
          ..._commentsByPost,
          cleanId: tree,
        };
        unawaited(
          StaleCacheStore.write(
            '$_commentsCacheNamespacePrefix$cleanId',
            actor: _resolveUserId(),
            data: CommunityCacheCodec.encodeCommentsBounded(tree),
          ),
        );
      }
      final handled = pendingIds.toSet();
      _pendingNewReplyIdsByPost[cleanId]?.removeWhere(handled.contains);
      if (_pendingNewReplyIdsByPost[cleanId]?.isEmpty ?? false) {
        _pendingNewReplyIdsByPost.remove(cleanId);
      }
      return fetched;
    } finally {
      _loadingNewRepliesByPost[cleanId] = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Lazily loads the user's saved bookmarks only when the Bookmarks surface
  /// is opened (and caches them for 10 minutes) instead of fetching up to 200
  /// bookmarked posts on every cold start of the Home feed.
  Future<void> ensureBookmarksLoaded({bool force = false}) async {
    if (_disposed || !SupabaseConfig.isConfigured) return;
    final targetUserId = _resolveUserId();
    if (targetUserId.isEmpty) return;
    if (!force &&
        _lastBookmarksSyncedAt != null &&
        DateTime.now().toUtc().difference(_lastBookmarksSyncedAt!) <=
            _bookmarksFreshTtl) {
      return;
    }
    final active = _bookmarksLoadFuture;
    if (active != null) return active;

    final future = () async {
      final client = SupabaseConfig.client!;
      final saved = await _fetchBookmarkedPosts(client, targetUserId);
      if (_disposed) return;
      if (saved != null) {
        _bookmarkedPosts = saved;
        _lastBookmarksSyncedAt = DateTime.now().toUtc();
        _rebuildBookmarks();
        _schedulePersistCache();
        notifyListeners();
      }
    }();
    _bookmarksLoadFuture = future;
    try {
      await future;
    } finally {
      if (identical(_bookmarksLoadFuture, future)) {
        _bookmarksLoadFuture = null;
      }
    }
  }

  void _handleRealtimeFollowChange(PostgresChangePayload payload) {
    final uid = _resolveUserId();
    if (uid.isEmpty || _disposed) return;
    final rec = payload.newRecord.isNotEmpty
        ? payload.newRecord
        : payload.oldRecord;
    final follower = rec['follower_id']?.toString() ?? '';
    final following = rec['following_id']?.toString() ?? '';
    if (follower != uid && following != uid) return;

    bool changed = false;
    if (payload.eventType == PostgresChangeEvent.insert) {
      if (follower == uid && following.isNotEmpty) {
        if (_followedAuthorIds.add(following)) {
          _authorFollowersCount[following] =
              (_authorFollowersCount[following] ?? 0) + 1;
          changed = true;
        }
      }
      if (following == uid && follower.isNotEmpty) {
        if (_followerAuthorIds.add(follower)) {
          changed = true;
        }
      }
    } else if (payload.eventType == PostgresChangeEvent.delete) {
      if (follower == uid && following.isNotEmpty) {
        if (_followedAuthorIds.remove(following)) {
          _authorFollowersCount[following] = math.max(
            0,
            (_authorFollowersCount[following] ?? 1) - 1,
          );
          changed = true;
        }
      }
      if (following == uid && follower.isNotEmpty) {
        if (_followerAuthorIds.remove(follower)) {
          changed = true;
        }
      }
    }

    if (changed) {
      _authorFollowersCount[uid] = _followerAuthorIds.length;
      _authorFollowingCount[uid] = _followedAuthorIds.length;
      _hasLoadedFollows = true;
      _applyAuthorCountsToCollections();
      _rebuildDerivedFeedCollections();
      _schedulePersistCache();
      if (!_disposed) notifyListeners();
    }
  }

  void _scheduleRealtimeRefresh() {
    if (_disposed) return;
    final suppressedUntil = _suppressRealtimeUntil;
    if (suppressedUntil != null && DateTime.now().isBefore(suppressedUntil)) {
      return;
    }
    if (!AppVisibility.instance.isVisible) {
      _pendingRealtimeRefresh = true;
      return;
    }
    _realtimeDebounceTimer?.cancel();
    _realtimeDebounceTimer = Timer(_realtimeDebounce, () {
      if (_disposed) return;
      if (!AppVisibility.instance.isVisible) {
        _pendingRealtimeRefresh = true;
        return;
      }
      unawaited(refreshFeedIncremental());
    });
  }

  void _initRealtime() {
    if (_subscribedToRealtime || !SupabaseConfig.isConfigured) return;
    _subscribedToRealtime = true;
    _ensureVisibilityListener();

    try {
      final client = SupabaseConfig.client!;
      // Use lightweight Realtime Broadcast on `community:feed_updates` instead
      // of unfiltered `postgres_changes` on `community_posts`, eliminating
      // per-subscriber RLS fanout and `realtime.list_changes` WAL overhead.
      _realtimeChannel = client
          .channel(feedBroadcastTopic)
          .onBroadcast(
            event: feedBroadcastPostPublishedEvent,
            callback: (Map<String, dynamic> payload) {
              handleBroadcastPostEvent(
                event: feedBroadcastPostPublishedEvent,
                payload: payload,
              );
            },
          )
          .onBroadcast(
            event: feedBroadcastPostDeletedEvent,
            callback: (Map<String, dynamic> payload) {
              handleBroadcastPostEvent(
                event: feedBroadcastPostDeletedEvent,
                payload: payload,
              );
            },
          )
          .onBroadcast(
            event: feedBroadcastPostUpdatedEvent,
            callback: (Map<String, dynamic> payload) {
              handleBroadcastPostEvent(
                event: feedBroadcastPostUpdatedEvent,
                payload: payload,
              );
            },
          )
          .onBroadcast(
            event: feedBroadcastPostEngagementEvent,
            callback: (Map<String, dynamic> payload) {
              handleBroadcastPostEvent(
                event: feedBroadcastPostEngagementEvent,
                payload: payload,
              );
            },
          )
        ..subscribe((status, [error]) {
          if (_disposed) return;
          final bool nowConnected =
              status == RealtimeSubscribeStatus.subscribed;
          if (_isRealtimeConnected != nowConnected) {
            _isRealtimeConnected = nowConnected;
            if (_newPostsWatchers > 0) {
              _startNewPostsPollTimer();
            }
          }
        });

      // Scope follow realtime updates strictly to the signed-in user rather
      // than replicating every follow row globally.
      final String targetUserId = _resolveUserId();
      if (_isUuid(targetUserId)) {
        _followsChannel = client
            .channel('public:community_follows:$targetUserId')
            .onPostgresChanges(
              event: PostgresChangeEvent.all,
              schema: 'public',
              table: 'community_follows',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'follower_id',
                value: targetUserId,
              ),
              callback: (PostgresChangePayload payload) {
                _handleRealtimeFollowChange(payload);
              },
            )
          ..subscribe();
      }
    } catch (e) {
      debugPrint('[CommunityRepository] Realtime subscription error: $e');
    }
  }

  String? refreshError;

  static const String _postSelectColumns =
      'id, author_id, body, created_at, is_pinned, is_public, tickers, tags, topic, '
      'updated_at, '
      'likes_count, comments_count, reposts_count, views_count, moderation_status, '
      'profiles!community_posts_author_id_fkey(id, handle, display_name, avatar_url, bio, role, experience_level, trading_style, location, website, avg_hold_duration, primary_market, top_strategy, risk_mantra, verified, win_rate, followers_count, following_count, posts_count, subscription_tier), '
      'community_post_trade_setups(ticker, side, entry, stop_loss, target1), '
      'community_post_attachments(kind, url, title, ref_id), '
      'community_polls(id, question, expires_at, community_poll_options!community_poll_options_poll_id_fkey(id, option_text, votes_count))';

  static const String _postSelectColumnsRich =
      'id, author_id, body, created_at, is_pinned, is_public, tickers, tags, topic, '
      'updated_at, sentiment, video_url, quoted_post_id, link_preview, reply_audience, '
      'scheduled_for, publish_status, content_warning, is_nfa_disclosed, '
      'thread_root_id, thread_position, '
      'quoted_discussion_id, quoted_discussion_reply_id, promoted_discussion_id, '
      'likes_count, comments_count, reposts_count, views_count, moderation_status, '
      'profiles!community_posts_author_id_fkey(id, handle, display_name, avatar_url, bio, role, experience_level, trading_style, location, website, avg_hold_duration, primary_market, top_strategy, risk_mantra, verified, win_rate, followers_count, following_count, posts_count, subscription_tier), '
      'community_post_trade_setups(ticker, side, entry, exit_price, stop_loss, target1, instrument_type, catalyst, timeframe, r_multiple), '
      'community_post_attachments(kind, url, title, ref_id, alt_text, sort_order), '
      'community_polls(id, question, expires_at, allow_multiple, community_poll_options!community_poll_options_poll_id_fkey(id, option_text, votes_count))';

  bool _preferRichPostSelect = true;

  static CommunitySentiment? _parseSentimentField(dynamic raw) {
    final String? val = raw?.toString().trim().toLowerCase();
    if (val == null || val.isEmpty) return null;
    for (final s in CommunitySentiment.values) {
      if (s.name == val) return s;
    }
    return null;
  }

  static CommunityReplyAudience _parseReplyAudienceField(dynamic raw) {
    final String? val = raw?.toString().trim().toLowerCase();
    if (val == null || val.isEmpty) return CommunityReplyAudience.everyone;
    for (final a in CommunityReplyAudience.values) {
      if (a.name == val) return a;
    }
    return CommunityReplyAudience.everyone;
  }

  static CommunityTradeSetup? _parseTradeSetupField(dynamic rawSetups) {
    Map<String, dynamic>? s;
    if (rawSetups is Map<String, dynamic>) {
      s = rawSetups;
    } else if (rawSetups is List && rawSetups.isNotEmpty) {
      s = rawSetups.first as Map<String, dynamic>;
    }
    if (s == null) return null;
    return CommunityTradeSetup(
      ticker: s['ticker'] as String? ?? '',
      side: (s['side']?.toString().toUpperCase() == 'SHORT') ? 'SHORT' : 'LONG',
      entry: s['entry']?.toString() ?? '0.0',
      exit: s['exit_price']?.toString(),
      stopLoss: s['stop_loss']?.toString(),
      target: s['target1']?.toString(),
      rMultiple: s['r_multiple']?.toString(),
      instrumentType: s['instrument_type']?.toString(),
      catalyst: s['catalyst']?.toString(),
      timeframe: s['timeframe']?.toString(),
    );
  }

  static CommunityPoll? _parsePollField(
    dynamic rawPoll, {
    Set<String> userVotedOptionIds = const <String>{},
  }) {
    if (rawPoll == null) return null;
    final pMap = (rawPoll is List && rawPoll.isNotEmpty)
        ? rawPoll.first as Map<String, dynamic>
        : (rawPoll is Map<String, dynamic> ? rawPoll : null);
    if (pMap == null) return null;
    final pollId = pMap['id']?.toString() ?? '';
    final rawOptions = pMap['community_poll_options'] as List? ?? const [];
    final options = <CommunityPollOption>[];
    final votedIndices = <int>[];
    for (int i = 0; i < rawOptions.length; i++) {
      final opt = rawOptions[i] as Map<String, dynamic>;
      final optId = opt['id']?.toString() ?? '';
      final text = opt['option_text']?.toString() ?? '';
      final votes = (opt['votes_count'] as num?)?.toInt() ?? 0;
      if (userVotedOptionIds.contains(optId)) {
        votedIndices.add(i);
      }
      options.add(CommunityPollOption(id: optId, text: text, votes: votes));
    }
    return CommunityPoll(
      id: pollId,
      question: pMap['question'] as String? ?? '',
      options: options,
      expiresAt: DateTime.tryParse(pMap['expires_at']?.toString() ?? ''),
      votedOptionIndex: votedIndices.isNotEmpty ? votedIndices.first : null,
      votedOptionIndices: votedIndices,
      allowMultiple: pMap['allow_multiple'] == true,
    );
  }

  Future<dynamic> _runPostsSelect(
    SupabaseClient client,
    Future<dynamic> Function(String columns) execute,
  ) async {
    if (_preferRichPostSelect) {
      try {
        return await execute(_postSelectColumnsRich);
      } on PostgrestException catch (error) {
        if (error.code != '42703' && error.code != 'PGRST204') rethrow;
        _preferRichPostSelect = false;
      }
    }
    return execute(_postSelectColumns);
  }

  Future<
    ({
      List<CommunityPost> posts,
      Map<String, List<CommunityComment>> comments,
      int rawRowCount,
    })
  >
  _fetchPostsPage({
    required SupabaseClient client,
    required String targetUserId,
    required int offset,
    required int limit,
    String? authorId,
    List<String>? postIds,
    bool includeComments = false,
  }) async {
    final scopedAuthorId = authorId?.trim() ?? '';
    final bool hasValidUserId = _isUuid(targetUserId);
    final dynamic res = await _runPostsSelect(client, (String selectCols) {
      if (postIds != null && postIds.isNotEmpty) {
        final base = client
            .from('community_posts')
            .select(selectCols)
            .inFilter('id', postIds);
        final filtered = hasValidUserId
            ? base.or('is_public.eq.true,author_id.eq.$targetUserId')
            : base.eq('is_public', true);
        return filtered
            .order('created_at', ascending: false)
            .range(offset, offset + limit - 1);
      } else if (scopedAuthorId.isEmpty) {
        final base = client.from('community_posts').select(selectCols);
        final filtered = hasValidUserId
            ? base.or('is_public.eq.true,author_id.eq.$targetUserId')
            : base.eq('is_public', true);
        return filtered
            .order('created_at', ascending: false)
            .range(offset, offset + limit - 1);
      } else if (scopedAuthorId == targetUserId) {
        return client
            .from('community_posts')
            .select(selectCols)
            .eq('author_id', scopedAuthorId)
            .order('created_at', ascending: false)
            .range(offset, offset + limit - 1);
      } else {
        return client
            .from('community_posts')
            .select(selectCols)
            .eq('author_id', scopedAuthorId)
            .eq('is_public', true)
            .eq('moderation_status', 'approved')
            .order('created_at', ascending: false)
            .range(offset, offset + limit - 1);
      }
    });

    final rawRows = (res as List)
        .whereType<Map<String, dynamic>>()
        .where(
          (Map<String, dynamic> row) =>
              !_deletedPostIds.contains(row['id']?.toString() ?? ''),
        )
        .toList();
    for (final Map<String, dynamic> row in rawRows) {
      final String id = row['id']?.toString() ?? '';
      if (id.isNotEmpty) _unavailablePostIds.remove(id);
    }
    final pagePostIds = <String>[];
    final pagePollIds = <String>[];

    for (final row in rawRows) {
      final pid = row['id']?.toString() ?? '';
      if (pid.isNotEmpty) pagePostIds.add(pid);
      final rawPoll = row['community_polls'];
      if (rawPoll is Map<String, dynamic>) {
        final pollId = rawPoll['id']?.toString() ?? '';
        if (pollId.isNotEmpty) pagePollIds.add(pollId);
      } else if (rawPoll is List) {
        for (final p in rawPoll.whereType<Map<String, dynamic>>()) {
          final pollId = p['id']?.toString() ?? '';
          if (pollId.isNotEmpty) pagePollIds.add(pollId);
        }
      }
    }

    final Set<String> likedPostIds = <String>{};
    final Map<String, String> userPostReactions = <String, String>{};
    final Map<String, Set<String>> allPostReactions = <String, Set<String>>{};
    final Set<String> bookmarkedPostIds = <String>{};
    final Set<String> repostedPostIds = <String>{};
    final Map<String, Set<String>> userPollVotes = <String, Set<String>>{};

    if (pagePostIds.isNotEmpty) {
      try {
        final int reactionPreviewLimit = (pagePostIds.length * 10).clamp(
          50,
          500,
        );
        List likesRes = const [];
        List ownLikesRes = const [];
        try {
          final List<List<dynamic>> likeResults =
              await Future.wait<List<dynamic>>(<Future<List<dynamic>>>[
                client
                    .from('community_likes')
                    .select('post_id, user_id, reaction')
                    .inFilter('post_id', pagePostIds)
                    .limit(reactionPreviewLimit)
                    .then<List<dynamic>>((v) => v as List<dynamic>),
                if (targetUserId.isNotEmpty)
                  client
                      .from('community_likes')
                      .select('post_id, reaction')
                      .eq('user_id', targetUserId)
                      .inFilter('post_id', pagePostIds)
                      .then<List<dynamic>>((v) => v as List<dynamic>),
              ]);
          likesRes = likeResults[0];
          if (likeResults.length > 1) ownLikesRes = likeResults[1];
        } catch (_) {
          final List<List<dynamic>> likeResults =
              await Future.wait<List<dynamic>>(<Future<List<dynamic>>>[
                client
                    .from('community_likes')
                    .select('post_id, user_id')
                    .inFilter('post_id', pagePostIds)
                    .limit(reactionPreviewLimit)
                    .then<List<dynamic>>((v) => v as List<dynamic>),
                if (targetUserId.isNotEmpty)
                  client
                      .from('community_likes')
                      .select('post_id')
                      .eq('user_id', targetUserId)
                      .inFilter('post_id', pagePostIds)
                      .then<List<dynamic>>((v) => v as List<dynamic>),
              ]);
          likesRes = likeResults[0];
          if (likeResults.length > 1) ownLikesRes = likeResults[1];
        }
        for (final item in likesRes) {
          final id = item['post_id']?.toString();
          final uid = item['user_id']?.toString();
          final rx = item['reaction']?.toString().trim() ?? '👍';
          if (id == null || id.isEmpty) continue;
          if (rx.isNotEmpty) {
            (allPostReactions[id] ??= <String>{}).add(rx);
          }
          if (uid == targetUserId) {
            likedPostIds.add(id);
            userPostReactions[id] = rx.isNotEmpty ? rx : '👍';
          }
        }
        for (final item in ownLikesRes) {
          final id = item['post_id']?.toString();
          final rx = item['reaction']?.toString().trim() ?? '👍';
          if (id == null || id.isEmpty) continue;
          final eff = rx.isNotEmpty ? rx : '👍';
          likedPostIds.add(id);
          userPostReactions[id] = eff;
          (allPostReactions[id] ??= <String>{}).add(eff);
        }
      } catch (e) {
        debugPrint('[CommunityRepository] Error fetching scoped likes: $e');
      }

      if (targetUserId.isNotEmpty) {
        try {
          final bookmarksRes = await client
              .from('community_bookmarks')
              .select('post_id')
              .eq('user_id', targetUserId)
              .inFilter('post_id', pagePostIds);
          for (final item in bookmarksRes as List) {
            final id = item['post_id']?.toString();
            if (id != null) bookmarkedPostIds.add(id);
          }
        } catch (e) {
          debugPrint('[CommunityRepository] Error fetching bookmarks: $e');
        }

        try {
          final repostsRes = await client
              .from('community_reposts')
              .select('post_id')
              .eq('user_id', targetUserId)
              .inFilter('post_id', pagePostIds);
          for (final item in repostsRes as List) {
            final id = item['post_id']?.toString();
            if (id != null) repostedPostIds.add(id);
          }
        } catch (e) {
          debugPrint('[CommunityRepository] Error fetching reposts: $e');
        }
      }
    }

    if (pagePollIds.isNotEmpty && targetUserId.isNotEmpty) {
      try {
        final votesRes = await client
            .from('community_poll_votes')
            .select('poll_id, option_id')
            .eq('user_id', targetUserId)
            .inFilter('poll_id', pagePollIds);
        for (final item in votesRes as List) {
          final pId = item['poll_id']?.toString();
          final oId = item['option_id']?.toString();
          if (pId != null && oId != null) {
            (userPollVotes[pId] ??= <String>{}).add(oId);
          }
        }
      } catch (e) {
        debugPrint('[CommunityRepository] Error fetching poll votes: $e');
      }
    }

    final List<CommunityPost> posts = [];
    final Map<String, String> quotedPostIdsByPostId = <String, String>{};
    for (final row in rawRows) {
      final postId = row['id']?.toString() ?? '';
      final authorProfile = row['profiles'] as Map<String, dynamic>?;
      final authorId = row['author_id']?.toString() ?? '';
      if (_blockedUsers.contains(authorId)) {
        continue;
      }

      final moderationStatus =
          row['moderation_status']?.toString().toLowerCase() ?? 'approved';
      if (moderationStatus == 'rejected' && authorId != targetUserId) {
        continue;
      }

      final author = mapProfileToCommunityAuthor(
        authorId: authorId,
        authorProfile: authorProfile,
        isFollowing: _followedAuthorIds.contains(authorId),
      );

      CommunityTradeSetup? setup = _parseTradeSetupField(
        row['community_post_trade_setups'],
      );

      final List<String> imageUrls = <String>[];
      AppWritingPostAttachment? attachment;
      CommunityAudioAttachment? audioAttachment;
      final attachmentsList = row['community_post_attachments'];
      if (attachmentsList != null && attachmentsList is List) {
        for (final attItem in attachmentsList) {
          final attMap = attItem as Map<String, dynamic>;
          final kind = attMap['kind']?.toString() ?? '';
          final url = attMap['url']?.toString();
          final title = attMap['title']?.toString() ?? '';
          final refId = attMap['ref_id']?.toString() ?? '';

          if (kind == 'image') {
            var img = url ?? refId;
            if (img.isNotEmpty) {
              if (SupabaseConfig.isConfigured) {
                try {
                  img = SupabaseStorageEgress.resolvePublicCdnUrl(
                    client: client,
                    bucket: SupabaseStorageEgress.communityAttachments.bucketId,
                    ref: img,
                  );
                } catch (_) {}
              }
              if (!imageUrls.contains(img)) {
                imageUrls.add(img);
              }
            }
          } else if (kind == 'audio') {
            audioAttachment = _parseAudioAttachmentRow(
              client: client,
              url: url,
              title: title,
              refId: refId,
            );
          } else if (kind == 'note' ||
              kind == 'journal' ||
              kind == 'strategy' ||
              kind == 'manual' ||
              kind == 'document') {
            final linkKind = AppLinkKind.fromHost(kind) ?? AppLinkKind.note;
            attachment = AppWritingPostAttachment.manual(
              source: AppLinkRef(
                kind: linkKind,
                id: refId,
                title: title,
                subtitle: url,
              ),
              excerpt: title,
            );
          } else if (kind == 'chart_candles' && url != null) {
            try {
              final decoded = jsonDecode(url);
              if (decoded is List) {
                final candles = <UiCandle>[];
                for (final item in decoded) {
                  if (item is Map) {
                    final time = DateTime.tryParse('${item['time']}');
                    if (time != null) {
                      candles.add(
                        UiCandle(
                          time: time,
                          open: (item['open'] as num?)?.toDouble() ?? 0.0,
                          high: (item['high'] as num?)?.toDouble() ?? 0.0,
                          low: (item['low'] as num?)?.toDouble() ?? 0.0,
                          close: (item['close'] as num?)?.toDouble() ?? 0.0,
                          volume: (item['volume'] as num?)?.toDouble() ?? 0.0,
                        ),
                      );
                    }
                  }
                }
                if (candles.isNotEmpty && setup != null) {
                  setup = setup.copyWith(
                    candles: candles,
                    candlesFromImage:
                        title == 'Image-derived candles (approximate)',
                  );
                }
              }
            } catch (_) {}
          }
        }
      }

      final CommunityPoll? poll = _parsePollField(
        row['community_polls'],
        userVotedOptionIds:
            userPollVotes[((row['community_polls'] is List &&
                        (row['community_polls'] as List).isNotEmpty)
                    ? ((row['community_polls'] as List).first as Map)['id']
                    : (row['community_polls'] is Map
                          ? (row['community_polls'] as Map)['id']
                          : null))
                ?.toString()] ??
            const <String>{},
      );

      final ({String body, String? quotedId, String? videoUrl}) parsedBody =
          _extractQuotedPostRef(row['body'] as String? ?? '');
      final String? structuredQuotedId =
          row['quoted_post_id']?.toString().trim().isNotEmpty == true
          ? row['quoted_post_id'].toString().trim()
          : parsedBody.quotedId;
      if (structuredQuotedId != null && structuredQuotedId.isNotEmpty) {
        quotedPostIdsByPostId[postId] = structuredQuotedId;
      }
      final String? structuredVideoUrl =
          row['video_url']?.toString().trim().isNotEmpty == true
          ? row['video_url'].toString().trim()
          : parsedBody.videoUrl;
      final CommunityLinkPreview? parsedLinkPreview =
          CommunityLinkPreview.fromJson(row['link_preview']);
      final DateTime? updatedAt = DateTime.tryParse(
        row['updated_at']?.toString() ?? '',
      );
      final DateTime createdAt =
          DateTime.tryParse(row['created_at']?.toString() ?? '') ??
          DateTime.now();

      posts.add(
        CommunityPost(
          id: postId,
          author: author,
          body: parsedBody.body,
          createdAt: createdAt,
          updatedAt: updatedAt,
          isPinned: row['is_pinned'] as bool? ?? false,
          isPublic: row['is_public'] as bool? ?? false,
          tickers:
              (row['tickers'] as List?)?.map((e) => e.toString()).toList() ??
              const [],
          tags:
              (row['tags'] as List?)?.map((e) => e.toString()).toList() ??
              const [],
          topic: row['topic']?.toString().trim().isNotEmpty == true
              ? row['topic'].toString().trim()
              : null,
          tradeSetup: setup,
          linkPreview: parsedLinkPreview,
          imageUrl: imageUrls.isNotEmpty ? imageUrls.first : null,
          imageUrls: imageUrls,
          audioAttachment: audioAttachment,
          videoUrl: structuredVideoUrl,
          quotedDiscussionId:
              row['quoted_discussion_id']?.toString().trim().isNotEmpty == true
              ? row['quoted_discussion_id'].toString().trim()
              : null,
          quotedDiscussionReplyId:
              row['quoted_discussion_reply_id']?.toString().trim().isNotEmpty ==
                  true
              ? row['quoted_discussion_reply_id'].toString().trim()
              : null,
          promotedDiscussionId:
              row['promoted_discussion_id']?.toString().trim().isNotEmpty ==
                  true
              ? row['promoted_discussion_id'].toString().trim()
              : null,
          sentiment: _parseSentimentField(row['sentiment']),
          replyAudience: _parseReplyAudienceField(row['reply_audience']),
          scheduledFor: DateTime.tryParse(
            row['scheduled_for']?.toString() ?? '',
          ),
          publishStatus:
              row['publish_status']?.toString().trim().isNotEmpty == true
              ? row['publish_status'].toString().trim()
              : 'published',
          contentWarning:
              row['content_warning']?.toString().trim().isNotEmpty == true
              ? row['content_warning'].toString().trim()
              : null,
          isNfaDisclosed: row['is_nfa_disclosed'] == true,
          threadRootId: row['thread_root_id']?.toString(),
          threadPosition: (row['thread_position'] as num?)?.toInt() ?? 0,
          isEdited:
              updatedAt != null &&
              updatedAt.difference(createdAt).inSeconds > 15,
          editedAt:
              updatedAt != null &&
                  updatedAt.difference(createdAt).inSeconds > 15
              ? updatedAt
              : null,
          attachment: attachment,
          poll: poll,
          likes: (row['likes_count'] as num?)?.toInt() ?? 0,
          comments: (row['comments_count'] as num?)?.toInt() ?? 0,
          reposts: (row['reposts_count'] as num?)?.toInt() ?? 0,
          views: (row['views_count'] as num?)?.toInt() ?? 0,
          liked: likedPostIds.contains(postId),
          userReaction: userPostReactions[postId],
          reactions: (allPostReactions[postId] ?? <String>{}).toList(),
          reposted: repostedPostIds.contains(postId),
          bookmarked: bookmarkedPostIds.contains(postId),
          moderationStatus: row['moderation_status']?.toString() ?? 'approved',
        ),
      );
    }

    if (quotedPostIdsByPostId.isNotEmpty) {
      final Map<String, CommunityPost> resolvedQuoted = <String, CommunityPost>{
        for (final p in posts) p.id: p,
      };
      final Set<String> missingIds = <String>{};
      for (final String qId in quotedPostIdsByPostId.values) {
        if (resolvedQuoted.containsKey(qId)) continue;
        final CommunityPost? cached = findPost(qId);
        if (cached != null) {
          resolvedQuoted[qId] = cached;
        } else if (_isUuid(qId)) {
          missingIds.add(qId);
        }
      }
      if (missingIds.isNotEmpty) {
        final Map<String, CommunityPost> fetched =
            await _fetchMinimalQuotedPosts(client, missingIds);
        resolvedQuoted.addAll(fetched);
      }
      for (int i = 0; i < posts.length; i++) {
        final String? qId = quotedPostIdsByPostId[posts[i].id];
        if (qId == null) continue;
        final CommunityPost? qPost = resolvedQuoted[qId];
        if (qPost != null) {
          posts[i] = posts[i].copyWith(quoted: qPost);
        }
      }
    }

    await _hydrateQuotedDiscussions(posts);

    final Map<String, List<CommunityComment>> pageComments = {};
    if (includeComments && pagePostIds.isNotEmpty) {
      try {
        dynamic commentsRes;
        try {
          commentsRes = await client
              .from('community_comments')
              .select(
                'id, post_id, author_id, parent_id, body, created_at, edited_at, is_pinned, deleted_at, likes_count, '
                'profiles!community_comments_author_id_fkey(id, handle, display_name, avatar_url, bio, role, verified, subscription_tier)',
              )
              .inFilter('post_id', pagePostIds)
              .order('created_at', ascending: true)
              .limit(300);
        } on PostgrestException catch (error) {
          if (error.code != '42703' && error.code != 'PGRST204') rethrow;
          commentsRes = await client
              .from('community_comments')
              .select(
                'id, post_id, author_id, parent_id, body, created_at, likes_count, '
                'profiles!community_comments_author_id_fkey(id, handle, display_name, avatar_url, bio, role, verified, subscription_tier)',
              )
              .inFilter('post_id', pagePostIds)
              .order('created_at', ascending: true)
              .limit(300);
        }

        final commentRows = (commentsRes as List)
            .whereType<Map<String, dynamic>>()
            .where((r) => r['deleted_at'] == null)
            .toList();
        final commentIds = commentRows
            .map((r) => r['id']?.toString() ?? '')
            .where((id) => id.isNotEmpty)
            .toList();

        final Map<String, String> userCommentLikes = {};
        final Map<String, Set<String>> commentReactions = {};
        if (targetUserId.isNotEmpty) {
          userCommentLikes.addAll(
            await _loadLocalCommentReactions(targetUserId),
          );
        }

        if (commentIds.isNotEmpty) {
          final int reactionPreviewLimit = (commentIds.length * 10).clamp(
            50,
            500,
          );
          try {
            final List<List<dynamic>> likeResults =
                await Future.wait<List<dynamic>>(<Future<List<dynamic>>>[
                  client
                      .from('community_comment_likes')
                      .select('comment_id, user_id, reaction')
                      .inFilter('comment_id', commentIds)
                      .limit(reactionPreviewLimit)
                      .then<List<dynamic>>((v) => v as List<dynamic>),
                  if (targetUserId.isNotEmpty)
                    client
                        .from('community_comment_likes')
                        .select('comment_id, reaction')
                        .eq('user_id', targetUserId)
                        .inFilter('comment_id', commentIds)
                        .then<List<dynamic>>((v) => v as List<dynamic>),
                ]);
            if (targetUserId.isNotEmpty) {
              userCommentLikes.clear();
            }
            for (final r in likeResults[0]) {
              final cid = r['comment_id']?.toString();
              final uid = r['user_id']?.toString();
              final rx = r['reaction']?.toString().trim() ?? '👍';
              if (cid == null || cid.isEmpty) continue;
              if (rx.isNotEmpty) {
                (commentReactions[cid] ??= <String>{}).add(rx);
              }
              if (targetUserId.isNotEmpty && uid == targetUserId) {
                userCommentLikes[cid] = rx.isNotEmpty ? rx : '👍';
              }
            }
            if (likeResults.length > 1) {
              for (final r in likeResults[1]) {
                final cid = r['comment_id']?.toString();
                final rx = r['reaction']?.toString().trim() ?? '👍';
                if (cid == null || cid.isEmpty) continue;
                final eff = rx.isNotEmpty ? rx : '👍';
                userCommentLikes[cid] = eff;
                (commentReactions[cid] ??= <String>{}).add(eff);
              }
            }
          } catch (_) {
            try {
              final List<List<dynamic>> likeResults =
                  await Future.wait<List<dynamic>>(<Future<List<dynamic>>>[
                    client
                        .from('unified_comment_likes')
                        .select('comment_id, user_id, reaction')
                        .inFilter('comment_id', commentIds)
                        .limit(reactionPreviewLimit)
                        .then<List<dynamic>>((v) => v as List<dynamic>),
                    if (targetUserId.isNotEmpty)
                      client
                          .from('unified_comment_likes')
                          .select('comment_id, reaction')
                          .eq('user_id', targetUserId)
                          .inFilter('comment_id', commentIds)
                          .then<List<dynamic>>((v) => v as List<dynamic>),
                  ]);
              for (final r in likeResults[0]) {
                final cid = r['comment_id']?.toString();
                final uid = r['user_id']?.toString();
                final rx = r['reaction']?.toString().trim() ?? '👍';
                if (cid == null || cid.isEmpty) continue;
                if (rx.isNotEmpty) {
                  (commentReactions[cid] ??= <String>{}).add(rx);
                }
                if (targetUserId.isNotEmpty && uid == targetUserId) {
                  userCommentLikes[cid] = rx.isNotEmpty ? rx : '👍';
                }
              }
              if (likeResults.length > 1) {
                for (final r in likeResults[1]) {
                  final cid = r['comment_id']?.toString();
                  final rx = r['reaction']?.toString().trim() ?? '👍';
                  if (cid == null || cid.isEmpty) continue;
                  final eff = rx.isNotEmpty ? rx : '👍';
                  userCommentLikes[cid] = eff;
                  (commentReactions[cid] ??= <String>{}).add(eff);
                }
              }
            } catch (_) {}
          }
        }

        final Map<String, List<CommunityComment>> grouped = {};
        for (final row in commentRows) {
          final postId = row['post_id']?.toString();
          if (postId == null) continue;
          final commentAuthorId = row['author_id']?.toString() ?? '';
          if (_blockedUsers.contains(commentAuthorId)) continue;

          final profile = row['profiles'] as Map<String, dynamic>?;
          final commentSubTier =
              (profile?['subscription_tier'] as String?)
                  ?.toLowerCase()
                  .trim() ??
              'free';
          final commentAuthor = CommunityAuthor(
            id: commentAuthorId,
            handle:
                (profile?['handle'] ?? profile?['username']) as String? ??
                'trader',
            displayName:
                profile?['display_name'] as String? ??
                profile?['handle'] as String? ??
                'Trader',
            userRole: _parseUserRole(profile?['role'] as String?),
            avatarUrl: _resolveAvatarUrl(profile?['avatar_url'] as String?),
            bio: profile?['bio'] as String?,
            verified: profile?['verified'] as bool? ?? false,
            subscriptionTier: commentSubTier,
            tier: AppTokens.parseTier(commentSubTier),
          );

          final commentId = row['id']?.toString() ?? '';
          final userRx = userCommentLikes[commentId];
          final isLiked = userRx != null;
          final rxSet = commentReactions[commentId] ?? <String>{};
          if (userRx != null) {
            rxSet.add(userRx);
          }
          final serverLikes = (row['likes_count'] as num?)?.toInt() ?? 0;
          final effectiveLikes = isLiked && serverLikes == 0 ? 1 : serverLikes;

          (grouped[postId] ??= <CommunityComment>[]).add(
            CommunityComment(
              id: commentId,
              postId: postId,
              author: commentAuthor,
              body: row['body'] as String? ?? '',
              createdAt:
                  DateTime.tryParse(row['created_at']?.toString() ?? '') ??
                  DateTime.now(),
              editedAt: DateTime.tryParse(row['edited_at']?.toString() ?? ''),
              isPinned: row['is_pinned'] == true,
              likes: effectiveLikes,
              liked: isLiked,
              userReaction: userRx,
              reactions: rxSet.toList(),
              parentCommentId: row['parent_id']?.toString(),
            ),
          );
        }
        grouped.forEach((id, comments) {
          pageComments[id] = buildCommunityCommentTree(comments);
        });
      } catch (e) {
        debugPrint('[CommunityRepository] Error fetching scoped comments: $e');
      }
    }

    return (posts: posts, comments: pageComments, rawRowCount: rawRows.length);
  }

  Future<List<CommunityPost>?> _fetchBookmarkedPosts(
    SupabaseClient client,
    String targetUserId,
  ) async {
    if (targetUserId.isEmpty) return const <CommunityPost>[];
    try {
      final dynamic response = await client
          .from('community_bookmarks')
          .select('post_id')
          .eq('user_id', targetUserId)
          .order('created_at', ascending: false)
          .limit(200);
      final List<String> ids = (response as List)
          .map((dynamic row) => row['post_id']?.toString() ?? '')
          .where((String id) => id.isNotEmpty)
          .toSet()
          .toList(growable: false);
      if (ids.isEmpty) return const <CommunityPost>[];

      final List<CommunityPost> posts = <CommunityPost>[];
      for (int start = 0; start < ids.length; start += _postsPageSize) {
        final List<String> chunk = ids.sublist(
          start,
          math.min(start + _postsPageSize, ids.length),
        );
        final page = await _fetchPostsPage(
          client: client,
          targetUserId: targetUserId,
          offset: 0,
          limit: chunk.length,
          postIds: chunk,
        );
        posts.addAll(page.posts.where((CommunityPost post) => post.bookmarked));
      }
      return posts;
    } catch (error) {
      debugPrint('[CommunityRepository] Error fetching saved posts: $error');
      return null;
    }
  }

  static final RegExp _quotedPostRefPattern = RegExp(
    r'(?:\r?\n)*Quoted post:\s*/community\?post=([^\s]+)\s*$',
    caseSensitive: false,
  );
  static final RegExp _videoRefPattern = RegExp(
    r'(?:\r?\n)*Video:\s*(https?://[^\s]+)\s*$',
    caseSensitive: false,
  );

  static ({String body, String? quotedId, String? videoUrl})
  _extractQuotedPostRef(String rawBody) {
    String clean = rawBody;
    String? quotedId;
    String? videoUrl;

    final Match? qMatch = _quotedPostRefPattern.firstMatch(clean);
    if (qMatch != null) {
      final String rawId = qMatch.group(1)?.trim() ?? '';
      String decodedId = rawId;
      try {
        decodedId = Uri.decodeQueryComponent(rawId);
      } catch (_) {}
      if (decodedId.isNotEmpty) quotedId = decodedId;
      clean = clean.substring(0, qMatch.start).trimRight();
    }

    final Match? vMatch = _videoRefPattern.firstMatch(clean);
    if (vMatch != null) {
      final String url = vMatch.group(1)?.trim() ?? '';
      if (url.isNotEmpty) videoUrl = url;
      clean = clean.substring(0, vMatch.start).trimRight();
    }

    return (body: clean, quotedId: quotedId, videoUrl: videoUrl);
  }

  Future<Map<String, CommunityPost>> _fetchMinimalQuotedPosts(
    SupabaseClient client,
    Set<String> ids,
  ) async {
    final List<String> validIds = ids.where(_isUuid).toList(growable: false);
    if (validIds.isEmpty) return const <String, CommunityPost>{};
    try {
      final res = await client
          .from('community_posts')
          .select(
            'id, author_id, body, tickers, tags, is_public, created_at, '
            'likes_count, comments_count, reposts_count, views_count, moderation_status, '
            'profiles!community_posts_author_id_fkey(id, handle, display_name, avatar_url, bio, role, verified)',
          )
          .inFilter('id', validIds);
      final Map<String, CommunityPost> result = <String, CommunityPost>{};
      for (final dynamic item in (res as List)) {
        if (item is! Map<String, dynamic>) continue;
        final String id = item['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        final String authorId = item['author_id']?.toString() ?? '';
        final author = mapProfileToCommunityAuthor(
          authorId: authorId,
          authorProfile: item['profiles'] as Map<String, dynamic>?,
          isFollowing: _followedAuthorIds.contains(authorId),
        );
        final ({String body, String? quotedId, String? videoUrl}) cleaned =
            _extractQuotedPostRef(item['body'] as String? ?? '');
        result[id] = CommunityPost(
          id: id,
          author: author,
          body: cleaned.body,
          createdAt:
              DateTime.tryParse(item['created_at']?.toString() ?? '') ??
              DateTime.now(),
          isPublic: item['is_public'] as bool? ?? true,
          tickers:
              (item['tickers'] as List?)?.map((e) => e.toString()).toList() ??
              const [],
          tags:
              (item['tags'] as List?)?.map((e) => e.toString()).toList() ??
              const [],
          videoUrl: cleaned.videoUrl,
          likes: (item['likes_count'] as num?)?.toInt() ?? 0,
          comments: (item['comments_count'] as num?)?.toInt() ?? 0,
          reposts: (item['reposts_count'] as num?)?.toInt() ?? 0,
          views: (item['views_count'] as num?)?.toInt() ?? 0,
          moderationStatus: item['moderation_status']?.toString() ?? 'approved',
        );
      }
      return result;
    } catch (e) {
      debugPrint('[CommunityRepository] _fetchMinimalQuotedPosts error: $e');
      return const <String, CommunityPost>{};
    }
  }

  Future<
    ({Map<String, int> followers, Map<String, int> following, bool succeeded})
  >
  _fetchAuthorFollowCounts(
    SupabaseClient client,
    Iterable<String> authorIds,
  ) async {
    final uniqueIds = authorIds.where(_isUuid).toSet().toList();
    if (uniqueIds.isEmpty) {
      return (
        followers: <String, int>{},
        following: <String, int>{},
        succeeded: true,
      );
    }

    const int batchSize = 50;
    const int pageSize = 1000;
    final Map<String, int> followers = <String, int>{
      for (final id in uniqueIds) id: 0,
    };
    final Map<String, int> following = <String, int>{
      for (final id in uniqueIds) id: 0,
    };

    Future<List<Map<String, dynamic>>> fetchFiltered(
      String table,
      String selectCols,
      String filterCol,
      String orderSecondaryCol,
      List<String> chunk,
    ) async {
      final rows = <Map<String, dynamic>>[];
      int offset = 0;
      while (true) {
        final res = await client
            .from(table)
            .select(selectCols)
            .inFilter(filterCol, chunk)
            .order(filterCol, ascending: true)
            .order(orderSecondaryCol, ascending: true)
            .range(offset, offset + pageSize - 1);
        final list = (res as List).whereType<Map<String, dynamic>>().toList();
        rows.addAll(list);
        if (list.length < pageSize) break;
        offset += pageSize;
      }
      return rows;
    }

    Future<void> queryTable({
      required String table,
      required String followerCol,
      required String followingCol,
    }) async {
      final chunks = <List<String>>[];
      for (int i = 0; i < uniqueIds.length; i += batchSize) {
        chunks.add(
          uniqueIds.sublist(i, math.min(i + batchSize, uniqueIds.length)),
        );
      }
      final results = await Future.wait(
        chunks.map((chunk) async {
          final cols = '$followerCol, $followingCol';
          final res = await Future.wait([
            fetchFiltered(table, cols, followingCol, followerCol, chunk),
            fetchFiltered(table, cols, followerCol, followingCol, chunk),
          ]);
          return (followerRows: res[0], followingRows: res[1]);
        }),
      );
      for (final entry in results) {
        for (final row in entry.followerRows) {
          final uid = row[followingCol]?.toString() ?? '';
          if (uid.isNotEmpty) {
            followers[uid] = (followers[uid] ?? 0) + 1;
          }
        }
        for (final row in entry.followingRows) {
          final uid = row[followerCol]?.toString() ?? '';
          if (uid.isNotEmpty) {
            following[uid] = (following[uid] ?? 0) + 1;
          }
        }
      }
    }

    try {
      await queryTable(
        table: 'community_follows',
        followerCol: 'follower_id',
        followingCol: 'following_id',
      );
      return (followers: followers, following: following, succeeded: true);
    } catch (e) {
      debugPrint(
        '[CommunityRepository] Error fetching batch community_follows: $e',
      );
      followers.updateAll((_, _) => 0);
      following.updateAll((_, _) => 0);
      try {
        await queryTable(
          table: 'follows',
          followerCol: 'follower_id',
          followingCol: 'followee_id',
        );
        return (followers: followers, following: following, succeeded: true);
      } catch (e2) {
        debugPrint(
          '[CommunityRepository] Error fetching batch follows fallback: $e2',
        );
        return (
          followers: <String, int>{},
          following: <String, int>{},
          succeeded: false,
        );
      }
    }
  }

  final Map<String, String?> _authorAvatarOverrides = <String, String?>{};
  DateTime? _lastAuthorProfilesSyncedAt;
  bool _isSyncingAuthorProfiles = false;
  static const Duration _authorProfileSyncTtl = Duration(minutes: 2);

  CommunityAuthor _transformAuthor(
    CommunityAuthor author, {
    String? targetAuthorId,
    bool? isFollowingOverride,
    int? followersOverride,
    int? followingOverride,
    int? postsCountOverride,
    String? avatarUrlOverride,
    bool clearAvatarUrl = false,
    String? displayNameOverride,
    String? handleOverride,
    String? bioOverride,
    bool? verifiedOverride,
    String? subscriptionTierOverride,
    AppTier? tierOverride,
  }) {
    final id = author.id;
    if (targetAuthorId != null && id != targetAuthorId) return author;
    final nextFollowers = followersOverride ?? _authorFollowersCount[id];
    final nextFollowing = followingOverride ?? _authorFollowingCount[id];
    final nextFollowState =
        isFollowingOverride ??
        (_hasLoadedFollows
            ? _followedAuthorIds.contains(id)
            : author.isFollowing);
    final currentOverride = _currentAuthorOverride;
    final bool isCurrentOwner =
        currentOverride != null &&
        currentOverride.id.isNotEmpty &&
        id == currentOverride.id;
    final AppTier? nextTier =
        tierOverride ?? (isCurrentOwner ? currentOverride.tier : null);
    final String? nextSubTier =
        subscriptionTierOverride ??
        (isCurrentOwner ? currentOverride.subscriptionTier : null);

    final bool hasStoredAvatarOverride = _authorAvatarOverrides.containsKey(id);
    final String? resolvedOwnerAvatar = isCurrentOwner
        ? currentOverride.avatarUrl
        : null;
    final bool shouldClearAvatar =
        clearAvatarUrl ||
        (avatarUrlOverride == null &&
            hasStoredAvatarOverride &&
            _authorAvatarOverrides[id] == null);
    final String? nextAvatar = shouldClearAvatar
        ? null
        : (avatarUrlOverride ??
              (hasStoredAvatarOverride ? _authorAvatarOverrides[id] : null) ??
              (resolvedOwnerAvatar != null && resolvedOwnerAvatar.isNotEmpty
                  ? resolvedOwnerAvatar
                  : null));
    final bool avatarChanged = shouldClearAvatar
        ? author.avatarUrl != null
        : (nextAvatar != null && nextAvatar != author.avatarUrl);

    final String? nextDisplayName =
        displayNameOverride ??
        (isCurrentOwner && currentOverride.displayName.isNotEmpty
            ? currentOverride.displayName
            : null);
    final String? nextHandle =
        handleOverride ??
        (isCurrentOwner && currentOverride.handle.isNotEmpty
            ? currentOverride.handle
            : null);

    if ((nextFollowers == null || nextFollowers == author.followers) &&
        (nextFollowing == null || nextFollowing == author.following) &&
        (postsCountOverride == null ||
            postsCountOverride == author.postsCount) &&
        nextFollowState == author.isFollowing &&
        (nextTier == null || nextTier == author.tier) &&
        (nextSubTier == null || nextSubTier == author.subscriptionTier) &&
        !avatarChanged &&
        (nextDisplayName == null || nextDisplayName == author.displayName) &&
        (nextHandle == null || nextHandle == author.handle) &&
        (bioOverride == null || bioOverride == author.bio) &&
        (verifiedOverride == null || verifiedOverride == author.rawVerified)) {
      return author;
    }
    return author.copyWith(
      displayName: nextDisplayName,
      handle: nextHandle,
      avatarUrl: shouldClearAvatar ? null : nextAvatar,
      clearAvatarUrl: shouldClearAvatar,
      bio: bioOverride,
      verified: verifiedOverride,
      followers: nextFollowers,
      following: nextFollowing,
      postsCount: postsCountOverride,
      isFollowing: nextFollowState,
      tier: nextTier,
      subscriptionTier: nextSubTier,
    );
  }

  CommunityPost _applyAuthorUpdateToPost(
    CommunityPost post,
    CommunityAuthor Function(CommunityAuthor) updateFn,
  ) {
    final CommunityAuthor updatedAuthor = updateFn(post.author);
    final CommunityPost? updatedQuoted = post.quoted != null
        ? _applyAuthorUpdateToPost(post.quoted!, updateFn)
        : null;
    if (identical(updatedAuthor, post.author) &&
        identical(updatedQuoted, post.quoted)) {
      return post;
    }
    return post.copyWith(author: updatedAuthor, quoted: updatedQuoted);
  }

  CommunityComment _applyAuthorUpdateToComment(
    CommunityComment comment,
    CommunityAuthor Function(CommunityAuthor) updateFn,
  ) {
    final CommunityAuthor updatedAuthor = updateFn(comment.author);
    bool repliesChanged = false;
    final List<CommunityComment> updatedReplies = comment.replies.isEmpty
        ? comment.replies
        : comment.replies.map((CommunityComment reply) {
            final CommunityComment next = _applyAuthorUpdateToComment(
              reply,
              updateFn,
            );
            if (!identical(next, reply)) repliesChanged = true;
            return next;
          }).toList();
    if (identical(updatedAuthor, comment.author) && !repliesChanged) {
      return comment;
    }
    return comment.copyWith(author: updatedAuthor, replies: updatedReplies);
  }

  void _applyAuthorCountsToCollections({
    String? targetAuthorId,
    bool? isFollowingOverride,
    int? followersOverride,
    int? followingOverride,
    int? postsCountOverride,
    String? avatarUrlOverride,
    bool clearAvatarUrl = false,
    String? displayNameOverride,
    String? handleOverride,
    String? bioOverride,
    bool? verifiedOverride,
    String? subscriptionTierOverride,
    AppTier? tierOverride,
  }) {
    CommunityAuthor updateFn(CommunityAuthor a) => _transformAuthor(
      a,
      targetAuthorId: targetAuthorId,
      isFollowingOverride: isFollowingOverride,
      followersOverride: followersOverride,
      followingOverride: followingOverride,
      postsCountOverride: postsCountOverride,
      avatarUrlOverride: avatarUrlOverride,
      clearAvatarUrl: clearAvatarUrl,
      displayNameOverride: displayNameOverride,
      handleOverride: handleOverride,
      bioOverride: bioOverride,
      verifiedOverride: verifiedOverride,
      subscriptionTierOverride: subscriptionTierOverride,
      tierOverride: tierOverride,
    );

    _suggestedTraders = _suggestedTraders.map(updateFn).toList();
    _forYouPosts = _forYouPosts
        .map((p) => _applyAuthorUpdateToPost(p, updateFn))
        .toList();
    _followingPosts = _followingPosts
        .map((p) => _applyAuthorUpdateToPost(p, updateFn))
        .toList();
    _signalPosts = _signalPosts
        .map((p) => _applyAuthorUpdateToPost(p, updateFn))
        .toList();
    _bookmarkedPosts = _bookmarkedPosts
        .map((p) => _applyAuthorUpdateToPost(p, updateFn))
        .toList();
    _leaderboard = _leaderboard
        .map((e) => MapEntry(updateFn(e.key), e.value))
        .toList();
    for (final key in _leaderboardByPeriod.keys.toList()) {
      _leaderboardByPeriod[key] = _leaderboardByPeriod[key]!
          .map((e) => MapEntry(updateFn(e.key), e.value))
          .toList();
    }
    for (final postId in _commentsByPost.keys.toList()) {
      final List<CommunityComment> comments = _commentsByPost[postId]!;
      _commentsByPost[postId] = comments
          .map((c) => _applyAuthorUpdateToComment(c, updateFn))
          .toList();
    }
    if (_notifications.isNotEmpty) {
      _notifications = _notifications.map((CommunityNotificationItem item) {
        if (item.actor == null) return item;
        final CommunityAuthor nextActor = updateFn(item.actor!);
        return identical(nextActor, item.actor)
            ? item
            : item.copyWith(actor: nextActor);
      }).toList();
    }
  }

  /// Syncs authoritative author profile fields (especially [avatarUrl],
  /// [displayName], [handle], [bio], and tier) across every cached feed list,
  /// comment tree, suggestion list, leaderboard, and notification entry.
  void syncAuthorProfile(
    String authorId, {
    String? avatarUrl,
    bool clearAvatarUrl = false,
    String? displayName,
    String? handle,
    String? bio,
    bool? verified,
    String? subscriptionTier,
    AppTier? tier,
  }) {
    final String cleanId = authorId.trim();
    if (cleanId.isEmpty) return;

    final String? normalizedAvatar = clearAvatarUrl
        ? null
        : (avatarUrl != null && avatarUrl.trim().isNotEmpty
              ? _resolveAvatarUrl(avatarUrl.trim())
              : null);
    if (clearAvatarUrl) {
      _authorAvatarOverrides[cleanId] = null;
    } else if (normalizedAvatar != null) {
      _authorAvatarOverrides[cleanId] = normalizedAvatar;
    }

    final String? cleanHandle = handle != null && handle.trim().isNotEmpty
        ? (handle.trim().startsWith('@')
              ? handle.trim().substring(1)
              : handle.trim())
        : null;
    final String? cleanName =
        displayName != null && displayName.trim().isNotEmpty
        ? displayName.trim()
        : null;
    final AppTier? effectiveTier =
        tier ??
        (subscriptionTier != null && subscriptionTier.trim().isNotEmpty
            ? AppTokens.parseTier(subscriptionTier)
            : null);

    if (_currentAuthorOverride != null &&
        _currentAuthorOverride!.id == cleanId) {
      _currentAuthorOverride = _currentAuthorOverride!.copyWith(
        avatarUrl: clearAvatarUrl ? null : normalizedAvatar,
        clearAvatarUrl: clearAvatarUrl,
        displayName: cleanName,
        handle: cleanHandle,
        bio: bio,
        verified: verified,
        subscriptionTier: subscriptionTier,
        tier: effectiveTier,
      );
    }

    _applyAuthorCountsToCollections(
      targetAuthorId: cleanId,
      avatarUrlOverride: normalizedAvatar,
      clearAvatarUrl: clearAvatarUrl,
      displayNameOverride: cleanName,
      handleOverride: cleanHandle,
      bioOverride: bio,
      verifiedOverride: verified,
      subscriptionTierOverride: subscriptionTier,
      tierOverride: effectiveTier,
    );
    _schedulePersistCache();
    if (!_disposed) notifyListeners();
  }

  /// Batch-refreshes profile avatars and display metadata for authors visible
  /// across cached feeds, suggested traders, comments, and notifications so
  /// avatars appear immediately without requiring the user to open a profile.
  Future<bool> syncVisibleAuthorProfiles({bool force = false}) async {
    if (_disposed || !SupabaseConfig.isConfigured || _isSyncingAuthorProfiles) {
      return false;
    }
    final client = SupabaseConfig.client;
    if (client == null) return false;

    final Set<String> candidateIds = <String>{};
    bool hasMissingAvatar = false;

    void inspectAuthor(CommunityAuthor a) {
      if (!_isUuid(a.id)) return;
      candidateIds.add(a.id);
      if (a.avatarUrl == null || a.avatarUrl!.trim().isEmpty) {
        hasMissingAvatar = true;
      }
    }

    for (final CommunityPost p in _forYouPosts) {
      inspectAuthor(p.author);
      if (p.quoted != null) inspectAuthor(p.quoted!.author);
    }
    for (final CommunityAuthor a in _suggestedTraders) {
      inspectAuthor(a);
    }
    for (final MapEntry<CommunityAuthor, double> entry in _leaderboard) {
      inspectAuthor(entry.key);
    }
    for (final List<CommunityComment> comments in _commentsByPost.values) {
      for (final CommunityComment c in comments) {
        inspectAuthor(c.author);
        for (final CommunityComment r in c.replies) {
          inspectAuthor(r.author);
        }
      }
    }
    for (final CommunityNotificationItem n in _notifications) {
      if (n.actor != null) inspectAuthor(n.actor!);
    }

    if (candidateIds.isEmpty) return false;

    final bool withinTtl =
        _lastAuthorProfilesSyncedAt != null &&
        DateTime.now().toUtc().difference(_lastAuthorProfilesSyncedAt!) <
            _authorProfileSyncTtl;
    if (!force && withinTtl && !hasMissingAvatar) {
      return false;
    }

    _isSyncingAuthorProfiles = true;
    try {
      final List<String> batchIds = candidateIds.take(60).toList(growable: false);
      final dynamic rawRows = await client
          .from('profiles')
          .select(
            'id, handle, display_name, avatar_url, verified, subscription_tier, role',
          )
          .inFilter('id', batchIds);
      if (_disposed || rawRows is! List) return false;

      final Map<String, Map<String, dynamic>> byId =
          <String, Map<String, dynamic>>{};
      for (final dynamic item in rawRows) {
        if (item is! Map) continue;
        final Map<String, dynamic> map = Map<String, dynamic>.from(item);
        final String id = map['id']?.toString().trim() ?? '';
        if (id.isEmpty) continue;
        byId[id] = map;
        final String? rawAvatar = map['avatar_url']?.toString().trim();
        _authorAvatarOverrides[id] =
            (rawAvatar != null && rawAvatar.isNotEmpty)
            ? _resolveAvatarUrl(rawAvatar)
            : null;
      }

      if (byId.isEmpty) {
        _lastAuthorProfilesSyncedAt = DateTime.now().toUtc();
        return false;
      }

      bool changed = false;
      CommunityAuthor applyBatch(CommunityAuthor a) {
        final Map<String, dynamic>? row = byId[a.id];
        if (row == null) return a;
        final String? rawAvatar = row['avatar_url']?.toString().trim();
        final String? nextAvatar = (rawAvatar != null && rawAvatar.isNotEmpty)
            ? _resolveAvatarUrl(rawAvatar)
            : null;
        final String? rawName = row['display_name']?.toString().trim();
        final String? rawHandle = row['handle']?.toString().trim();
        final String? cleanHandle = (rawHandle != null && rawHandle.isNotEmpty)
            ? (rawHandle.startsWith('@') ? rawHandle.substring(1) : rawHandle)
            : null;
        final String? subTier =
            (row['subscription_tier'] as String?)?.toLowerCase().trim();
        final bool? verified = row['verified'] as bool?;

        final CommunityAuthor updated = _transformAuthor(
          a,
          avatarUrlOverride: nextAvatar,
          clearAvatarUrl: nextAvatar == null,
          displayNameOverride: (rawName != null && rawName.isNotEmpty)
              ? rawName
              : null,
          handleOverride: cleanHandle,
          verifiedOverride: verified,
          subscriptionTierOverride: (subTier != null && subTier.isNotEmpty)
              ? subTier
              : null,
          tierOverride: (subTier != null && subTier.isNotEmpty)
              ? AppTokens.parseTier(subTier)
              : null,
        );
        if (!identical(updated, a)) changed = true;
        return updated;
      }

      _suggestedTraders = _suggestedTraders.map(applyBatch).toList();
      _forYouPosts = _forYouPosts
          .map((p) => _applyAuthorUpdateToPost(p, applyBatch))
          .toList();
      _followingPosts = _followingPosts
          .map((p) => _applyAuthorUpdateToPost(p, applyBatch))
          .toList();
      _signalPosts = _signalPosts
          .map((p) => _applyAuthorUpdateToPost(p, applyBatch))
          .toList();
      _bookmarkedPosts = _bookmarkedPosts
          .map((p) => _applyAuthorUpdateToPost(p, applyBatch))
          .toList();
      _leaderboard = _leaderboard
          .map((e) => MapEntry(applyBatch(e.key), e.value))
          .toList();
      for (final key in _leaderboardByPeriod.keys.toList()) {
        _leaderboardByPeriod[key] = _leaderboardByPeriod[key]!
            .map((e) => MapEntry(applyBatch(e.key), e.value))
            .toList();
      }
      for (final postId in _commentsByPost.keys.toList()) {
        _commentsByPost[postId] = _commentsByPost[postId]!
            .map((c) => _applyAuthorUpdateToComment(c, applyBatch))
            .toList();
      }
      if (_notifications.isNotEmpty) {
        _notifications = _notifications.map((CommunityNotificationItem item) {
          if (item.actor == null) return item;
          final CommunityAuthor nextActor = applyBatch(item.actor!);
          return identical(nextActor, item.actor)
              ? item
              : item.copyWith(actor: nextActor);
        }).toList();
      }

      _lastAuthorProfilesSyncedAt = DateTime.now().toUtc();
      if (changed) {
        _schedulePersistCache();
        if (!_disposed) notifyListeners();
      }
      return changed;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[CommunityRepository] syncVisibleAuthorProfiles error: $e');
      }
      return false;
    } finally {
      _isSyncingAuthorProfiles = false;
    }
  }

  /// Syncs authoritative author stats (e.g. from profile overlay queries) into
  /// the cached community lists so network cards and profiles stay consistent.
  void syncAuthorFollowStats(
    String authorId, {
    int? followers,
    int? following,
    bool? isFollowing,
    int? postsCount,
  }) {
    if (authorId.isEmpty) return;
    bool changed = false;
    if (followers != null && _authorFollowersCount[authorId] != followers) {
      _authorFollowersCount[authorId] = followers;
      changed = true;
    }
    if (following != null && _authorFollowingCount[authorId] != following) {
      _authorFollowingCount[authorId] = following;
      changed = true;
    }
    if (isFollowing != null) {
      if (isFollowing) {
        if (_followedAuthorIds.add(authorId)) changed = true;
      } else {
        if (_followedAuthorIds.remove(authorId)) changed = true;
      }
    }
    if (postsCount != null) changed = true;
    if (!changed) return;
    _applyAuthorCountsToCollections(
      targetAuthorId: authorId,
      followersOverride: followers,
      followingOverride: following,
      isFollowingOverride: isFollowing,
      postsCountOverride: postsCount,
    );
    if (!_disposed) notifyListeners();
  }

  Future<List<Map<String, dynamic>>> _fetchScopedFollows(
    SupabaseClient client,
    String table,
    String followingColumn,
    String userId,
  ) async {
    final rows = <Map<String, dynamic>>[];
    const pageSize = 1000;
    while (true) {
      final page = await client
          .from(table)
          .select('follower_id, $followingColumn')
          .or('follower_id.eq.$userId,$followingColumn.eq.$userId')
          .order('follower_id')
          .order(followingColumn)
          .range(rows.length, rows.length + pageSize - 1);
      rows.addAll(page);
      if (page.length < pageSize) return rows;
    }
  }

  Future<void> fetchFromSupabase() async {
    refreshError = null;
    if (!SupabaseConfig.isConfigured) {
      if (!CustomerDataPolicy.allowDemo) {
        refreshError = 'Sign in to refresh community posts.';
      }
      return;
    }
    _isLoading = true;
    if (!_disposed) notifyListeners();
    try {
      final client = SupabaseConfig.client!;
      final targetUserId = _resolveUserId();

      final nextFollowedIds = <String>{};
      final nextFollowerIds = <String>{};
      final Map<String, int> scopedFollowersByAuthor = <String, int>{};
      final Map<String, int> scopedFollowingByAuthor = <String, int>{};
      var scopedFollowsLoaded = false;

      if (_isUuid(targetUserId)) {
        try {
          final allFollowsRes = await _fetchScopedFollows(
            client,
            'community_follows',
            'following_id',
            targetUserId,
          );
          for (final item in allFollowsRes as List) {
            final follower = item['follower_id']?.toString() ?? '';
            final following = item['following_id']?.toString() ?? '';
            if (follower == targetUserId && following.isNotEmpty) {
              nextFollowedIds.add(following);
            }
            if (following == targetUserId && follower.isNotEmpty) {
              nextFollowerIds.add(follower);
            }
            if (following.isNotEmpty) {
              scopedFollowersByAuthor[following] =
                  (scopedFollowersByAuthor[following] ?? 0) + 1;
            }
            if (follower.isNotEmpty) {
              scopedFollowingByAuthor[follower] =
                  (scopedFollowingByAuthor[follower] ?? 0) + 1;
            }
          }
          scopedFollowsLoaded = true;
        } catch (e) {
          debugPrint(
            '[CommunityRepository] Error fetching scoped community_follows: $e',
          );
          try {
            final altFollowsRes = await _fetchScopedFollows(
              client,
              'follows',
              'followee_id',
              targetUserId,
            );
            for (final item in altFollowsRes as List) {
              final follower = item['follower_id']?.toString() ?? '';
              final followee = item['followee_id']?.toString() ?? '';
              if (follower == targetUserId && followee.isNotEmpty) {
                nextFollowedIds.add(followee);
              }
              if (followee == targetUserId && follower.isNotEmpty) {
                nextFollowerIds.add(follower);
              }
              if (followee.isNotEmpty) {
                scopedFollowersByAuthor[followee] =
                    (scopedFollowersByAuthor[followee] ?? 0) + 1;
              }
              if (follower.isNotEmpty) {
                scopedFollowingByAuthor[follower] =
                    (scopedFollowingByAuthor[follower] ?? 0) + 1;
              }
            }
            scopedFollowsLoaded = true;
          } catch (_) {}
        }
      }

      if (_disposed || targetUserId != _resolveUserId()) return;
      if (scopedFollowsLoaded) {
        _followedAuthorIds
          ..clear()
          ..addAll(nextFollowedIds);
        _followerAuthorIds
          ..clear()
          ..addAll(nextFollowerIds);
        _hasLoadedFollows = true;
        _followLoadedForUserId = targetUserId;
        _authorFollowersCount[targetUserId] = nextFollowerIds.length;
        _authorFollowingCount[targetUserId] = nextFollowedIds.length;
        _applyAuthorCountsToCollections();
        if (!_disposed) notifyListeners();
      }

      final currentRefreshEpoch = _blockRefreshEpoch;
      final tempOutgoing = <String>{};
      final tempIncoming = <String>{};
      var blockFetchFailed = false;

      if (targetUserId.isNotEmpty) {
        try {
          final blockedRes = await client
              .from('blocks')
              .select('blocked_id')
              .eq('blocker_id', targetUserId);
          for (final item in blockedRes as List) {
            final id = item['blocked_id']?.toString();
            if (id != null && id.isNotEmpty && id != targetUserId) {
              tempOutgoing.add(id);
            }
          }
        } catch (e) {
          blockFetchFailed = true;
          debugPrint('[CommunityRepository] Error fetching blocked users: $e');
        }

        try {
          final blockerRes = await client
              .from('blocks')
              .select('blocker_id')
              .eq('blocked_id', targetUserId);
          for (final item in blockerRes as List) {
            final id = item['blocker_id']?.toString();
            if (id != null && id.isNotEmpty && id != targetUserId) {
              tempIncoming.add(id);
            }
          }
        } catch (e) {
          blockFetchFailed = true;
          debugPrint('[CommunityRepository] Error fetching blockers: $e');
        }
      }

      // Preserve previous block state if either query fails or if a newer mutation occurred
      if (!blockFetchFailed && currentRefreshEpoch == _blockRefreshEpoch) {
        _outgoingBlockedUserIds = tempOutgoing;
        _incomingBlockedUserIds = tempIncoming;
        _blockedUsers = {
          ..._outgoingBlockedUserIds,
          ..._incomingBlockedUserIds,
        };
      }

      final page = await _fetchPostsPage(
        client: client,
        targetUserId: targetUserId,
        offset: 0,
        limit: _postsPageSize,
        includeComments: false,
      );
      if (_disposed) return;

      _loadedPostRows = page.rawRowCount;
      _hasMorePosts = page.rawRowCount >= _postsPageSize;

      await _fetchNetworkActivity(page.posts);
      if (_disposed) return;

      _forYouPosts = page.posts;
      _hasCompletedInitialFeedFetch = true;
      _lastFeedSyncedAt = DateTime.now().toUtc();
      _feedWatermarkCreatedAt =
          _computeNewestPostCreatedAt(page.posts) ?? DateTime.now().toUtc();
      _pendingNewPostIds.clear();
      _pendingNewPostAuthorsById.clear();
      _followingPosts = page.posts
          .where(
            (p) =>
                _followedAuthorIds.contains(p.author.id) ||
                followedReactionsForPost(p.id).isNotEmpty ||
                followedRepostsForPost(p.id).isNotEmpty,
          )
          .toList();
      _signalPosts = page.posts.where((p) => p.tradeSetup != null).toList();
      if (page.comments.isNotEmpty) {
        _commentsByPost = <String, List<CommunityComment>>{
          ..._commentsByPost,
          ...page.comments,
        };
      }
      _rebuildBookmarks();

      await fetchLiveRooms();

      try {
        const profileSelectCols =
            'id, handle, display_name, avatar_url, bio, role, experience_level, '
            'trading_style, location, website, avg_hold_duration, primary_market, '
            'top_strategy, risk_mantra, verified, followers_count, following_count, '
            'win_rate, public_stats, posts_count, subscription_tier';
        final profRes = await client
            .from('profiles')
            .select(profileSelectCols)
            .order('win_rate', ascending: false, nullsFirst: false)
            .limit(40);
        final rawProfiles = (profRes as List)
            .whereType<Map<String, dynamic>>()
            .toList();
        final loadedProfileIds = rawProfiles
            .map((p) => p['id']?.toString() ?? '')
            .where((id) => id.isNotEmpty)
            .toSet();

        final missingFollowerIds = _followerAuthorIds.where(
          (id) => !loadedProfileIds.contains(id),
        );
        final missingFollowedIds = _followedAuthorIds.where(
          (id) => !loadedProfileIds.contains(id),
        );
        final missingPostAuthorIds = page.posts
            .map((p) => p.author.id)
            .where((id) => _isUuid(id) && !loadedProfileIds.contains(id));
        final missingIds = <String>{
          if (_isUuid(targetUserId) && !loadedProfileIds.contains(targetUserId))
            targetUserId,
          ...missingFollowerIds,
          ...missingFollowedIds,
          ...missingPostAuthorIds,
        }.take(60).toList();
        if (missingIds.isNotEmpty) {
          final extraProfiles = await client
              .from('profiles')
              .select(profileSelectCols)
              .inFilter('id', missingIds);
          rawProfiles.addAll(
            (extraProfiles as List).whereType<Map<String, dynamic>>(),
          );
        }

        // Seed follower/following maps from embedded post authors first, then
        // overlay trigger-maintained `profiles.followers_count`/`following_count`
        // merged with the current user's scoped follows (and exact batch counts
        // if denormalized columns appear unpopulated).
        for (final post in page.posts) {
          final a = post.author;
          if (a.id.isEmpty) continue;
          if (a.followers > 0 || !_authorFollowersCount.containsKey(a.id)) {
            _authorFollowersCount[a.id] = math.max(
              a.followers,
              _authorFollowersCount[a.id] ?? 0,
            );
          }
          if (a.following > 0 || !_authorFollowingCount.containsKey(a.id)) {
            _authorFollowingCount[a.id] = math.max(
              a.following,
              _authorFollowingCount[a.id] ?? 0,
            );
          }
        }

        final bool anyDbCountPositive = rawProfiles.any(
          (pmap) =>
              ((pmap['followers_count'] as num?)?.toInt() ?? 0) > 0 ||
              ((pmap['following_count'] as num?)?.toInt() ?? 0) > 0,
        );
        Map<String, int> graphFollowers = scopedFollowersByAuthor;
        Map<String, int> graphFollowing = scopedFollowingByAuthor;
        bool hasFullFollowCounts = false;
        if (!anyDbCountPositive && rawProfiles.isNotEmpty) {
          final batchIds = rawProfiles
              .map((p) => p['id']?.toString() ?? '')
              .where(_isUuid)
              .toSet();
          final batchCounts = await _fetchAuthorFollowCounts(client, batchIds);
          if (!_disposed && batchCounts.succeeded) {
            graphFollowers = batchCounts.followers;
            graphFollowing = batchCounts.following;
            hasFullFollowCounts = true;
          }
        }

        final List<CommunityAuthor> authors = [
          for (final pmap in rawProfiles)
            _buildAuthorFromProfile(
              pmap,
              targetUserId: targetUserId,
              graphFollowersByAuthor: graphFollowers,
              graphFollowingByAuthor: graphFollowing,
              hasFullFollowCounts: hasFullFollowCounts,
            ),
        ];

        for (final author in authors) {
          if (author.id.isEmpty) continue;
          _authorFollowersCount[author.id] = author.followers;
          _authorFollowingCount[author.id] = author.following;
        }
        _applyAuthorCountsToCollections();

        if (authors.isNotEmpty) {
          _suggestedTraders = authors;
          _leaderboard = _rankLeaderboardEntries(
            authors: authors,
            period: '1M',
          );
          _leaderboardByPeriod.clear();
          _leaderboardSyncedAt.clear();
          _leaderboardByPeriod['1M'] = _leaderboard;
        }
      } catch (e) {
        debugPrint('[CommunityRepository] Error fetching profiles: $e');
      }

      await fetchNewNotificationsFromSupabase();
      subscribeToRealtimeNotifications();
      _schedulePersistCache();

      notifyListeners();
    } catch (e) {
      refreshError = 'Could not refresh approved community posts.';
      // Preserve any stale cached posts so offline/transient failures never
      // blank out the user's timeline.
      if (!_disposed) notifyListeners();
      debugPrint('[CommunityRepository] fetchFromSupabase error: $e');
    } finally {
      _isLoading = false;
      if (!_disposed) notifyListeners();
      if (_pendingFollowRefresh && !_disposed) {
        final nextUid = _resolveUserId();
        _pendingFollowRefresh = false;
        if (_isUuid(nextUid) && _followLoadedForUserId != nextUid) {
          unawaited(fetchFromSupabase());
        }
      }
    }
  }

  Future<void> fetchLiveRooms() async {
    // Live Audio Spaces are currently disabled in production.
    _liveRooms = <LiveAudioRoom>[];
  }

  UserRole _parseUserRole(String? roleStr) => parseUserRoleStatic(roleStr);

  static UserRole parseUserRoleStatic(String? roleStr) {
    if (roleStr == null) return UserRole.customer;
    final lower = roleStr.toLowerCase();
    if (lower.contains('admin')) return UserRole.userAdmin;
    if (lower.contains('affiliate')) return UserRole.affiliate;
    return UserRole.customer;
  }

  static String? _resolveAvatarUrl(String? raw) {
    if (raw == null || raw.trim().isEmpty || !SupabaseConfig.isConfigured) {
      return raw;
    }
    final client = SupabaseConfig.client;
    if (client == null) return raw;
    return SupabaseStorageEgress.resolvePublicCdnUrl(
      client: client,
      bucket: SupabaseStorageEgress.avatars.bucketId,
      ref: raw,
    );
  }

  @visibleForTesting
  static ({int followers, int following}) resolveAuthorFollowCounts({
    required String authorId,
    required int dbFollowers,
    required int dbFollowing,
    required Map<String, int> graphFollowersByAuthor,
    required Map<String, int> graphFollowingByAuthor,
    required bool hasFullFollowCounts,
    bool isFollowingAuthor = false,
    bool isCurrentUser = false,
    int currentUserFollowerIdsCount = 0,
    int currentUserFollowingIdsCount = 0,
  }) {
    final int graphFollowers = graphFollowersByAuthor[authorId] ?? 0;
    final int graphFollowing = graphFollowingByAuthor[authorId] ?? 0;

    int followers = hasFullFollowCounts
        ? graphFollowers
        : math.max(dbFollowers, graphFollowers);
    int following = hasFullFollowCounts
        ? graphFollowing
        : math.max(dbFollowing, graphFollowing);

    if (!hasFullFollowCounts && isFollowingAuthor && followers == 0) {
      followers = 1;
    }

    if (isCurrentUser) {
      followers = math.max(followers, currentUserFollowerIdsCount);
      following = math.max(following, currentUserFollowingIdsCount);
    }

    return (followers: followers, following: following);
  }

  CommunityAuthor _buildAuthorFromProfile(
    Map<String, dynamic> pmap, {
    required String targetUserId,
    required Map<String, int> graphFollowersByAuthor,
    required Map<String, int> graphFollowingByAuthor,
    required bool hasFullFollowCounts,
  }) {
    final pId = pmap['id']?.toString() ?? '';
    final bool statsPublic = pmap['public_stats'] as bool? ?? true;
    if (!statsPublic) {
      _privateStatsAuthorIds.add(pId);
    } else {
      _privateStatsAuthorIds.remove(pId);
    }
    final bool isCurrUser = pId.isNotEmpty && pId == targetUserId;
    final bool isFollowingThisAuthor = _followedAuthorIds.contains(pId);
    final counts = resolveAuthorFollowCounts(
      authorId: pId,
      dbFollowers: (pmap['followers_count'] as num?)?.toInt() ?? 0,
      dbFollowing: (pmap['following_count'] as num?)?.toInt() ?? 0,
      graphFollowersByAuthor: graphFollowersByAuthor,
      graphFollowingByAuthor: graphFollowingByAuthor,
      hasFullFollowCounts: hasFullFollowCounts,
      isFollowingAuthor: isFollowingThisAuthor,
      isCurrentUser: isCurrUser,
      currentUserFollowerIdsCount: _followerAuthorIds.length,
      currentUserFollowingIdsCount: _followedAuthorIds.length,
    );
    return mapProfileToCommunityAuthor(
      authorId: pId,
      authorProfile: pmap,
      isFollowing: isFollowingThisAuthor,
      followersOverride: counts.followers,
      followingOverride: counts.following,
    );
  }

  static CommunityAuthor mapProfileToCommunityAuthor({
    required String authorId,
    required Map<String, dynamic>? authorProfile,
    bool isFollowing = false,
    int? followersOverride,
    int? followingOverride,
  }) {
    final rawSubTier =
        (authorProfile?['subscription_tier'] as String?)?.toLowerCase().trim();
    final bool dbVerified = authorProfile?['verified'] as bool? ?? false;
    final subTier = (rawSubTier == null || rawSubTier.isEmpty)
        ? (dbVerified ? 'basic' : 'free')
        : rawSubTier;
    final appTier = switch (subTier) {
      'enterprise' || 'pro' => AppTier.enterprise,
      'premium' || 'basic' || 'starter' => AppTier.premium,
      _ => AppTier.free,
    };

    final bool statsPublic = authorProfile?['public_stats'] as bool? ?? true;
    final rawHandle =
        (authorProfile?['handle'] ?? authorProfile?['username']) as String? ??
        'trader';
    final cleanHandle = rawHandle.replaceFirst(RegExp(r'^@+'), '').trim();
    final effectiveHandle = cleanHandle.isEmpty ? 'trader' : cleanHandle;

    return CommunityAuthor(
      id: authorId,
      handle: effectiveHandle,
      displayName:
          authorProfile?['display_name'] as String? ??
          (authorProfile == null ? 'Trader' : effectiveHandle),
      userRole: parseUserRoleStatic(authorProfile?['role'] as String?),
      avatarUrl: _resolveAvatarUrl(authorProfile?['avatar_url'] as String?),
      bio: authorProfile?['bio'] as String?,
      verified: authorProfile?['verified'] as bool? ?? false,
      subscriptionTier: subTier,
      tier: appTier,
      subscriptionExpiresAt: authorProfile?['subscription_expires_at'] != null
          ? DateTime.tryParse(
              authorProfile!['subscription_expires_at'].toString(),
            )
          : null,
      badgeRevokedAt: authorProfile?['badge_revoked_at'] != null
          ? DateTime.tryParse(authorProfile!['badge_revoked_at'].toString())
          : null,
      subscriptionStatus: authorProfile?['subscription_status']?.toString(),
      isFollowing: isFollowing,
      followers:
          followersOverride ??
          (authorProfile?['followers_count'] as num?)?.toInt() ??
          0,
      following:
          followingOverride ??
          (authorProfile?['following_count'] as num?)?.toInt() ??
          0,
      winRate: statsPublic
          ? (authorProfile?['win_rate'] as num?)?.toDouble()
          : null,
      tradingStyle:
          (authorProfile?['top_strategy'] ?? authorProfile?['trading_style'])
              as String?,
      primaryMarket: authorProfile?['primary_market'] as String?,
      avgHoldDuration: authorProfile?['avg_hold_duration'] as String?,
      riskMantra: authorProfile?['risk_mantra'] as String?,
      location: authorProfile?['location'] as String?,
      website: authorProfile?['website'] as String?,
      postsCount: (authorProfile?['posts_count'] as num?)?.toInt() ?? 0,
    );
  }

  bool _disposed = false;
  Future<void>? _marketLoad;
  String? marketDataError;
  MarketSnapshot? marketSnapshot;
  Future<void> loadMarketData({AssetMarketRepository? source}) {
    final Future<void>? activeLoad = _marketLoad;
    if (activeLoad != null) return activeLoad;

    final Future<void> nextLoad = _loadMarketData(
      source ?? AssetMarketRepository.shared,
    );
    _marketLoad = nextLoad;
    return nextLoad.whenComplete(() {
      if (identical(_marketLoad, nextLoad)) {
        _marketLoad = null;
      }
    });
  }

  Future<void> _loadMarketData(AssetMarketRepository source) async {
    marketDataError = null;
    try {
      final snapshot = await source.communityPreview();
      if (_disposed) return;
      marketSnapshot = snapshot;
      final Set<String> seenArticleIds = <String>{};
      _news =
          snapshot.articles
              .map(
                (MarketArticle article) => CommunityNewsItem(
                  id: article.link.isEmpty ? article.title : article.link,
                  headline: article.title.trim(),
                  source: article.publisher.trim().isEmpty
                      ? 'Market wire'
                      : article.publisher.trim(),
                  publishedAt: article.publishedAt ?? DateTime(1970),
                  summary: article.summary.trim(),
                  articleUrl: article.link,
                  thumbnail: article.thumbnailUrl,
                  relatedTickers: article.tickers,
                ),
              )
              .where(
                (CommunityNewsItem item) =>
                    item.headline.isNotEmpty && seenArticleIds.add(item.id),
              )
              .toList()
            ..sort(
              (CommunityNewsItem a, CommunityNewsItem b) =>
                  b.publishedAt.compareTo(a.publishedAt),
            );
      _trending = _buildLiveMarketTrends(snapshot, _news);
      _schedulePersistCache();
      notifyListeners();
    } catch (_) {
      if (!_disposed) {
        marketDataError = 'Market assets unavailable';
        notifyListeners();
      }
    }
  }

  List<CommunityTrendItem> _buildLiveMarketTrends(
    MarketSnapshot snapshot,
    List<CommunityNewsItem> latestNews,
  ) {
    final Map<String, int> mentionsByTicker = <String, int>{};
    for (final CommunityNewsItem item in latestNews.take(25)) {
      for (final String rawTicker in item.relatedTickers) {
        final String ticker = rawTicker.trim().toUpperCase();
        if (ticker.isEmpty) continue;
        mentionsByTicker.update(
          ticker,
          (int count) => count + 1,
          ifAbsent: () => 1,
        );
      }
    }

    final Map<String, MarketInstrument> instrumentsBySymbol =
        <String, MarketInstrument>{
          for (final MarketInstrument instrument in snapshot.instruments)
            instrument.symbol.toUpperCase(): instrument,
        };
    final List<MapEntry<String, int>> rankedMentions =
        mentionsByTicker.entries.toList()
          ..sort((MapEntry<String, int> a, MapEntry<String, int> b) {
            final int countOrder = b.value.compareTo(a.value);
            if (countOrder != 0) return countOrder;
            final double aMove =
                instrumentsBySymbol[a.key]?.changePercent.abs() ?? 0;
            final double bMove =
                instrumentsBySymbol[b.key]?.changePercent.abs() ?? 0;
            return bMove.compareTo(aMove);
          });

    final List<CommunityTrendItem> trends = <CommunityTrendItem>[
      for (final MapEntry<String, int> entry in rankedMentions.take(5))
        CommunityTrendItem(
          id: 'market-trend-${entry.key}',
          topic: '\$${entry.key}',
          category:
              'Market wire · ${entry.value} ${entry.value == 1 ? 'story' : 'stories'}',
          postCount: instrumentsBySymbol[entry.key] == null
              ? null
              : AppTokens.signedPercent(
                  instrumentsBySymbol[entry.key]!.changePercent,
                ),
        ),
    ];
    if (trends.length >= 4) return trends;

    final Set<String> usedSymbols = <String>{
      for (final CommunityTrendItem trend in trends)
        trend.topic.replaceFirst(r'$', ''),
    };
    final List<MarketInstrument> biggestMoves =
        <MarketInstrument>[...snapshot.instruments]..sort(
          (MarketInstrument a, MarketInstrument b) =>
              b.changePercent.abs().compareTo(a.changePercent.abs()),
        );
    for (final MarketInstrument instrument in biggestMoves) {
      final String symbol = instrument.symbol.toUpperCase();
      if (!usedSymbols.add(symbol)) continue;
      trends.add(
        CommunityTrendItem(
          id: 'market-move-$symbol',
          topic: '\$$symbol',
          category: 'Largest market moves',
          postCount: AppTokens.signedPercent(instrument.changePercent),
        ),
      );
      if (trends.length == 5) break;
    }
    return trends;
  }

  Future<void> loadMorePosts() async {
    if (!SupabaseConfig.isConfigured ||
        _disposed ||
        _isLoading ||
        _isLoadingMore ||
        !_hasMorePosts) {
      return;
    }
    _isLoadingMore = true;
    notifyListeners();
    try {
      final client = SupabaseConfig.client!;
      final targetUserId = _resolveUserId();
      final page = await _fetchPostsPage(
        client: client,
        targetUserId: targetUserId,
        offset: _loadedPostRows,
        limit: _postsPageSize,
        includeComments: false,
      );
      if (_disposed) return;

      _loadedPostRows += page.rawRowCount;
      _hasMorePosts = page.rawRowCount >= _postsPageSize;

      if (page.posts.isNotEmpty) {
        final existingIds = _forYouPosts.map((p) => p.id).toSet();
        final nextPosts = page.posts
            .where((p) => !existingIds.contains(p.id))
            .toList();
        if (nextPosts.isNotEmpty) {
          _forYouPosts = [..._forYouPosts, ...nextPosts];
          _applyAuthorCountsToCollections();
          await _fetchNetworkActivity(nextPosts, merge: true);
          if (_disposed) return;
          _followingPosts = _forYouPosts
              .where(
                (p) =>
                    _followedAuthorIds.contains(p.author.id) ||
                    followedReactionsForPost(p.id).isNotEmpty ||
                    followedRepostsForPost(p.id).isNotEmpty,
              )
              .toList();
          _signalPosts = _forYouPosts
              .where((p) => p.tradeSetup != null)
              .toList();
          _rebuildBookmarks();
          _schedulePersistCache();
        }
      }
      if (page.comments.isNotEmpty) {
        _commentsByPost = {..._commentsByPost, ...page.comments};
      }
    } catch (e) {
      debugPrint('[CommunityRepository] Error loading more posts: $e');
    } finally {
      _isLoadingMore = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Loads the complete profile feed for one author instead of relying on the
  /// first page of the global community timeline. Public viewers receive only
  /// approved public posts; the owner receives their private and pending posts
  /// as well.
  Future<void> fetchPostsForAuthor(String authorId) {
    final cleanAuthorId = authorId.trim();
    if (cleanAuthorId.isEmpty ||
        !SupabaseConfig.isConfigured ||
        !_isUuid(cleanAuthorId)) {
      return Future<void>.value();
    }
    final existing = _authorPostLoads[cleanAuthorId];
    if (existing != null) return existing;
    final load = _fetchPostsForAuthor(cleanAuthorId);
    _authorPostLoads[cleanAuthorId] = load;
    return load.whenComplete(() => _authorPostLoads.remove(cleanAuthorId));
  }

  bool hasLoadedPostsForAuthor(String authorId) =>
      _loadedAuthorPostIds.contains(authorId.trim());

  Future<void> _fetchPostsForAuthor(String authorId) async {
    final client = SupabaseConfig.client;
    if (client == null) return;
    final targetUserId = _resolveUserId();
    const pageSize = 100;
    var offset = 0;
    final loadedPosts = <CommunityPost>[];
    final loadedComments = <String, List<CommunityComment>>{};

    while (true) {
      final page = await _fetchPostsPage(
        client: client,
        targetUserId: targetUserId,
        offset: offset,
        limit: pageSize,
        authorId: authorId,
      );
      loadedPosts.addAll(page.posts);
      loadedComments.addAll(page.comments);
      if (page.rawRowCount < pageSize) break;
      offset += pageSize;
    }
    if (_disposed || targetUserId != _resolveUserId()) return;

    _forYouPosts = <CommunityPost>[
      ..._forYouPosts.where((post) => post.author.id != authorId),
      ...loadedPosts,
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    _commentsByPost = <String, List<CommunityComment>>{
      ..._commentsByPost,
      ...loadedComments,
    };
    if (loadedPosts.isNotEmpty) {
      final CommunityAuthor freshAuthor = loadedPosts.first.author;
      final String? freshAvatar = freshAuthor.avatarUrl?.trim();
      if (freshAvatar != null && freshAvatar.isNotEmpty) {
        _authorAvatarOverrides[authorId] = freshAvatar;
      }
      _applyAuthorCountsToCollections(
        targetAuthorId: authorId,
        avatarUrlOverride: (freshAvatar != null && freshAvatar.isNotEmpty)
            ? freshAvatar
            : null,
        displayNameOverride: freshAuthor.displayName.isNotEmpty
            ? freshAuthor.displayName
            : null,
        handleOverride: freshAuthor.handle.isNotEmpty
            ? freshAuthor.handle
            : null,
        verifiedOverride: freshAuthor.rawVerified,
        subscriptionTierOverride: freshAuthor.subscriptionTier,
        tierOverride: freshAuthor.tier,
      );
    }
    _followingPosts = _forYouPosts
        .where(
          (post) =>
              _followedAuthorIds.contains(post.author.id) ||
              followedReactionsForPost(post.id).isNotEmpty ||
              followedRepostsForPost(post.id).isNotEmpty,
        )
        .toList();
    _signalPosts = _forYouPosts
        .where((post) => post.tradeSetup != null)
        .toList();
    _loadedAuthorPostIds.add(authorId);
    _rebuildBookmarks();
    _schedulePersistCache();
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    CommunityRepositoryScope.unregister(this);
    _newPostsWatchers = 0;
    _newPostsPollTimer?.cancel();
    _newPostsPollTimer = null;
    _countersPollTimer?.cancel();
    _countersPollTimer = null;
    _counterSyncTimer?.cancel();
    _counterSyncTimer = null;
    _pendingCounterSyncIds.clear();
    _realtimeDebounceTimer?.cancel();
    _postContentSyncTimer?.cancel();
    _postContentSyncTimer = null;
    _persistCacheScheduled = false;
    _viewFlushTimer?.cancel();
    _viewFlushTimer = null;
    if (_pendingViewFlushIds.isNotEmpty) {
      unawaited(_flushPendingViews());
    }
    if (_visibilityListenerAttached) {
      _visibilityListenerAttached = false;
      AppVisibility.instance.removeListener(_onVisibilityChanged);
    }
    final realtime = _realtimeChannel;
    final follows = _followsChannel;
    final notifications = _notificationsChannel;
    final comments = _activeCommentsChannel;
    _realtimeChannel = null;
    _followsChannel = null;
    _notificationsChannel = null;
    _activeCommentsChannel = null;
    _activeCommentsPostId = null;
    if (SupabaseConfig.isConfigured) {
      final client = SupabaseConfig.client;
      if (client != null) {
        if (realtime != null) {
          unawaited(client.removeChannel(realtime).catchError((_) => ''));
        }
        if (follows != null) {
          unawaited(client.removeChannel(follows).catchError((_) => ''));
        }
        if (notifications != null) {
          unawaited(client.removeChannel(notifications).catchError((_) => ''));
        }
        if (comments != null) {
          unawaited(client.removeChannel(comments).catchError((_) => ''));
        }
      }
    }
    super.dispose();
  }

  // -------------------------------------------------------------------------
  // Seed Authors
  // -------------------------------------------------------------------------

  late final CommunityAuthor _alexVance;
  late final CommunityAuthor _marcoSilva;
  late final CommunityAuthor _elenaRostova;
  late final CommunityAuthor _priyaSharma;
  late final CommunityAuthor _alphajournalWire;
  late final CommunityAuthor _arisThorne;
  late final CommunityAuthor _rajeshPatel;
  late final CommunityAuthor _sarahWong;

  // -------------------------------------------------------------------------
  // State
  // -------------------------------------------------------------------------

  List<CommunityPost> _forYouPosts = <CommunityPost>[];
  List<CommunityPost> _followingPosts = <CommunityPost>[];
  List<CommunityPost> _signalPosts = <CommunityPost>[];
  List<CommunityPost> _bookmarkedPosts = <CommunityPost>[];
  Map<String, List<CommunityComment>> _commentsByPost =
      <String, List<CommunityComment>>{};
  List<CommunityAuthor> _suggestedTraders = <CommunityAuthor>[];
  List<MapEntry<CommunityAuthor, double>> _leaderboard =
      <MapEntry<CommunityAuthor, double>>[];
  final Map<String, List<MapEntry<CommunityAuthor, double>>>
  _leaderboardByPeriod = <String, List<MapEntry<CommunityAuthor, double>>>{};
  final Map<String, DateTime> _leaderboardSyncedAt = <String, DateTime>{};
  static const Duration _leaderboardCacheTtl = Duration(minutes: 5);
  static const String _notificationSelectColumns =
      'id, actor_id, type, category, title, body, data, read, read_at, created_at';
  static const String _notificationSelectColumnsV2 =
      'id, actor_id, type, category, title, body, data, read, read_at, created_at, target_kind, target_id, deep_link, group_key, actor_count, secondary_actor_ids, image_url, priority, archived_at';
  bool _notificationsHasMore = true;
  bool _loadingMoreNotifications = false;
  final Map<String, TraderNotifyPreference> _traderNotifyPrefs =
      <String, TraderNotifyPreference>{};

  bool get hasMoreNotifications => _notificationsHasMore;
  bool get loadingMoreNotifications => _loadingMoreNotifications;
  final Set<String> _privateStatsAuthorIds = <String>{};
  List<CommunityNewsItem> _news = <CommunityNewsItem>[];
  List<CommunityTrendItem> _trending = <CommunityTrendItem>[];
  List<CommunityNotificationItem> _notifications =
      <CommunityNotificationItem>[];
  RealtimeChannel? _notificationsChannel;
  String? _notificationsSubscribedUserId;
  ValueChanged<CommunityNotificationItem>? onLiveNotificationReceived;
  bool _pushNotificationsPromptVisible = true;
  List<AppWritingPostAttachment> _attachableRecords =
      <AppWritingPostAttachment>[];

  final Set<String> _mutedUsers = <String>{};
  final Set<String> _dismissedSuggestedTraderIds = <String>{};
  Set<String> _outgoingBlockedUserIds = <String>{};
  Set<String> _incomingBlockedUserIds = <String>{};
  Set<String> _blockedUsers = <String>{};
  int _blockRefreshEpoch = 0;
  final Set<String> _followedAuthorIds = <String>{};
  final Set<String> _followerAuthorIds = <String>{};
  final Map<String, int> _authorFollowersCount = <String, int>{};
  final Map<String, int> _authorFollowingCount = <String, int>{};
  final List<String> _customFeedTabs = <String>['Crypto', 'Options'];
  List<CommunityConversation> _conversations = <CommunityConversation>[];
  final Map<String, List<CommunityChatMessage>> _messagesByConversation =
      <String, List<CommunityChatMessage>>{};
  final Map<String, CommunityPostInsights> _insightsByPost =
      <String, CommunityPostInsights>{};
  final Map<String, int> _detailExpandsByPost = <String, int>{};
  final Map<String, int> _profileVisitsByPost = <String, int>{};
  final Map<String, int> _linkClicksByPost = <String, int>{};
  final Map<String, int> _sharesByPost = <String, int>{};
  final Set<String> _viewedPostIds = <String>{};
  List<LiveAudioRoom> _liveRooms = <LiveAudioRoom>[];
  String? _tunedRoomId;
  bool _isAudioMuted = true;
  bool _isHandRaised = false;

  // -------------------------------------------------------------------------
  // Accessors
  // -------------------------------------------------------------------------

  List<CommunityPost> get forYouPosts => _forYouPosts
      .where(
        (p) =>
            p.isPublic &&
            (!p.isPendingApproval || p.author.id == currentAuthor.id) &&
            (p.scheduledFor == null ||
                !p.scheduledFor!.isAfter(DateTime.now())) &&
            !_mutedUsers.contains(p.author.id) &&
            !_blockedUsers.contains(p.author.id),
      )
      .toList();
  List<CommunityPost> get followingPosts => _followingPosts
      .where(
        (p) =>
            p.isPublic &&
            (!p.isPendingApproval || p.author.id == currentAuthor.id) &&
            (p.scheduledFor == null ||
                !p.scheduledFor!.isAfter(DateTime.now())) &&
            !_mutedUsers.contains(p.author.id) &&
            !_blockedUsers.contains(p.author.id),
      )
      .toList();
  List<CommunityPost> get signalPosts => _signalPosts
      .where(
        (p) =>
            p.isPublic &&
            (!p.isPendingApproval || p.author.id == currentAuthor.id) &&
            (p.scheduledFor == null ||
                !p.scheduledFor!.isAfter(DateTime.now())) &&
            !_mutedUsers.contains(p.author.id) &&
            !_blockedUsers.contains(p.author.id),
      )
      .toList();
  List<CommunityPost> get bookmarkedPosts => _bookmarkedPosts
      .where((post) => post.isPublic || post.author.id == currentAuthor.id)
      .toList();
  List<CommunityAuthor> get suggestedTraders =>
      _suggestedTraders.where((a) => !_blockedUsers.contains(a.id)).toList();

  /// Suggested traders eligible for the inline feed discovery carousel
  /// (excludes current user, muted/blocked accounts, and dismissed cards).
  List<CommunityAuthor> get feedSuggestedTraders {
    final String selfId = currentAuthor.id;
    return _suggestedTraders
        .where(
          (CommunityAuthor a) =>
              a.id.isNotEmpty &&
              a.id != selfId &&
              !_blockedUsers.contains(a.id) &&
              !_mutedUsers.contains(a.id) &&
              !_dismissedSuggestedTraderIds.contains(a.id),
        )
        .toList(growable: false);
  }

  bool isSuggestedTraderDismissed(String traderId) =>
      _dismissedSuggestedTraderIds.contains(traderId);

  void dismissSuggestedTrader(String traderId) {
    final String cleanId = traderId.trim();
    if (cleanId.isEmpty) return;
    if (_dismissedSuggestedTraderIds.add(cleanId)) {
      notifyListeners();
    }
  }
  List<MapEntry<CommunityAuthor, double>> get leaderboard =>
      leaderboardForPeriod('1M');

  DateTime? _leaderboardCutoff(String period, DateTime now) =>
      switch (period.toUpperCase()) {
        '1W' => now.subtract(const Duration(days: 7)),
        '1M' => now.subtract(const Duration(days: 30)),
        '3M' => now.subtract(const Duration(days: 90)),
        _ => null,
      };

  List<MapEntry<CommunityAuthor, double>> _rankLeaderboardEntries({
    required List<CommunityAuthor> authors,
    required String period,
    Map<String, ({int wins, int total})>? tradeStatsByAuthor,
    Map<String, int>? recentPostCountByAuthor,
  }) {
    final normPeriod = period.toUpperCase();
    final currentUid = currentAuthor.id;
    final bool currentStatsPublic =
        SupabaseAuthBackendService.instance.currentUserProfile?.publicStats ??
        true;

    final Map<String, CommunityAuthor> unique = <String, CommunityAuthor>{};
    for (final a in authors) {
      if (a.id.isEmpty) continue;
      if (_blockedUsers.contains(a.id)) continue;
      if (_privateStatsAuthorIds.contains(a.id)) continue;
      if (a.id == currentUid && !currentStatsPublic) continue;
      unique.putIfAbsent(a.id, () => a);
    }

    final rows =
        <({CommunityAuthor author, double score, int trades, int posts})>[];
    for (final author in unique.values) {
      final tStats = tradeStatsByAuthor?[author.id];
      final int trades = tStats?.total ?? 0;
      final int posts = recentPostCountByAuthor?[author.id] ?? 0;
      double? score;
      if (tStats != null && tStats.total > 0) {
        score = (tStats.wins / tStats.total) * 100.0;
      } else if (author.winRate != null && author.winRate! > 0) {
        score = author.winRate!;
      }

      if (score == null) continue;
      rows.add((
        author: author.copyWith(
          isFollowing: _followedAuthorIds.contains(author.id),
          winRate: score,
        ),
        score: double.parse(score.toStringAsFixed(1)),
        trades: trades,
        posts: posts,
      ));
    }

    rows.sort((a, b) {
      final cmpScore = b.score.compareTo(a.score);
      if (cmpScore != 0) return cmpScore;
      final cmpTrades = b.trades.compareTo(a.trades);
      if (cmpTrades != 0) return cmpTrades;
      final cmpPosts = b.posts.compareTo(a.posts);
      if (cmpPosts != 0) return cmpPosts;
      final cmpFollowers = b.author.followers.compareTo(a.author.followers);
      if (cmpFollowers != 0) return cmpFollowers;
      return b.author.postsCount.compareTo(a.author.postsCount);
    });

    // If Supabase profiles have no recorded win_rate or public trades yet,
    // still surface active non-private community authors ranked by setups & followers.
    if (rows.isEmpty && unique.isNotEmpty) {
      final cutoff = _leaderboardCutoff(normPeriod, DateTime.now());
      final fallbackRows =
          unique.values.map((author) {
            final periodPosts = _forYouPosts
                .where(
                  (p) =>
                      p.author.id == author.id &&
                      (cutoff == null || !p.createdAt.isBefore(cutoff)),
                )
                .length;
            return (
              author: author.copyWith(
                isFollowing: _followedAuthorIds.contains(author.id),
              ),
              score: author.winRate ?? 0.0,
              periodPosts: periodPosts,
            );
          }).toList()..sort((a, b) {
            final cmpVal = b.score.compareTo(a.score);
            if (cmpVal != 0) return cmpVal;
            final cmpPeriod = b.periodPosts.compareTo(a.periodPosts);
            if (cmpPeriod != 0) return cmpPeriod;
            final cmpPosts = b.author.postsCount.compareTo(a.author.postsCount);
            if (cmpPosts != 0) return cmpPosts;
            return b.author.followers.compareTo(a.author.followers);
          });
      return [for (final r in fallbackRows) MapEntry(r.author, r.score)];
    }

    return [for (final r in rows) MapEntry(r.author, r.score)];
  }

  List<MapEntry<CommunityAuthor, double>> leaderboardForPeriod(String period) {
    final norm = period.toUpperCase();
    final cached = _leaderboardByPeriod[norm];
    if (cached != null && cached.isNotEmpty) {
      return cached
          .where(
            (e) =>
                !_blockedUsers.contains(e.key.id) &&
                !_privateStatsAuthorIds.contains(e.key.id),
          )
          .map(
            (e) => MapEntry(
              e.key.copyWith(
                isFollowing: _followedAuthorIds.contains(e.key.id),
              ),
              e.value,
            ),
          )
          .toList();
    }

    final base = _leaderboard
        .where(
          (e) =>
              !_blockedUsers.contains(e.key.id) &&
              !_privateStatsAuthorIds.contains(e.key.id),
        )
        .toList();
    final seenBaseIds = base.map((e) => e.key.id).toSet();
    final extraFromPosts = _forYouPosts
        .where(
          (p) =>
              p.author.id.isNotEmpty &&
              !seenBaseIds.contains(p.author.id) &&
              !_blockedUsers.contains(p.author.id) &&
              !_privateStatsAuthorIds.contains(p.author.id) &&
              p.author.winRate != null &&
              p.author.winRate! > 0,
        )
        .map((p) {
          seenBaseIds.add(p.author.id);
          return MapEntry<CommunityAuthor, double>(p.author, p.author.winRate!);
        });
    final combinedBase = <MapEntry<CommunityAuthor, double>>[
      ...base,
      ...extraFromPosts,
    ];

    if (combinedBase.isEmpty) {
      final candidateAuthors = <CommunityAuthor>[
        ..._suggestedTraders,
        ..._forYouPosts.map((p) => p.author),
      ];
      return _rankLeaderboardEntries(authors: candidateAuthors, period: norm);
    }

    if (!SupabaseConfig.isConfigured && norm != '1M') {
      final adjusted = combinedBase.asMap().entries.map((entry) {
        final idx = entry.key;
        final author = entry.value.key;
        final raw = entry.value.value;
        final delta = switch (norm) {
          '1W' => ((idx % 3 == 0 ? 4.2 : (idx % 2 == 0 ? -2.8 : 1.7))),
          '3M' => ((idx % 2 == 0 ? -1.4 : 2.9)),
          'ALL' => ((idx == 0 ? -3.1 : (idx % 2 == 1 ? 3.5 : 0.8))),
          _ => 0.0,
        };
        final next = (raw + delta).clamp(1.0, 99.0);
        return MapEntry(
          author.copyWith(isFollowing: _followedAuthorIds.contains(author.id)),
          double.parse(next.toStringAsFixed(1)),
        );
      }).toList()..sort((a, b) => b.value.compareTo(a.value));
      return adjusted;
    }

    final sorted =
        combinedBase
            .map(
              (e) => MapEntry(
                e.key.copyWith(
                  isFollowing: _followedAuthorIds.contains(e.key.id),
                ),
                e.value,
              ),
            )
            .toList()
          ..sort((a, b) {
            final cmp = b.value.compareTo(a.value);
            if (cmp != 0) return cmp;
            return b.key.followers.compareTo(a.key.followers);
          });
    return sorted;
  }

  Future<List<MapEntry<CommunityAuthor, double>>> fetchLeaderboard({
    String period = '1M',
    bool force = false,
  }) async {
    final norm = period.toUpperCase();
    if (!SupabaseConfig.isConfigured) {
      final local = leaderboardForPeriod(norm);
      _leaderboardByPeriod[norm] = local;
      notifyListeners();
      return local;
    }
    final client = SupabaseConfig.client;
    if (client == null) return leaderboardForPeriod(norm);

    final now = DateTime.now().toUtc();
    final cachedLeaderboard = _leaderboardByPeriod[norm];
    final syncedAt = _leaderboardSyncedAt[norm];
    if (!force &&
        cachedLeaderboard != null &&
        cachedLeaderboard.isNotEmpty &&
        syncedAt != null &&
        now.difference(syncedAt) < _leaderboardCacheTtl) {
      return cachedLeaderboard;
    }
    final cutoff = _leaderboardCutoff(norm, now);
    final currentUid = currentAuthor.id;

    try {
      final profFuture = client
          .from('profiles')
          .select(
            'id, handle, display_name, avatar_url, bio, role, experience_level, trading_style, location, website, avg_hold_duration, primary_market, top_strategy, risk_mantra, verified, followers_count, following_count, win_rate, public_stats, posts_count, subscription_tier',
          )
          .order('win_rate', ascending: false, nullsFirst: false)
          .limit(60);

      final Map<String, ({int wins, int total})> tradeStats =
          <String, ({int wins, int total})>{};
      Future<void> loadTradeStats() async {
        try {
          var query = client
              .from('journal_entries')
              .select('user_id, outcome, pnl, exit_price, opened_at, closed_at')
              .eq('is_public', true);
          if (cutoff != null) {
            query = query.gte('opened_at', cutoff.toIso8601String());
          }
          final List<Map<String, dynamic>> tradeRows = await query.limit(500);
          for (final r in tradeRows) {
            final uid = r['user_id']?.toString() ?? '';
            if (uid.isEmpty || _privateStatsAuthorIds.contains(uid)) continue;
            final outcome = r['outcome']?.toString().toLowerCase() ?? '';
            final exitPrice = r['exit_price'];
            if (outcome == 'open' || (outcome.isEmpty && exitPrice == null)) {
              continue;
            }
            final pnl = (r['pnl'] as num?)?.toDouble() ?? 0.0;
            final bool isWin = outcome == 'win' || (outcome.isEmpty && pnl > 0);
            final prev = tradeStats[uid] ?? (wins: 0, total: 0);
            tradeStats[uid] = (
              wins: prev.wins + (isWin ? 1 : 0),
              total: prev.total + 1,
            );
          }
        } catch (e) {
          debugPrint(
            '[CommunityRepository] leaderboard trade stats skipped: $e',
          );
        }
      }

      final profAndStats = await Future.wait([profFuture, loadTradeStats()]);
      if (_disposed) return leaderboardForPeriod(norm);

      final rawProfiles = (profAndStats[0] as List)
          .whereType<Map<String, dynamic>>()
          .toList();
      final publicProfileMaps = <Map<String, dynamic>>[];
      for (final pmap in rawProfiles) {
        final pId = pmap['id']?.toString() ?? '';
        if (pId.isEmpty) continue;
        final statsPublic = pmap['public_stats'] as bool? ?? true;
        if (!statsPublic) {
          _privateStatsAuthorIds.add(pId);
          continue;
        }
        _privateStatsAuthorIds.remove(pId);
        publicProfileMaps.add(pmap);
      }

      // Use trigger-maintained followers_count / following_count directly from
      // profiles instead of paginating the entire community_follows graph.
      final authors = <CommunityAuthor>[
        for (final pmap in publicProfileMaps)
          _buildAuthorFromProfile(
            pmap,
            targetUserId: currentUid,
            graphFollowersByAuthor: const <String, int>{},
            graphFollowingByAuthor: const <String, int>{},
            hasFullFollowCounts: false,
          ),
      ];

      final Map<String, int> recentPosts = <String, int>{};
      for (final p in _forYouPosts) {
        if (cutoff == null || !p.createdAt.isBefore(cutoff)) {
          recentPosts[p.author.id] = (recentPosts[p.author.id] ?? 0) + 1;
        }
      }

      // If no live profiles have wins/trades yet, preserve any explicitly set
      // current user's public_stats preference visibility.
      if (currentUid.isNotEmpty) {
        final bool currPublic =
            SupabaseAuthBackendService
                .instance
                .currentUserProfile
                ?.publicStats ??
            true;
        if (!currPublic) {
          _privateStatsAuthorIds.add(currentUid);
        } else {
          _privateStatsAuthorIds.remove(currentUid);
        }
      }

      final mergedAuthors = authors.isNotEmpty ? authors : _suggestedTraders;
      final ranked = _rankLeaderboardEntries(
        authors: mergedAuthors,
        period: norm,
        tradeStatsByAuthor: tradeStats,
        recentPostCountByAuthor: recentPosts,
      );
      _leaderboardByPeriod[norm] = ranked;
      _leaderboardSyncedAt[norm] = now;
      if (norm == '1M' || _leaderboard.isEmpty) {
        _leaderboard = ranked;
      }
      if (!_disposed) notifyListeners();
      return ranked;
    } catch (e) {
      debugPrint('[CommunityRepository] fetchLeaderboard error: $e');
      return leaderboardForPeriod(norm);
    }
  }

  List<CommunityNewsItem> get news => _news;
  Map<String, List<CommunityNewsItem>> get newsByCategory {
    final snapshot = marketSnapshot;
    if (snapshot == null) {
      final groups = <String, List<CommunityNewsItem>>{};
      for (final item in _news) {
        (groups[item.category] ??= []).add(item);
      }
      return groups;
    }
    final byId = {for (final item in _news) item.id: item};
    final groups = <String, List<CommunityNewsItem>>{
      for (final topic in snapshot.topics.entries)
        topic.key: topic.value
            .map((a) => byId[a.link.isEmpty ? a.title : a.link])
            .whereType<CommunityNewsItem>()
            .toList(),
    };
    final categorized = groups.values
        .expand((items) => items)
        .map((item) => item.id)
        .toSet();
    final remaining = _news
        .where((item) => !categorized.contains(item.id))
        .toList();
    if (remaining.isNotEmpty) groups['other_market_news'] = remaining;
    return groups;
  }

  List<CommunityTrendItem> get trending => _trending;
  List<CommunityNotificationItem> get notifications =>
      _notifications.where((n) => !n.isArchived).toList(growable: false);
  bool get pushNotificationsPromptVisible => _pushNotificationsPromptVisible;
  int get unreadNotifications =>
      _notifications.where((n) => !n.read && !n.isArchived).length;

  Set<String> get mutedUsers => _mutedUsers;
  Set<String> get blockedUsers => _blockedUsers;
  Set<String> get followedAuthorIds => Set.unmodifiable(_followedAuthorIds);
  Set<String> get followerAuthorIds => Set.unmodifiable(_followerAuthorIds);
  List<CommunityPost> get feedPosts => forYouPosts;
  List<CommunityAuthor> get topTraders => suggestedTraders;

  bool isFollowing(String authorId) =>
      _followedAuthorIds.contains(authorId) ||
      _suggestedTraders.any((a) => a.id == authorId && a.isFollowing);

  int get followingCount {
    if (_hasLoadedFollows) {
      return _followedAuthorIds.length;
    }
    final cached = _authorFollowingCount[currentAuthor.id];
    if (cached != null) return cached;
    final direct = _followedAuthorIds.length;
    final suggested = _suggestedTraders.where((t) => t.isFollowing).length;
    final override = _currentAuthorOverride?.following ?? 0;
    return math.max(direct, math.max(suggested, override));
  }

  int get followersCount {
    if (_hasLoadedFollows) {
      return _followerAuthorIds.length;
    }
    final cached = _authorFollowersCount[currentAuthor.id];
    if (cached != null) return cached;
    final direct = _followerAuthorIds.length;
    final override = _currentAuthorOverride?.followers ?? 0;
    return math.max(direct, override);
  }

  /// Whether [authorId] currently follows the signed-in user.
  bool isFollowedBy(String authorId) =>
      authorId.isNotEmpty && _followerAuthorIds.contains(authorId);

  /// Whether the signed-in user and [authorId] mutually follow each other.
  bool isMutualFollow(String authorId) =>
      authorId.isNotEmpty && isFollowing(authorId) && isFollowedBy(authorId);

  @visibleForTesting
  void seedConnectionsForTest({
    Iterable<String> followingIds = const <String>[],
    Iterable<String> followerIds = const <String>[],
    Iterable<CommunityAuthor> knownAuthors = const <CommunityAuthor>[],
  }) {
    _followedAuthorIds
      ..clear()
      ..addAll(followingIds);
    _followerAuthorIds
      ..clear()
      ..addAll(followerIds);
    if (knownAuthors.isNotEmpty) {
      _suggestedTraders = knownAuthors.toList(growable: true);
    }
    if (!_disposed) notifyListeners();
  }

  /// Verifies the mutual-follow relationship between the signed-in user and
  /// [targetUserId] (syncing live state from Supabase when configured).
  Future<({bool viewerFollowsTarget, bool targetFollowsViewer})>
  checkMutualFollow(String targetUserId) async {
    final String cleanTarget = targetUserId.trim();
    if (cleanTarget.isEmpty) {
      return (viewerFollowsTarget: false, targetFollowsViewer: false);
    }
    final String viewerId = _resolveUserId();
    if (viewerId.isNotEmpty && viewerId == cleanTarget) {
      return (viewerFollowsTarget: true, targetFollowsViewer: true);
    }

    bool viewerFollows = isFollowing(cleanTarget);
    bool targetFollows = isFollowedBy(cleanTarget);

    if (!SupabaseConfig.isConfigured ||
        !_isUuid(viewerId) ||
        !_isUuid(cleanTarget)) {
      return (
        viewerFollowsTarget: viewerFollows,
        targetFollowsViewer: targetFollows,
      );
    }

    final client = SupabaseConfig.client!;
    try {
      final dynamic rpcRes = await client.rpc(
        'check_mutual_follow',
        params: <String, dynamic>{'p_target_user_id': cleanTarget},
      );
      final Map<String, dynamic>? row = rpcRes is List && rpcRes.isNotEmpty
          ? Map<String, dynamic>.from(rpcRes.first as Map)
          : (rpcRes is Map ? Map<String, dynamic>.from(rpcRes) : null);
      if (row != null) {
        viewerFollows = row['viewer_follows_target'] == true;
        targetFollows = row['target_follows_viewer'] == true;
      }
    } on PostgrestException catch (err) {
      if (err.code != 'PGRST202' && err.code != '42883') {
        debugPrint('[CommunityRepository] check_mutual_follow error: $err');
      }
      // Fallback to direct pairwise existence queries on community_follows.
      try {
        final f1 = await client
            .from('community_follows')
            .select('follower_id')
            .eq('follower_id', viewerId)
            .eq('following_id', cleanTarget)
            .maybeSingle();
        final f2 = await client
            .from('community_follows')
            .select('follower_id')
            .eq('follower_id', cleanTarget)
            .eq('following_id', viewerId)
            .maybeSingle();
        viewerFollows = f1 != null;
        targetFollows = f2 != null;
      } catch (_) {}
    } catch (_) {}

    if (viewerFollows) {
      _followedAuthorIds.add(cleanTarget);
    } else {
      _followedAuthorIds.remove(cleanTarget);
    }
    if (targetFollows) {
      _followerAuthorIds.add(cleanTarget);
    } else {
      _followerAuthorIds.remove(cleanTarget);
    }
    if (!_disposed) notifyListeners();
    return (
      viewerFollowsTarget: viewerFollows,
      targetFollowsViewer: targetFollows,
    );
  }

  /// Fetches the `followers` or `following` list for [profileUserId].
  ///
  /// Privacy contract (enforced both client-side and via server RPC
  /// `get_profile_connections`):
  /// - A user can always view their own followers & following lists.
  /// - Another user's followers & following lists are ONLY visible when BOTH
  ///   users mutually follow each other (`viewerFollowsTarget && targetFollowsViewer`).
  Future<ProfileConnectionsResult> fetchProfileConnections({
    required String profileUserId,
    required String kind, // 'followers' or 'following'
    int limit = 60,
    int offset = 0,
  }) async {
    final String cleanTarget = profileUserId.trim();
    final String normalizedKind =
        kind.trim().toLowerCase() == 'following' ? 'following' : 'followers';
    final String viewerId = _resolveUserId();
    final bool isSelf =
        cleanTarget.isNotEmpty &&
        (cleanTarget == viewerId || cleanTarget == currentAuthor.id);

    if (cleanTarget.isEmpty) {
      return const ProfileConnectionsResult(
        allowed: false,
        viewerFollowsTarget: false,
        targetFollowsViewer: false,
        traders: <CommunityAuthor>[],
      );
    }

    if (!isSelf) {
      final mutual = await checkMutualFollow(cleanTarget);
      if (!mutual.viewerFollowsTarget || !mutual.targetFollowsViewer) {
        return ProfileConnectionsResult(
          allowed: false,
          viewerFollowsTarget: mutual.viewerFollowsTarget,
          targetFollowsViewer: mutual.targetFollowsViewer,
          traders: const <CommunityAuthor>[],
        );
      }
    }

    // Offline / unconfigured fallback using in-memory repository state.
    if (!SupabaseConfig.isConfigured || !_isUuid(cleanTarget)) {
      if (isSelf) {
        final Set<String> ids = normalizedKind == 'following'
            ? _followedAuthorIds
            : _followerAuthorIds;
        final knownById = <String, CommunityAuthor>{
          for (final a in allKnownAuthors) a.id: a,
        };
        final list = <CommunityAuthor>[
          for (final id in ids.skip(offset).take(limit))
            if (knownById.containsKey(id))
              knownById[id]!.copyWith(isFollowing: isFollowing(id)),
        ];
        return ProfileConnectionsResult(
          allowed: true,
          viewerFollowsTarget: true,
          targetFollowsViewer: true,
          traders: list,
        );
      }
      // For a mutual non-self trader in offline/test mode, return known mutuals.
      final list = allKnownAuthors
          .where((a) => a.id != cleanTarget)
          .skip(offset)
          .take(limit)
          .toList(growable: false);
      return ProfileConnectionsResult(
        allowed: true,
        viewerFollowsTarget: true,
        targetFollowsViewer: true,
        traders: list,
      );
    }

    final client = SupabaseConfig.client!;
    try {
      final dynamic rpcRes = await client.rpc(
        'get_profile_connections',
        params: <String, dynamic>{
          'p_profile_id': cleanTarget,
          'p_kind': normalizedKind,
          'p_limit': limit,
          'p_offset': offset,
        },
      );
      if (rpcRes is List) {
        final List<CommunityAuthor> traders = <CommunityAuthor>[];
        for (final raw in rpcRes) {
          if (raw is! Map) continue;
          final map = Map<String, dynamic>.from(raw);
          final id = map['id']?.toString() ?? '';
          if (id.isEmpty) continue;
          traders.add(
            mapProfileToCommunityAuthor(
              authorId: id,
              authorProfile: map,
              isFollowing: isFollowing(id),
            ),
          );
        }
        return ProfileConnectionsResult(
          allowed: true,
          viewerFollowsTarget: true,
          targetFollowsViewer: true,
          traders: traders,
        );
      }
    } on PostgrestException catch (err) {
      if (err.code == '42501') {
        return ProfileConnectionsResult(
          allowed: false,
          viewerFollowsTarget: isFollowing(cleanTarget),
          targetFollowsViewer: isFollowedBy(cleanTarget),
          traders: const <CommunityAuthor>[],
        );
      }
      if (err.code != 'PGRST202' && err.code != '42883') {
        rethrow;
      }
      // Migration RPC not deployed yet -> fallback query (only reached after
      // self or mutual-follow verification succeeded above).
      final String filterCol =
          normalizedKind == 'following' ? 'follower_id' : 'following_id';
      final String targetCol =
          normalizedKind == 'following' ? 'following_id' : 'follower_id';
      final rows = await client
          .from('community_follows')
          .select(targetCol)
          .eq(filterCol, cleanTarget)
          .order(targetCol)
          .range(offset, offset + limit - 1);
      final ids = <String>[
        for (final r in (rows as List))
          if ((r[targetCol]?.toString() ?? '').isNotEmpty)
            r[targetCol].toString(),
      ];
      if (ids.isEmpty) {
        return const ProfileConnectionsResult(
          allowed: true,
          viewerFollowsTarget: true,
          targetFollowsViewer: true,
          traders: <CommunityAuthor>[],
        );
      }
      final profilesRes = await client
          .from('profiles')
          .select(
            'id, handle, display_name, avatar_url, bio, role, verified, '
            'subscription_tier, followers_count, following_count, posts_count',
          )
          .inFilter('id', ids);
      final Map<String, Map<String, dynamic>> byId = <String, Map<String, dynamic>>{
        for (final p in (profilesRes as List))
          if (p is Map && (p['id']?.toString() ?? '').isNotEmpty)
            p['id'].toString(): Map<String, dynamic>.from(p),
      };
      final List<CommunityAuthor> traders = <CommunityAuthor>[
        for (final id in ids)
          if (byId.containsKey(id))
            mapProfileToCommunityAuthor(
              authorId: id,
              authorProfile: byId[id],
              isFollowing: isFollowing(id),
            ),
      ];
      return ProfileConnectionsResult(
        allowed: true,
        viewerFollowsTarget: true,
        targetFollowsViewer: true,
        traders: traders,
      );
    }

    return const ProfileConnectionsResult(
      allowed: true,
      viewerFollowsTarget: true,
      targetFollowsViewer: true,
      traders: <CommunityAuthor>[],
    );
  }

  List<CommunityAuthor> get allKnownAuthors {
    final map = <String, CommunityAuthor>{};
    for (final a in _suggestedTraders) {
      map[a.id] = a.copyWith(isFollowing: isFollowing(a.id));
    }
    for (final p in _forYouPosts) {
      if (!map.containsKey(p.author.id)) {
        map[p.author.id] = p.author.copyWith(
          isFollowing: isFollowing(p.author.id),
        );
      }
    }
    return map.values.toList();
  }

  List<LiveAudioRoom> get liveRooms =>
      _liveRooms.where((r) => r.isLive).toList();
  List<LiveAudioRoom> get upcomingRooms =>
      _liveRooms.where((r) => r.isScheduled).toList();
  List<LiveAudioRoom> get allLiveRooms =>
      List<LiveAudioRoom>.unmodifiable(_liveRooms);
  LiveAudioRoom? get activeTunedRoom {
    if (_tunedRoomId == null) return null;
    return _liveRooms.cast<LiveAudioRoom?>().firstWhere(
      (r) => r?.id == _tunedRoomId,
      orElse: () => null,
    );
  }

  bool get isTunedIntoLiveRoom => _tunedRoomId != null;
  bool get isAudioMuted => _isAudioMuted;
  bool get isHandRaised => _isHandRaised;

  static const CommunityAuthor _defaultCurrentUser = CommunityAuthor(
    id: 'usr_current_trader',
    handle: '',
    displayName: '',
    userRole: UserRole.customer,
    verified: false,
    tier: AppTier.free,
    followers: 0,
    following: 0,
    winRate: null,
    tradingStyle: null,
    primaryMarket: null,
    postsCount: 0,
  );

  CommunityAuthor? _currentAuthorOverride;
  CommunityAuthor get currentAuthor =>
      _transformAuthor(_currentAuthorOverride ?? _defaultCurrentUser);
  set currentAuthor(CommunityAuthor author) {
    _currentAuthorOverride = author;
    notifyListeners();
  }

  void updateCurrentAuthor(CommunityAuthor author) {
    final String previousId = _currentAuthorOverride?.id ?? _resolveUserId();
    final bool idChanged = previousId != author.id;
    final bool tierChanged =
        _currentAuthorOverride?.tier != author.tier ||
        _currentAuthorOverride?.subscriptionTier != author.subscriptionTier;
    final String? normalizedAvatar =
        author.avatarUrl != null && author.avatarUrl!.trim().isNotEmpty
        ? _resolveAvatarUrl(author.avatarUrl!.trim())
        : null;
    final CommunityAuthor normalizedAuthor =
        normalizedAvatar != author.avatarUrl
        ? author.copyWith(
            avatarUrl: normalizedAvatar,
            clearAvatarUrl: normalizedAvatar == null,
          )
        : author;
    final bool avatarChanged =
        _currentAuthorOverride?.avatarUrl != normalizedAuthor.avatarUrl;
    final bool identityChanged =
        _currentAuthorOverride?.handle != normalizedAuthor.handle ||
        _currentAuthorOverride?.displayName != normalizedAuthor.displayName;
    if (idChanged ||
        tierChanged ||
        avatarChanged ||
        identityChanged ||
        _currentAuthorOverride == null) {
      _currentAuthorOverride = normalizedAuthor;
      if (normalizedAuthor.id.isNotEmpty) {
        if (normalizedAvatar != null && normalizedAvatar.isNotEmpty) {
          _authorAvatarOverrides[normalizedAuthor.id] = normalizedAvatar;
        } else if (avatarChanged && !idChanged) {
          _authorAvatarOverrides[normalizedAuthor.id] = null;
        }
      }
      if (idChanged && SupabaseConfig.isConfigured) {
        _loadedAuthorPostIds.clear();
        _authorPostLoads.clear();
        _hasLoadedFollows = false;
        _followedAuthorIds.clear();
        _followerAuthorIds.clear();
        _applyAuthorCountsToCollections(isFollowingOverride: false);
        if (_isLoading) {
          _pendingFollowRefresh = true;
        } else if (_isUuid(normalizedAuthor.id)) {
          // Defer fetch to microtask so calling updateCurrentAuthor() during a
          // widget build never triggers synchronous notifyListeners() -> setState().
          Future<void>.microtask(() {
            if (!_disposed && !_isLoading) {
              unawaited(fetchFromSupabase());
            }
          });
        }
      } else if ((tierChanged || avatarChanged || identityChanged) &&
          normalizedAuthor.id.isNotEmpty) {
        _applyAuthorCountsToCollections(targetAuthorId: normalizedAuthor.id);
        _schedulePersistCache();
      }
      Future<void>.microtask(() {
        if (!_disposed) notifyListeners();
      });
    }
  }

  List<CommunityMuteEntry> loadMutedUsers() {
    final now = DateTime.now();
    return _mutedUsers
        .map((id) => CommunityMuteEntry(userId: id, mutedAt: now))
        .toList();
  }

  List<CommunityBlockEntry> loadBlockedUsers() {
    final now = DateTime.now();
    return _outgoingBlockedUserIds
        .map((id) => CommunityBlockEntry(userId: id, blockedAt: now))
        .toList();
  }

  List<String> get customFeedTabs => List<String>.unmodifiable(_customFeedTabs);
  List<CommunityConversation> get conversations => _conversations;
  List<CommunityConversation> loadConversations() =>
      List<CommunityConversation>.unmodifiable(_conversations);

  /// Writing Desk records the current user may attach to a new post — sourced
  /// from their notes, journal entries and strategies. Sorted most-recent first.
  List<AppWritingPostAttachment> get attachableRecords => _attachableRecords;

  void replaceAttachableRecords(List<AppWritingPostAttachment> records) {
    _attachableRecords = List.of(records);
    notifyListeners();
  }

  void addAttachableRecord(AppWritingPostAttachment record) {
    _attachableRecords = <AppWritingPostAttachment>[
      record,
      ..._attachableRecords.where(
        (existing) =>
            existing.source.kind != record.source.kind ||
            existing.source.id != record.source.id,
      ),
    ];
    notifyListeners();
  }

  List<CommunityComment> commentsForPost(String postId) =>
      _commentsByPost[postId] ?? const <CommunityComment>[];

  @visibleForTesting
  void setCommentsForPost(String postId, List<CommunityComment> comments) {
    _commentsByPost = Map<String, List<CommunityComment>>.from(_commentsByPost)
      ..[postId] = comments;
    notifyListeners();
  }

  List<CommunityPost> postsForAuthor(String authorId) {
    if (authorId.trim().isEmpty) return const <CommunityPost>[];
    final seen = <String>{};
    final all = <CommunityPost>[
      ..._forYouPosts,
      ..._signalPosts,
      ..._followingPosts,
    ];
    final cleanId = authorId.toLowerCase().replaceFirst('@', '').trim();
    return all.where((p) {
      final pAuthorId = p.author.id.toLowerCase().trim();
      final pAuthorHandle = p.author.handle
          .toLowerCase()
          .replaceFirst('@', '')
          .trim();
      final matches = pAuthorId == cleanId || pAuthorHandle == cleanId;
      final isSelf =
          pAuthorId == currentAuthor.id.toLowerCase().trim() ||
          pAuthorHandle ==
              currentAuthor.handle.toLowerCase().replaceFirst('@', '').trim();
      final isApproved = !p.isPendingApproval;
      final isAllowed = isSelf || (p.isPublic && isApproved);
      return matches && isAllowed && seen.add(p.id);
    }).toList();
  }

  /// Returns posts authored by [authorId] that are currently pending moderator approval.
  List<CommunityPost> pendingPostsForAuthor(String authorId) {
    if (authorId.trim().isEmpty) return const <CommunityPost>[];
    final cleanId = authorId.toLowerCase().replaceFirst('@', '').trim();
    final seen = <String>{};
    final all = <CommunityPost>[
      ..._forYouPosts,
      ..._signalPosts,
      ..._followingPosts,
    ];
    return all.where((p) {
      final pAuthorId = p.author.id.toLowerCase().trim();
      final pAuthorHandle = p.author.handle
          .toLowerCase()
          .replaceFirst('@', '')
          .trim();
      final matches = pAuthorId == cleanId || pAuthorHandle == cleanId;
      return matches && p.isPendingApproval && seen.add(p.id);
    }).toList();
  }

  /// Fetches an Instagram-style activity log for a user (likes, comments, reposts, trade shares).
  Future<List<CommunityActivityItem>> fetchUserActivityHistory(
    String userId,
  ) async {
    final cleanUserId = userId.trim();
    if (cleanUserId.isEmpty) return const <CommunityActivityItem>[];

    final List<CommunityActivityItem> items = [];
    if (!SupabaseConfig.isConfigured) {
      if (CustomerDataPolicy.allowDemo) {
        for (final p in postsForAuthor(cleanUserId).take(4)) {
          items.add(
            CommunityActivityItem(
              id: 'demo_post_${p.id}',
              type: CommunityActivityType.post,
              title: 'Published a post',
              subtitle: p.body,
              targetPostId: p.id,
              post: p,
              timestamp: p.createdAt,
            ),
          );
        }
      }
      return items;
    }

    try {
      final client = SupabaseConfig.client!;
      final bool viewingOwnActivity = cleanUserId == _resolveUserId();

      // 1. Likes
      try {
        final likesRes = await client
            .from('community_likes')
            .select(
              'post_id, created_at, community_posts(id, is_public, body, profiles!community_posts_author_id_fkey(id, handle))',
            )
            .eq('user_id', cleanUserId)
            .order('created_at', ascending: false)
            .limit(30);

        for (final item in likesRes as List) {
          final row = item as Map<String, dynamic>;
          final postId = row['post_id']?.toString() ?? '';
          final postData = row['community_posts'] as Map<String, dynamic>?;
          if (postData == null ||
              (!viewingOwnActivity && postData['is_public'] != true)) {
            continue;
          }
          final authorProf = postData['profiles'] as Map<String, dynamic>?;
          final handle =
              ((authorProf?['handle'] ?? authorProf?['username']) as String? ??
                      'trader')
                  .replaceFirst(RegExp(r'^@+'), '');
          final body = postData['body'] as String? ?? 'Community Post';
          final createdAt =
              DateTime.tryParse(row['created_at']?.toString() ?? '') ??
              DateTime.now();

          final cachedPost = _forYouPosts.cast<CommunityPost?>().firstWhere(
            (p) => p?.id == postId,
            orElse: () => null,
          );

          items.add(
            CommunityActivityItem(
              id: 'like_${postId}_${createdAt.millisecondsSinceEpoch}',
              type: CommunityActivityType.like,
              title: 'Liked @$handle\'s post',
              subtitle: body,
              targetPostId: postId,
              post: cachedPost,
              timestamp: createdAt,
            ),
          );
        }
      } catch (e) {
        debugPrint('[CommunityRepository] fetchUserActivity likes error: $e');
      }

      // 2. Comments
      try {
        final commentsRes = await client
            .from('community_comments')
            .select(
              'id, post_id, body, created_at, community_posts(id, body, author_id, is_public)',
            )
            .eq('author_id', cleanUserId)
            .order('created_at', ascending: false)
            .limit(30);

        for (final item in commentsRes as List) {
          final row = item as Map<String, dynamic>;
          final cId = row['id']?.toString() ?? '';
          final postId = row['post_id']?.toString() ?? '';
          final postData = row['community_posts'] as Map<String, dynamic>?;
          if (postData == null ||
              (!viewingOwnActivity && postData['is_public'] != true)) {
            continue;
          }
          final commentBody = row['body'] as String? ?? '';
          final createdAt =
              DateTime.tryParse(row['created_at']?.toString() ?? '') ??
              DateTime.now();

          final cachedPost = _forYouPosts.cast<CommunityPost?>().firstWhere(
            (p) => p?.id == postId,
            orElse: () => null,
          );

          items.add(
            CommunityActivityItem(
              id: 'cmt_$cId',
              type: CommunityActivityType.comment,
              title: 'Commented on a post',
              subtitle: commentBody,
              targetPostId: postId,
              post: cachedPost,
              timestamp: createdAt,
            ),
          );
        }
      } catch (e) {
        debugPrint(
          '[CommunityRepository] fetchUserActivity comments error: $e',
        );
      }

      // 3. Reposts
      try {
        final repostsRes = await client
            .from('community_reposts')
            .select(
              'post_id, created_at, community_posts(id, is_public, body, profiles!community_posts_author_id_fkey(id, handle))',
            )
            .eq('user_id', cleanUserId)
            .order('created_at', ascending: false)
            .limit(30);

        for (final item in repostsRes as List) {
          final row = item as Map<String, dynamic>;
          final postId = row['post_id']?.toString() ?? '';
          final postData = row['community_posts'] as Map<String, dynamic>?;
          if (postData == null ||
              (!viewingOwnActivity && postData['is_public'] != true)) {
            continue;
          }
          final authorProf = postData['profiles'] as Map<String, dynamic>?;
          final handle =
              ((authorProf?['handle'] ?? authorProf?['username']) as String? ??
                      'trader')
                  .replaceFirst(RegExp(r'^@+'), '');
          final body = postData['body'] as String? ?? 'Trade setup';
          final createdAt =
              DateTime.tryParse(row['created_at']?.toString() ?? '') ??
              DateTime.now();

          final cachedPost = _forYouPosts.cast<CommunityPost?>().firstWhere(
            (p) => p?.id == postId,
            orElse: () => null,
          );

          items.add(
            CommunityActivityItem(
              id: 'repost_${postId}_${createdAt.millisecondsSinceEpoch}',
              type: CommunityActivityType.repost,
              title: 'Reposted @$handle\'s setup',
              subtitle: body,
              targetPostId: postId,
              post: cachedPost,
              timestamp: createdAt,
            ),
          );
        }
      } catch (e) {
        debugPrint('[CommunityRepository] fetchUserActivity reposts error: $e');
      }

      items.sort((a, b) => b.timestamp.compareTo(a.timestamp));
      return items;
    } catch (e) {
      debugPrint('[CommunityRepository] fetchUserActivityHistory error: $e');
      return items;
    }
  }

  CommunityAuthor? authorById(String id) {
    if (id == currentAuthor.id) return currentAuthor;
    for (final a in _suggestedTraders) {
      if (a.id == id ||
          a.handle == id ||
          a.handle.replaceFirst('@', '') == id) {
        return a;
      }
    }
    for (final p in _forYouPosts) {
      if (p.author.id == id ||
          p.author.handle == id ||
          p.author.handle.replaceFirst('@', '') == id) {
        return p.author;
      }
    }
    if (!CustomerDataPolicy.allowDemo) return null;
    final all = <CommunityAuthor>[
      _defaultCurrentUser,
      _alexVance,
      _marcoSilva,
      _elenaRostova,
      _priyaSharma,
      _alphajournalWire,
      _arisThorne,
      _rajeshPatel,
      _sarahWong,
    ];
    try {
      return all.firstWhere((a) => a.id == id);
    } catch (_) {
      return null;
    }
  }

  // -------------------------------------------------------------------------
  // Mutations & Backend Annotations
  // -------------------------------------------------------------------------

  /// Helper to locate a post across all active collections.
  CommunityPost? findPost(String postId) {
    for (final p in _forYouPosts) {
      if (p.id == postId) return p;
    }
    for (final p in _followingPosts) {
      if (p.id == postId) return p;
    }
    for (final p in _signalPosts) {
      if (p.id == postId) return p;
    }
    for (final p in _bookmarkedPosts) {
      if (p.id == postId) return p;
    }
    return null;
  }

  /// @backend POST /api/v1/community/posts/{postId}/like
  /// Auth: Bearer token required
  /// Returns: { "liked": bool, "likes": int, "user_reaction": String? }
  Future<bool> toggleLike(String postId, {String? reaction}) async {
    final existingPost = findPost(postId);
    final bool wasLiked = existingPost?.liked ?? false;
    final String? currentReaction = existingPost?.userReaction;
    final String targetReaction =
        (reaction != null && reaction.trim().isNotEmpty)
        ? reaction.trim()
        : '👍';

    final bool isLikedNow;
    final String? nextUserReaction;

    if (reaction != null && reaction.trim().isNotEmpty) {
      if (wasLiked && currentReaction == targetReaction) {
        // Tapped same reaction again: toggle off
        isLikedNow = false;
        nextUserReaction = null;
      } else {
        // New reaction or changing from one reaction to another
        isLikedNow = true;
        nextUserReaction = targetReaction;
      }
    } else {
      // Direct Like button tapped
      if (wasLiked) {
        isLikedNow = false;
        nextUserReaction = null;
      } else {
        isLikedNow = true;
        nextUserReaction = '👍';
      }
    }

    _forYouPosts = _toggleLikeInList(
      _forYouPosts,
      postId,
      isLikedNow: isLikedNow,
      userReaction: nextUserReaction,
    );
    _followingPosts = _toggleLikeInList(
      _followingPosts,
      postId,
      isLikedNow: isLikedNow,
      userReaction: nextUserReaction,
    );
    _signalPosts = _toggleLikeInList(
      _signalPosts,
      postId,
      isLikedNow: isLikedNow,
      userReaction: nextUserReaction,
    );
    _bookmarkedPosts = _toggleLikeInList(
      _bookmarkedPosts,
      postId,
      isLikedNow: isLikedNow,
      userReaction: nextUserReaction,
    );
    _schedulePersistCache();
    notifyListeners();

    if (!SupabaseConfig.isConfigured) {
      return true;
    }
    try {
      final client = SupabaseConfig.client!;
      final actor = client.auth.currentUser?.id;
      if (actor == null) throw StateError('Sign in to react.');
      if (isLikedNow) {
        await client.from('community_likes').upsert({
          'post_id': postId,
          'user_id': actor,
          'reaction': nextUserReaction ?? '👍',
          'created_at': DateTime.now().toIso8601String(),
        });
      } else {
        await client
            .from('community_likes')
            .delete()
            .eq('post_id', postId)
            .eq('user_id', actor);
      }
      _broadcastEngagement(postId);
      return true;
    } catch (error) {
      if (existingPost != null) {
        List<CommunityPost> restore(List<CommunityPost> posts) => posts
            .map(
              (post) => post.id == postId
                  ? post.copyWith(
                      liked: existingPost.liked,
                      likes: existingPost.likes,
                      userReaction: existingPost.userReaction,
                      reactions: existingPost.reactions,
                    )
                  : post,
            )
            .toList();
        _forYouPosts = restore(_forYouPosts);
        _followingPosts = restore(_followingPosts);
        _signalPosts = restore(_signalPosts);
        _bookmarkedPosts = restore(_bookmarkedPosts);
        _schedulePersistCache();
        if (!_disposed) notifyListeners();
      }
      debugPrint('[CommunityRepository] Reaction could not be saved: $error');
      return false;
    }
  }

  List<CommunityPost> _toggleLikeInList(
    List<CommunityPost> list,
    String id, {
    required bool isLikedNow,
    String? userReaction,
  }) {
    return list.map((p) {
      if (p.id != id) return p;
      final int newLikes = isLikedNow
          ? (p.liked ? p.likes : p.likes + 1)
          : (p.liked ? (p.likes - 1).clamp(0, 999999) : p.likes);

      final updatedRx = List<String>.from(p.reactions);
      if (p.userReaction != null &&
          (userReaction != p.userReaction || !isLikedNow)) {
        if (newLikes <= 0 || (newLikes == 1 && !isLikedNow)) {
          updatedRx.remove(p.userReaction);
        }
      }
      if (isLikedNow &&
          userReaction != null &&
          userReaction.trim().isNotEmpty) {
        final clean = userReaction.trim();
        if (!updatedRx.contains(clean)) {
          updatedRx.insert(0, clean);
        }
      }

      return p.copyWith(
        liked: isLikedNow,
        userReaction: userReaction,
        reactions: updatedRx,
        likes: newLikes,
      );
    }).toList();
  }

  /// @backend POST /api/v1/community/posts/{postId}/repost
  /// Auth: Bearer token required
  /// Returns: { "reposted": bool, "reposts": int }
  void toggleRepost(String postId) {
    final existingPost = findPost(postId);
    final bool wasReposted = existingPost?.reposted ?? false;
    final bool isRepostedNow = !wasReposted;

    _forYouPosts = _toggleRepostInList(
      _forYouPosts,
      postId,
      isRepostedNow: isRepostedNow,
    );
    _followingPosts = _toggleRepostInList(
      _followingPosts,
      postId,
      isRepostedNow: isRepostedNow,
    );
    _signalPosts = _toggleRepostInList(
      _signalPosts,
      postId,
      isRepostedNow: isRepostedNow,
    );
    _bookmarkedPosts = _toggleRepostInList(
      _bookmarkedPosts,
      postId,
      isRepostedNow: isRepostedNow,
    );
    _schedulePersistCache();
    notifyListeners();

    if (SupabaseConfig.isConfigured && _isUuid(postId)) {
      final client = SupabaseConfig.client!;
      final targetUserId = _resolveUserId();
      if (targetUserId.isNotEmpty) {
        if (isRepostedNow) {
          unawaited(() async {
            try {
              await client.from('community_reposts').upsert({
                'post_id': postId,
                'user_id': targetUserId,
                'created_at': DateTime.now().toIso8601String(),
              });
              _broadcastEngagement(postId);
            } catch (e) {
              debugPrint('[CommunityRepository] repost insert error: $e');
            }
          }());
        } else {
          unawaited(() async {
            try {
              await client
                  .from('community_reposts')
                  .delete()
                  .eq('post_id', postId)
                  .eq('user_id', targetUserId);
              _broadcastEngagement(postId);
            } catch (e) {
              debugPrint('[CommunityRepository] repost delete error: $e');
            }
          }());
        }
      }
    }
  }

  List<CommunityPost> _toggleRepostInList(
    List<CommunityPost> list,
    String id, {
    required bool isRepostedNow,
  }) {
    return list.map((p) {
      if (p.id != id) return p;
      final int newReposts = isRepostedNow
          ? (p.reposted ? p.reposts : p.reposts + 1)
          : (p.reposted ? (p.reposts - 1).clamp(0, 999999) : p.reposts);
      return p.copyWith(reposted: isRepostedNow, reposts: newReposts);
    }).toList();
  }

  /// @backend POST /api/v1/community/posts/{postId}/bookmark
  /// Auth: Bearer token required
  /// Returns: { "bookmarked": bool }
  void toggleBookmark(String postId) {
    final existingPost = findPost(postId);
    if (existingPost == null) return;
    unawaited(setBookmark(postId, !existingPost.bookmarked));
  }

  /// Persists an exact bookmark state and rolls the optimistic UI back if the
  /// server rejects the write. Shared-record overlays await this method so a
  /// successful Save message always reflects the real bookmark row.
  Future<void> setBookmark(String postId, bool isBookmarked) async {
    final existingPost = findPost(postId);
    if (existingPost == null) {
      throw StateError('This post is no longer available.');
    }
    if (existingPost.bookmarked == isBookmarked) return;

    _setBookmarkLocally(postId, isBookmarked);

    if (!SupabaseConfig.isConfigured || !_isUuid(postId)) return;
    final client = SupabaseConfig.client!;
    final targetUserId = _resolveUserId();
    if (targetUserId.isEmpty) {
      _setBookmarkLocally(postId, existingPost.bookmarked);
      throw StateError('Sign in to save Community bookmarks.');
    }

    try {
      if (isBookmarked) {
        await client.from('community_bookmarks').upsert({
          'post_id': postId,
          'user_id': targetUserId,
          'created_at': DateTime.now().toIso8601String(),
        });
      } else {
        await client
            .from('community_bookmarks')
            .delete()
            .eq('post_id', postId)
            .eq('user_id', targetUserId);
      }
    } catch (error, stackTrace) {
      _setBookmarkLocally(postId, existingPost.bookmarked);
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  void _setBookmarkLocally(String postId, bool isBookmarked) {
    _forYouPosts = _forYouPosts
        .map((p) => p.id == postId ? p.copyWith(bookmarked: isBookmarked) : p)
        .toList();
    _followingPosts = _followingPosts
        .map((p) => p.id == postId ? p.copyWith(bookmarked: isBookmarked) : p)
        .toList();
    _signalPosts = _signalPosts
        .map((p) => p.id == postId ? p.copyWith(bookmarked: isBookmarked) : p)
        .toList();
    _bookmarkedPosts = _bookmarkedPosts
        .map((p) => p.id == postId ? p.copyWith(bookmarked: isBookmarked) : p)
        .toList();
    _rebuildBookmarks();
    _schedulePersistCache();
    notifyListeners();
  }

  void _rebuildBookmarks() {
    final all = <CommunityPost>[
      ..._forYouPosts,
      ..._followingPosts,
      ..._signalPosts,
      ..._bookmarkedPosts,
    ];
    final seen = <String>{};
    _bookmarkedPosts = all.where((p) => p.bookmarked && seen.add(p.id)).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  int todayPostCountForAuthor(String authorId) {
    final now = DateTime.now();
    return _forYouPosts.where((p) {
      if (p.author.id != authorId) return false;
      final local = p.createdAt.toLocal();
      return local.year == now.year &&
          local.month == now.month &&
          local.day == now.day;
    }).length;
  }

  int todayCommentCountForAuthor(String authorId) {
    final now = DateTime.now();
    int count = 0;
    void scan(List<CommunityComment> list) {
      for (final c in list) {
        final local = c.createdAt.toLocal();
        if (c.author.id == authorId &&
            local.year == now.year &&
            local.month == now.month &&
            local.day == now.day) {
          count++;
        }
        if (c.replies.isNotEmpty) scan(c.replies);
      }
    }

    for (final list in _commentsByPost.values) {
      scan(list);
    }
    return count;
  }

  /// @backend POST /api/v1/community/posts/{postId}/comments
  /// Body: { "body": String, "parent_comment_id": String?, "sentiment": String? }
  /// Returns: CommunityComment JSON
  Future<void> addComment(
    String postId,
    String body, {
    CommunityAuthor? author,
    String? parentId,
    String? sentiment,
  }) async {
    if (body.trim().isEmpty) throw ArgumentError('Write a comment first.');
    if (SupabaseConfig.isConfigured &&
        SupabaseConfig.client?.auth.currentUser == null) {
      throw StateError('Sign in to comment.');
    }
    final a = author ?? currentAuthor;
    if (SupabaseConfig.isConfigured &&
        SupabaseConfig.client?.auth.currentUser != null) {
      await CustomerLimitations.assertCanCreateCommunityComment(
        todayCommentCount: todayCommentCountForAuthor(a.id),
      );
    } else {
      CustomerLimitations.assertCanCreateCommunityCommentSync(
        todayCommentCountForAuthor(a.id),
      );
    }
    final commentId = SupabaseConfig.isConfigured
        ? const Uuid().v4()
        : 'cmt_${DateTime.now().millisecondsSinceEpoch}';
    _locallyCreatedCommentIds.add(commentId);
    final comment = CommunityComment(
      id: commentId,
      postId: postId,
      author: a,
      body: body.trim(),
      createdAt: DateTime.now(),
      sentiment: sentiment,
      parentCommentId: parentId,
    );
    final existing = List<CommunityComment>.from(_commentsByPost[postId] ?? []);
    if (parentId != null) {
      bool attached = false;
      CommunityComment? attachReply(CommunityComment c) {
        if (c.id == parentId) {
          attached = true;
          return c.copyWith(replies: [...c.replies, comment]);
        }
        if (c.replies.isNotEmpty) {
          final updatedReplies = <CommunityComment>[];
          bool anyFound = false;
          for (final r in c.replies) {
            final updated = attachReply(r);
            if (updated != null) {
              updatedReplies.add(updated);
              anyFound = true;
            } else {
              updatedReplies.add(r);
            }
          }
          if (anyFound) {
            return c.copyWith(replies: updatedReplies);
          }
        }
        return null;
      }

      for (int i = 0; i < existing.length; i++) {
        final updated = attachReply(existing[i]);
        if (updated != null) {
          existing[i] = updated;
          break;
        }
      }

      if (!attached) {
        existing.insert(0, comment);
      }
    } else {
      existing.insert(0, comment);
    }
    _commentsByPost = Map<String, List<CommunityComment>>.from(_commentsByPost)
      ..[postId] = existing;
    _forYouPosts = _incrementComments(_forYouPosts, postId);
    _followingPosts = _incrementComments(_followingPosts, postId);
    _signalPosts = _incrementComments(_signalPosts, postId);
    _schedulePersistCache();
    unawaited(
      StaleCacheStore.write(
        '$_commentsCacheNamespacePrefix$postId',
        actor: _resolveUserId(),
        data: CommunityCacheCodec.encodeCommentsBounded(existing),
        watermark: DateTime.now().toUtc(),
      ),
    );
    notifyListeners();

    if (SupabaseConfig.isConfigured) {
      try {
        final client = SupabaseConfig.client!;
        final actorId = client.auth.currentUser?.id;
        if (actorId != null) {
          try {
            await client.from('community_comments').insert({
              'id': commentId,
              'post_id': postId,
              'author_id': actorId,
              'body': body.trim(),
              'moderation_status': 'approved',
              if (parentId != null && _isUuid(parentId)) 'parent_id': parentId,
            });
          } on PostgrestException catch (error) {
            if (error.code != '42703' && error.code != 'PGRST204') rethrow;
            await client.from('community_comments').insert({
              'id': commentId,
              'post_id': postId,
              'author_id': actorId,
              'body': body.trim(),
              if (parentId != null && _isUuid(parentId)) 'parent_id': parentId,
            });
          }
          _broadcastEngagement(postId);
        }
      } catch (e) {
        _commentsByPost[postId] = _removeCommentRecursive(
          _commentsByPost[postId] ?? [],
          commentId,
          <bool>[false],
        );
        _forYouPosts = _decrementCommentsBy(_forYouPosts, postId, 1);
        _followingPosts = _decrementCommentsBy(_followingPosts, postId, 1);
        _signalPosts = _decrementCommentsBy(_signalPosts, postId, 1);
        notifyListeners();
        rethrow;
      }
    }
  }

  List<CommunityPost> _incrementComments(
    List<CommunityPost> list,
    String postId,
  ) => list
      .map((p) => p.id == postId ? p.copyWith(comments: p.comments + 1) : p)
      .toList();

  /// @backend POST /api/v1/community/comments/{commentId}/like
  /// Returns: { "liked": bool, "likes": int, "user_reaction": String? }
  Future<bool> likeComment(
    String postId,
    String commentId, {
    String? reaction,
  }) async {
    CommunityComment? original;
    final list = List<CommunityComment>.from(_commentsByPost[postId] ?? []);

    CommunityComment? updateRecursively(CommunityComment c) {
      if (c.id == commentId) {
        original = c;
        final bool wasLiked = c.liked;
        final String? currentReaction = c.userReaction;

        if (reaction != null && reaction.trim().isNotEmpty) {
          final targetReaction = reaction.trim();
          if (wasLiked && currentReaction == targetReaction) {
            // Tapped same reaction again: toggle off
            final updatedRx = List<String>.from(c.reactions)
              ..remove(targetReaction);
            return c.copyWith(
              liked: false,
              likes: (c.likes - 1).clamp(0, 99999),
              userReaction: null,
              reactions: updatedRx,
            );
          } else {
            // New reaction or changing from one reaction to another
            final updatedRx = List<String>.from(c.reactions);
            if (currentReaction != null) {
              updatedRx.remove(currentReaction);
            }
            if (!updatedRx.contains(targetReaction)) {
              updatedRx.add(targetReaction);
            }
            return c.copyWith(
              liked: true,
              likes: wasLiked ? c.likes : c.likes + 1,
              userReaction: targetReaction,
              reactions: updatedRx,
            );
          }
        } else {
          // Direct Like button tapped
          if (wasLiked) {
            final updatedRx = List<String>.from(c.reactions);
            if (currentReaction != null) {
              updatedRx.remove(currentReaction);
            }
            return c.copyWith(
              liked: false,
              likes: (c.likes - 1).clamp(0, 99999),
              userReaction: null,
              reactions: updatedRx,
            );
          } else {
            final updatedRx = List<String>.from(c.reactions);
            if (!updatedRx.contains('👍')) {
              updatedRx.add('👍');
            }
            return c.copyWith(
              liked: true,
              likes: c.likes + 1,
              userReaction: '👍',
              reactions: updatedRx,
            );
          }
        }
      }

      if (c.replies.isNotEmpty) {
        bool changed = false;
        final updatedReplies = <CommunityComment>[];
        for (final r in c.replies) {
          final updated = updateRecursively(r);
          if (updated != null) {
            updatedReplies.add(updated);
            changed = true;
          } else {
            updatedReplies.add(r);
          }
        }
        if (changed) {
          return c.copyWith(replies: updatedReplies);
        }
      }

      return null;
    }

    bool modified = false;
    for (int i = 0; i < list.length; i++) {
      final updated = updateRecursively(list[i]);
      if (updated != null) {
        list[i] = updated;
        modified = true;
        break;
      }
    }

    if (modified) {
      _commentsByPost = Map<String, List<CommunityComment>>.from(
        _commentsByPost,
      )..[postId] = list;
      notifyListeners();

      CommunityComment? findComment(List<CommunityComment> items) {
        for (final item in items) {
          if (item.id == commentId) return item;
          final found = findComment(item.replies);
          if (found != null) return found;
        }
        return null;
      }

      final c = findComment(list);
      final targetUserId = _resolveUserId();

      if (c != null) {
        try {
          if (SupabaseConfig.isConfigured) {
            final client = SupabaseConfig.client!;
            final actor = client.auth.currentUser?.id;
            if (actor == null) throw StateError('Sign in to react.');
            if (c.liked) {
              await client.from('community_comment_likes').upsert({
                'comment_id': commentId,
                'user_id': actor,
                'reaction': c.userReaction ?? '👍',
                'created_at': DateTime.now().toIso8601String(),
              });
            } else {
              await client
                  .from('community_comment_likes')
                  .delete()
                  .eq('comment_id', commentId)
                  .eq('user_id', actor);
            }
          }
          await _saveLocalCommentReaction(
            targetUserId,
            commentId,
            c.liked ? (c.userReaction ?? '👍') : null,
          );
          return true;
        } catch (error) {
          CommunityComment restore(CommunityComment item) {
            if (item.id == commentId && original != null) {
              return original!.copyWith(replies: item.replies);
            }
            return item.copyWith(replies: item.replies.map(restore).toList());
          }

          _commentsByPost[postId] = (_commentsByPost[postId] ?? [])
              .map(restore)
              .toList();
          if (!_disposed) notifyListeners();
          debugPrint(
            '[CommunityRepository] Comment reaction could not be saved: $error',
          );
          return false;
        }
      }
    }
    return false;
  }

  /// @backend POST /api/v1/community/users/{traderId}/follow
  /// Returns: { "is_following": bool, "followers": int }
  Future<bool> toggleFollow(String traderId) async {
    if (traderId.isEmpty ||
        traderId == currentAuthor.id ||
        _blockedUsers.contains(traderId) ||
        !_pendingFollowWrites.add(traderId)) {
      return false;
    }
    final wasFollowing = isFollowing(traderId);
    final originalFollowers =
        _authorFollowersCount[traderId] ?? authorById(traderId)?.followers ?? 0;
    var appliedDelta = 0;
    void apply(bool following) {
      final currentFollowing = followingCount;
      if (following) {
        _followedAuthorIds.add(traderId);
      } else {
        _followedAuthorIds.remove(traderId);
      }
      final delta = following == wasFollowing ? 0 : (following ? 1 : -1);
      _authorFollowersCount[traderId] = math.max(0, originalFollowers + delta);
      _authorFollowingCount[currentAuthor.id] = math.max(
        0,
        currentFollowing + delta - appliedDelta,
      );
      appliedDelta = delta;
      _applyAuthorCountsToCollections(
        targetAuthorId: traderId,
        isFollowingOverride: following,
      );
      _notifications = _notifications
          .map(
            (n) => n.actor?.id == traderId
                ? n.copyWith(isFollowingBack: following)
                : n,
          )
          .toList();
      _followingPosts = _forYouPosts
          .where(
            (p) =>
                isFollowing(p.author.id) ||
                (followedReactionsForPost(p.id).isNotEmpty ||
                    followedRepostsForPost(p.id).isNotEmpty),
          )
          .toList();
      if (!_disposed) notifyListeners();
    }

    apply(!wasFollowing);
    if (!SupabaseConfig.isConfigured) {
      _pendingFollowWrites.remove(traderId);
      return true;
    }
    try {
      final client = SupabaseConfig.client!;
      final actor = client.auth.currentUser?.id;
      if (actor == null) throw StateError('Sign in to follow traders.');
      if (wasFollowing) {
        await client
            .from('community_follows')
            .delete()
            .eq('follower_id', actor)
            .eq('following_id', traderId);
      } else {
        await client.from('community_follows').upsert({
          'follower_id': actor,
          'following_id': traderId,
        });
      }
      await _fetchNetworkActivity(_forYouPosts);
      if (!_disposed) {
        _followingPosts = _forYouPosts
            .where(
              (p) =>
                  isFollowing(p.author.id) ||
                  (followedReactionsForPost(p.id).isNotEmpty ||
                      followedRepostsForPost(p.id).isNotEmpty),
            )
            .toList();
        _schedulePersistCache();
        notifyListeners();
      }
      return true;
    } catch (error) {
      apply(wasFollowing);
      debugPrint('[CommunityRepository] Follow could not be saved: $error');
      return false;
    } finally {
      _pendingFollowWrites.remove(traderId);
    }
  }

  CommunityAudioAttachment? _parseAudioAttachmentRow({
    required SupabaseClient client,
    String? url,
    String title = '',
    String refId = '',
  }) {
    Map<String, dynamic> meta = <String, dynamic>{};
    if (refId.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(refId);
        if (decoded is Map<String, dynamic>) {
          meta = decoded;
        }
      } catch (_) {}
    }
    var resolvedUrl = (url ?? meta['url']?.toString() ?? '').trim();
    if (resolvedUrl.isEmpty) return null;
    if (SupabaseConfig.isConfigured && !resolvedUrl.startsWith('data:')) {
      try {
        resolvedUrl = SupabaseStorageEgress.resolvePublicCdnUrl(
          client: client,
          bucket: SupabaseStorageEgress.communityAttachments.bucketId,
          ref: resolvedUrl,
        );
      } catch (_) {}
    }
    final resolvedTitle = title.trim().isNotEmpty
        ? title.trim()
        : (meta['title']?.toString().trim() ?? '');
    final rawLyrics = meta['lyrics'];
    final List<String>? lyrics = rawLyrics is List
        ? rawLyrics
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList(growable: false)
        : (rawLyrics is String && rawLyrics.trim().isNotEmpty
              ? rawLyrics
                    .split('\n')
                    .map((e) => e.trim())
                    .where((e) => e.isNotEmpty)
                    .toList(growable: false)
              : null);
    String? resolvedCoverUrl = meta['cover_url']?.toString().trim();
    if (resolvedCoverUrl != null &&
        resolvedCoverUrl.isNotEmpty &&
        SupabaseConfig.isConfigured &&
        !resolvedCoverUrl.startsWith('data:')) {
      try {
        resolvedCoverUrl = SupabaseStorageEgress.resolvePublicCdnUrl(
          client: client,
          bucket: SupabaseStorageEgress.communityAttachments.bucketId,
          ref: resolvedCoverUrl,
        );
      } catch (_) {}
    }
    return CommunityAudioAttachment(
      url: resolvedUrl,
      title: resolvedTitle.isEmpty ? 'Audio clip' : resolvedTitle,
      artist: meta['artist']?.toString(),
      coverUrl: (resolvedCoverUrl != null && resolvedCoverUrl.isNotEmpty)
          ? resolvedCoverUrl
          : null,
      durationSeconds: (meta['duration_seconds'] as num?)?.toInt(),
      highlightText: meta['highlight_text']?.toString(),
      lyrics: (lyrics != null && lyrics.isNotEmpty) ? lyrics : null,
    );
  }

  /// @backend POST /api/v1/community/posts
  /// Body: Post create schema
  /// Returns: CommunityPost JSON
  Future<void> createPost({
    required String body,
    List<String> tickers = const <String>[],
    List<String> tags = const <String>[],
    String? topic,
    CommunityTradeSetup? tradeSetup,
    CommunityLinkPreview? linkPreview,
    String? imageUrl,
    List<String> imageUrls = const <String>[],
    String? videoUrl,
    CommunityAudioAttachment? audioAttachment,
    AppWritingPostAttachment? attachment,
    CommunityPoll? poll,
    CommunityPost? quoted,
    CommunityDiscussionSummary? quotedDiscussion,
    CommunitySentiment? sentiment,
    CommunityReplyAudience replyAudience = CommunityReplyAudience.everyone,
    bool isDeskAlert = false,
    DateTime? scheduledFor,
    String? contentWarning,
    bool isNfaDisclosed = false,
    String? threadRootId,
    int threadPosition = 0,
    required CommunityAuthor author,
  }) async {
    RecordAccess.requireService();
    if (SupabaseConfig.isConfigured &&
        SupabaseConfig.client?.auth.currentUser != null) {
      await CustomerLimitations.assertCanCreateCommunityPost(
        todayPostCount: todayPostCountForAuthor(author.id),
      );
    } else {
      CustomerLimitations.assertCanCreateCommunityPostSync(
        todayPostCountForAuthor(author.id),
      );
    }
    final newId = SupabaseConfig.isConfigured
        ? const Uuid().v4()
        : 'post_${DateTime.now().millisecondsSinceEpoch}';
    final normalizedTopic =
        topic != null && topic.trim().isNotEmpty ? topic.trim() : null;
    final bool isScheduled =
        scheduledFor != null && scheduledFor.isAfter(DateTime.now());
    final String? normalizedWarning =
        contentWarning != null && contentWarning.trim().isNotEmpty
        ? contentWarning.trim()
        : null;
    final post = CommunityPost(
      id: newId,
      author: author,
      body: body,
      createdAt: DateTime.now(),
      isPublic: !isScheduled,
      tickers: tickers,
      tags: tags,
      topic: normalizedTopic,
      tradeSetup: tradeSetup,
      linkPreview: linkPreview,
      imageUrl: imageUrl,
      imageUrls: imageUrls.isNotEmpty
          ? imageUrls
          : (imageUrl != null ? <String>[imageUrl] : const <String>[]),
      videoUrl: videoUrl,
      audioAttachment: audioAttachment,
      attachment: attachment,
      poll: poll,
      quoted: quoted,
      quotedDiscussionId: quotedDiscussion?.id,
      quotedDiscussionReplyId: quotedDiscussion?.quotedReplyId,
      quotedDiscussion: quotedDiscussion,
      sentiment: sentiment,
      replyAudience: replyAudience,
      isDeskAlert: isDeskAlert,
      scheduledFor: scheduledFor,
      publishStatus: isScheduled ? 'scheduled' : 'published',
      contentWarning: normalizedWarning,
      isNfaDisclosed: isNfaDisclosed,
      threadRootId: threadRootId,
      threadPosition: threadPosition,
      moderationStatus: 'approved',
      views: 1,
    );
    for (final rawTag in tags) {
      final display = CommunityTag.sanitizeDisplayName(rawTag);
      final slug = display.toLowerCase();
      if (slug.length >= 2) {
        final existing = _tagsBySlug[slug];
        _tagsBySlug[slug] = existing == null
            ? CommunityTag(slug: slug, displayName: display, usageCount: 1)
            : CommunityTag(
                slug: existing.slug,
                displayName: existing.displayName,
                category: existing.category,
                usageCount: existing.usageCount + 1,
                isFeatured: existing.isFeatured,
              );
      }
    }
    _locallyCreatedPostIds.add(newId);
    _forYouPosts = <CommunityPost>[post, ..._forYouPosts];
    _followingPosts = <CommunityPost>[post, ..._followingPosts];
    if (tradeSetup != null) {
      _signalPosts = <CommunityPost>[post, ..._signalPosts];
    }
    _schedulePersistCache();
    notifyListeners();

    if (SupabaseConfig.isConfigured) {
      try {
        await CommunityPostWriter(
          SupabaseConfig.client!,
          SupabaseConfig.client!.auth.currentUser?.id ?? '',
        ).create(post);
      } catch (e) {
        _locallyCreatedPostIds.remove(newId);
        _forYouPosts = _forYouPosts.where((item) => item.id != newId).toList();
        _followingPosts = _followingPosts
            .where((item) => item.id != newId)
            .toList();
        _signalPosts = _signalPosts.where((item) => item.id != newId).toList();
        notifyListeners();
        debugPrint('[CommunityRepository] createPost Supabase error: $e');
        rethrow;
      }
      if (post.isPublic &&
          post.moderationStatus.toLowerCase().trim() == 'approved') {
        _broadcastFeedEvent(
          event: feedBroadcastPostPublishedEvent,
          payload: <String, dynamic>{
            'event_type': 'INSERT',
            'id': post.id,
            'author_id': post.author.id,
            'is_public': true,
            'moderation_status': post.moderationStatus,
            'created_at': post.createdAt.toUtc().toIso8601String(),
          },
        );
      }
    } else if (attachment != null) {
      try {
        await WorkspaceAttachmentService().setVisibility(
          attachment.source,
          true,
        );
      } catch (_) {}
    }

    if (attachment != null && !SupabaseConfig.isConfigured) {
      WorkspacePostService.instance.linkRecord(
        kind: attachment.source.kind,
        recordId: attachment.source.id,
        postId: post.id,
        postTitle: body.trim().isNotEmpty
            ? body.trim()
            : attachment.source.title,
        authorName: author.displayName,
        authorHandle: author.displayHandle,
      );
    }

    final Set<String> linkedTickers = <String>{
      ...tickers,
      if (tradeSetup?.ticker != null && tradeSetup!.ticker.isNotEmpty)
        tradeSetup.ticker,
      ...EntityTickerLinksRepository.extractTickers(body),
    };
    if (linkedTickers.isNotEmpty) {
      unawaited(
        EntityTickerLinksRepository.instance.recordLinks(
          entityType: 'community_post',
          entityId: post.id,
          tickers: linkedTickers,
          contextSource: tradeSetup != null ? 'setup' : 'inline',
        ),
      );
    }
  }

  /// Uploads an image or file attachment to the `community-attachments` Supabase storage bucket
  /// and returns its public URL.
  Future<String> uploadAttachment({
    required String postId,
    File? file,
    Uint8List? bytes,
    String? filename,
    bool alreadyCompressed = false,
    String? contentType,
  }) async {
    if (SupabaseConfig.isConfigured) {
      try {
        final client = SupabaseConfig.client!;
        final rawBytes =
            bytes ?? (file != null ? await file.readAsBytes() : null);
        if (rawBytes == null || rawBytes.isEmpty) {
          throw ArgumentError('No attachment payload provided for upload.');
        }

        final originalName =
            filename ??
            (file != null ? file.path.split('/').last : 'attachment.png');
        final String? detectedRawMime =
            AttachmentCompressionService.detectImageMime(rawBytes);
        final String fallbackRawMime =
            (contentType != null && contentType.trim().isNotEmpty)
            ? contentType.trim()
            : (detectedRawMime ??
                  (originalName.toLowerCase().endsWith('.webp')
                      ? 'image/webp'
                      : originalName.toLowerCase().endsWith('.png')
                      ? 'image/png'
                      : originalName.toLowerCase().endsWith('.gif')
                      ? 'image/gif'
                      : (originalName.toLowerCase().endsWith('.jpg') ||
                            originalName.toLowerCase().endsWith('.jpeg'))
                      ? 'image/jpeg'
                      : 'application/octet-stream'));
        Uint8List uploadBytes;
        String resolvedName;
        String resolvedMime;
        if (alreadyCompressed) {
          uploadBytes = rawBytes;
          resolvedName = originalName;
          resolvedMime = fallbackRawMime;
        } else {
          try {
            final compressed =
                await AttachmentCompressionService.compressAttachment(
                  bytes: rawBytes,
                  filename: originalName,
                  mimeType: contentType ?? detectedRawMime,
                );
            uploadBytes = compressed.bytes;
            resolvedName = compressed.filename;
            resolvedMime = compressed.mimeType;
          } catch (compressError) {
            debugPrint(
              '[CommunityRepository] Compression fallback to original: $compressError',
            );
            if (rawBytes.length > 10 * 1024 * 1024) rethrow;
            uploadBytes = rawBytes;
            resolvedName = originalName;
            resolvedMime = fallbackRawMime;
          }
        }

        final ext = resolvedName.contains('.')
            ? resolvedName.split('.').last.toLowerCase().trim()
            : (resolvedMime == 'image/png'
                  ? 'png'
                  : resolvedMime == 'image/jpeg'
                  ? 'jpg'
                  : resolvedMime == 'image/gif'
                  ? 'gif'
                  : 'webp');
        final digestHex = await AttachmentCompressionService.computeSha256Hex(
          uploadBytes,
        );
        final cleanName = '$digestHex.$ext';
        final actor = client.auth.currentUser?.id;
        if (actor == null) throw StateError('Sign in to upload an attachment.');
        String storagePath = '$actor/$postId/$cleanName';

        try {
          await client.storage
              .from('community-attachments')
              .uploadBinary(
                storagePath,
                uploadBytes,
                fileOptions: FileOptions(
                  contentType: resolvedMime,
                  // SHA-256 content-addressed object is immutable -> maximize Smart CDN Cached Egress.
                  cacheControl: SupabaseStorageEgress
                      .communityAttachments
                      .uploadCacheControl,
                  upsert: false,
                ),
              );
        } on StorageException catch (error) {
          final String msg = error.message.toLowerCase();
          final bool mimeRejected =
              resolvedMime == 'image/webp' &&
              fallbackRawMime != 'image/webp' &&
              rawBytes.length <= 10 * 1024 * 1024 &&
              (msg.contains('mime') ||
                  msg.contains('type') ||
                  error.statusCode == '415');
          if (mimeRejected) {
            final String rawExt = originalName.contains('.')
                ? originalName.split('.').last.toLowerCase().trim()
                : (fallbackRawMime == 'image/png' ? 'png' : 'jpg');
            final String rawDigest =
                await AttachmentCompressionService.computeSha256Hex(rawBytes);
            storagePath = '$actor/$postId/$rawDigest.$rawExt';
            try {
              await client.storage
                  .from('community-attachments')
                  .uploadBinary(
                    storagePath,
                    rawBytes,
                    fileOptions: FileOptions(
                      contentType: fallbackRawMime,
                      cacheControl: SupabaseStorageEgress
                          .communityAttachments
                          .uploadCacheControl,
                      upsert: false,
                    ),
                  );
            } on StorageException catch (retryError) {
              if (retryError.statusCode != '409' &&
                  retryError.error != 'Duplicate') {
                rethrow;
              }
            }
          } else if (error.statusCode != '409' && error.error != 'Duplicate') {
            rethrow;
          }
        }
        return SupabaseStorageEgress.resolvePublicCdnUrl(
          client: client,
          bucket: SupabaseStorageEgress.communityAttachments.bucketId,
          ref: storagePath,
        );
      } catch (e) {
        debugPrint('[CommunityRepository] uploadAttachment error: $e');
        rethrow;
      }
    }
    RecordAccess.requireService();
    return file?.path ?? filename ?? '';
  }

  /// Compresses and uploads an audio attachment (.mp3, .m4a, .wav, .aac, .ogg,
  /// .webm, .flac) to `community-attachments` and returns its Smart CDN URL.
  Future<String> uploadAudioAttachment({
    required String postId,
    required Uint8List bytes,
    required String filename,
    String? mimeType,
    bool alreadyCompressed = false,
  }) async {
    if (bytes.isEmpty) {
      throw ArgumentError('Audio file is empty.');
    }
    if (bytes.length > AttachmentCompressionService.hardMaxAudioBytes) {
      throw StateError('Audio files must be 20 MB or smaller.');
    }
    final Uint8List uploadBytes;
    final String resolvedFilename;
    final String resolvedMime;
    if (alreadyCompressed) {
      uploadBytes = bytes;
      resolvedFilename = filename;
      final lower = filename.toLowerCase();
      resolvedMime =
          (mimeType != null && mimeType.trim().isNotEmpty)
              ? mimeType.trim()
              : (lower.endsWith('.wav')
                    ? 'audio/wav'
                    : lower.endsWith('.m4a')
                    ? 'audio/mp4'
                    : lower.endsWith('.aac')
                    ? 'audio/aac'
                    : lower.endsWith('.ogg')
                    ? 'audio/ogg'
                    : lower.endsWith('.webm')
                    ? 'audio/webm'
                    : lower.endsWith('.flac')
                    ? 'audio/flac'
                    : 'audio/mpeg');
    } else {
      final CompressedAttachment compressed =
          await AttachmentCompressionService.compressAudio(
            bytes: bytes,
            filename: filename,
            mimeType: mimeType,
          );
      uploadBytes = compressed.bytes;
      resolvedFilename = compressed.filename;
      resolvedMime = compressed.mimeType;
    }
    final String lower = resolvedFilename.toLowerCase();
    final String ext = lower.contains('.') ? lower.split('.').last : 'mp3';
    if (SupabaseConfig.isConfigured) {
      final client = SupabaseConfig.client!;
      final actor = client.auth.currentUser?.id;
      if (actor == null) throw StateError('Sign in to upload an audio clip.');
      final digestHex = await AttachmentCompressionService.computeSha256Hex(
        uploadBytes,
      );
      final cleanName = '$digestHex.$ext';
      final storagePath = '$actor/$postId/$cleanName';
      try {
        await client.storage
            .from('community-attachments')
            .uploadBinary(
              storagePath,
              uploadBytes,
              fileOptions: FileOptions(
                contentType: resolvedMime,
                cacheControl: SupabaseStorageEgress
                    .communityAttachments
                    .uploadCacheControl,
                upsert: false,
              ),
            );
      } on StorageException catch (error) {
        if (error.statusCode != '409' && error.error != 'Duplicate') rethrow;
      }
      return SupabaseStorageEgress.resolvePublicCdnUrl(
        client: client,
        bucket: SupabaseStorageEgress.communityAttachments.bucketId,
        ref: storagePath,
      );
    }
    RecordAccess.requireService();
    return 'data:$resolvedMime;base64,${base64Encode(uploadBytes)}';
  }

  /// Removes this user's staged uploads only when no post references them.
  Future<void> discardUnusedAttachments(Iterable<String> urls) async {
    final client = SupabaseConfig.client;
    final actor = client?.auth.currentUser?.id;
    if (client == null || actor == null || urls.isEmpty) return;
    final bucket = client.storage.from('community-attachments');
    final prefix = bucket.getPublicUrl('$actor/');
    final owned = urls.where((url) => url.startsWith(prefix)).toSet();
    if (owned.isEmpty) return;
    try {
      final linked = await client
          .from('community_post_attachments')
          .select('url')
          .inFilter('url', owned.toList());
      final used = linked.map((row) => row['url']).toSet();
      final paths = [
        for (final url in owned.difference(used))
          '$actor/${url.substring(prefix.length)}',
      ];
      if (paths.isNotEmpty) await bucket.remove(paths);
    } catch (error) {
      debugPrint(
        '[CommunityRepository] Draft attachment cleanup failed: $error',
      );
    }
  }

  /// Resolves an attachment reference or storage path to a usable URL.
  Future<String> resolveAttachmentUrl(String ref) async {
    if (SupabaseConfig.isConfigured) {
      try {
        final client = SupabaseConfig.client!;
        return SupabaseStorageEgress.resolvePublicCdnUrl(
          client: client,
          bucket: SupabaseStorageEgress.communityAttachments.bucketId,
          ref: ref,
        );
      } catch (e) {
        debugPrint('[CommunityRepository] resolveAttachmentUrl error: $e');
      }
    }
    return ref;
  }

  /// @backend DELETE /api/v1/community/posts/{postId}
  /// Returns: { "success": true }
  Future<void> deletePost(String postId) async {
    RecordAccess.requireService();
    final post = loadPostById(postId);
    final actor =
        SupabaseConfig.client?.auth.currentUser?.id ?? currentAuthor.id;
    if (post != null && post.author.id != actor) {
      throw StateError('Only the author can delete this post.');
    }
    final urlsToDiscard = <String>{
      if (post != null) ...post.effectiveImageUrls,
    };
    if (SupabaseConfig.isConfigured) {
      if (_isUuid(postId)) {
        try {
          final rows = await SupabaseConfig.client!
              .from('community_post_attachments')
              .select('url, ref_id')
              .eq('post_id', postId)
              .eq('kind', 'image');
          for (final row in rows) {
            final url = (row['url'] ?? row['ref_id'])?.toString();
            if (url != null && url.isNotEmpty) {
              urlsToDiscard.add(url);
            }
          }
        } catch (_) {}
      }
      await OwnedRecordWriter().delete(
        'community_posts',
        postId,
        ownerColumn: 'author_id',
      );
      _broadcastFeedEvent(
        event: feedBroadcastPostDeletedEvent,
        payload: <String, dynamic>{
          'event_type': 'DELETE',
          'id': postId,
          'author_id': actor,
          'is_public': false,
        },
      );
    } else if (post == null) {
      throw StateError('This post is no longer available.');
    }
    if (urlsToDiscard.isNotEmpty) {
      await discardUnusedAttachments(urlsToDiscard);
    }
    _removePostFromLocalState(postId, deleted: true);
    notifyListeners();
  }

  /// @backend DELETE /api/v1/community/posts/{postId}/comments/{commentId}
  /// Returns: { "success": true }
  Future<void> deleteComment(String postId, String commentId) async {
    RecordAccess.requireService();
    final actor =
        SupabaseConfig.client?.auth.currentUser?.id ?? currentAuthor.id;
    final existing = _commentsByPost[postId];
    final post = loadPostById(postId);

    // Recursively locate the comment anywhere in the tree (top-level or reply)
    final comment = existing != null
        ? _findCommentRecursive(existing, commentId)
        : null;

    final bool isCommentAuthor = comment != null && comment.author.id == actor;
    final bool isPostAuthor = post != null && post.author.id == actor;
    if (comment != null && !isCommentAuthor && !isPostAuthor) {
      throw StateError(
        'Only the author can delete this comment (comment or post owner required).',
      );
    }

    if (SupabaseConfig.isConfigured) {
      if (isCommentAuthor) {
        await OwnedRecordWriter().delete(
          'community_comments',
          commentId,
          ownerColumn: 'author_id',
        );
      } else {
        await SupabaseConfig.client!
            .from('community_comments')
            .delete()
            .eq('id', commentId)
            .eq('post_id', postId);
      }
    } else if (comment == null) {
      throw StateError('This comment is no longer available.');
    }

    if (existing != null && comment != null) {
      final removed = [false];
      final updated = _removeCommentRecursive(existing, commentId, removed);
      if (removed[0]) {
        final removedCount = _countCommentAndDescendants(comment);
        _commentsByPost = Map<String, List<CommunityComment>>.from(
          _commentsByPost,
        )..[postId] = updated;
        _forYouPosts = _decrementCommentsBy(_forYouPosts, postId, removedCount);
        _followingPosts = _decrementCommentsBy(
          _followingPosts,
          postId,
          removedCount,
        );
        _signalPosts = _decrementCommentsBy(_signalPosts, postId, removedCount);
        _bookmarkedPosts = _decrementCommentsBy(
          _bookmarkedPosts,
          postId,
          removedCount,
        );
        unawaited(
          StaleCacheStore.write(
            '$_commentsCacheNamespacePrefix$postId',
            actor: actor,
            data: CommunityCacheCodec.encodeCommentsBounded(updated),
          ),
        );
        _schedulePersistCache();
        if (!_disposed) notifyListeners();
      }
    }
  }

  /// Edits a comment's body (comment author only).
  Future<void> editComment(
    String postId,
    String commentId,
    String newBody,
  ) async {
    RecordAccess.requireService();
    final String clean = newBody.trim();
    if (clean.isEmpty) throw ArgumentError('Comment cannot be empty.');
    final actor =
        SupabaseConfig.client?.auth.currentUser?.id ?? currentAuthor.id;
    final existing = _commentsByPost[postId];
    final comment = existing != null
        ? _findCommentRecursive(existing, commentId)
        : null;
    if (comment != null && comment.author.id != actor) {
      throw StateError('Only the author can edit this comment.');
    }
    final DateTime now = DateTime.now();

    if (SupabaseConfig.isConfigured && _isUuid(commentId)) {
      final client = SupabaseConfig.client!;
      try {
        await client
            .from('community_comments')
            .update(<String, dynamic>{
              'body': clean,
              'edited_at': now.toUtc().toIso8601String(),
            })
            .eq('id', commentId)
            .eq('author_id', actor);
      } on PostgrestException catch (error) {
        if (error.code != '42703' && error.code != 'PGRST204') rethrow;
        await client
            .from('community_comments')
            .update(<String, dynamic>{'body': clean})
            .eq('id', commentId)
            .eq('author_id', actor);
      }
    }

    if (existing != null) {
      CommunityComment updateNode(CommunityComment c) {
        if (c.id == commentId) {
          return c.copyWith(body: clean, editedAt: now);
        }
        if (c.replies.isEmpty) return c;
        return c.copyWith(
          replies: c.replies.map(updateNode).toList(growable: false),
        );
      }

      final updated = existing.map(updateNode).toList(growable: false);
      _commentsByPost = Map<String, List<CommunityComment>>.from(
        _commentsByPost,
      )..[postId] = updated;
      unawaited(
        StaleCacheStore.write(
          '$_commentsCacheNamespacePrefix$postId',
          actor: actor,
          data: CommunityCacheCodec.encodeCommentsBounded(updated),
        ),
      );
      if (!_disposed) notifyListeners();
    }
  }

  /// Toggles pinning a top-level comment on a post (post author only).
  Future<void> togglePinComment(String postId, String commentId) async {
    RecordAccess.requireService();
    final actor =
        SupabaseConfig.client?.auth.currentUser?.id ?? currentAuthor.id;
    final post = loadPostById(postId);
    if (post != null && post.author.id != actor) {
      throw StateError('Only the post author can pin a comment.');
    }
    final existing = _commentsByPost[postId];
    final target = existing != null
        ? _findCommentRecursive(existing, commentId)
        : null;
    if (target == null) return;
    final bool nextPinned = !target.isPinned;

    if (SupabaseConfig.isConfigured && _isUuid(commentId)) {
      final client = SupabaseConfig.client!;
      if (nextPinned) {
        for (final c in existing ?? const <CommunityComment>[]) {
          if (c.isPinned && c.id != commentId && _isUuid(c.id)) {
            try {
              await client
                  .from('community_comments')
                  .update(<String, dynamic>{'is_pinned': false})
                  .eq('id', c.id);
            } catch (_) {}
          }
        }
      }
      await client
          .from('community_comments')
          .update(<String, dynamic>{'is_pinned': nextPinned})
          .eq('id', commentId);
    }

    if (existing != null) {
      final updated = existing
          .map(
            (c) => c.id == commentId
                ? c.copyWith(isPinned: nextPinned)
                : (nextPinned && c.isPinned
                      ? c.copyWith(isPinned: false)
                      : c),
          )
          .toList(growable: false);
      final resorted = buildCommunityCommentTree(updated);
      _commentsByPost = Map<String, List<CommunityComment>>.from(
        _commentsByPost,
      )..[postId] = resorted;
      unawaited(
        StaleCacheStore.write(
          '$_commentsCacheNamespacePrefix$postId',
          actor: actor,
          data: CommunityCacheCodec.encodeCommentsBounded(resorted),
        ),
      );
      if (!_disposed) notifyListeners();
    }
  }

  static CommunityComment? _findCommentRecursive(
    List<CommunityComment> list,
    String targetId,
  ) {
    for (final c in list) {
      if (c.id == targetId) return c;
      final found = _findCommentRecursive(c.replies, targetId);
      if (found != null) return found;
    }
    return null;
  }

  static List<CommunityComment> _removeCommentRecursive(
    List<CommunityComment> list,
    String targetId,
    List<bool> removed,
  ) {
    final result = <CommunityComment>[];
    for (final c in list) {
      if (c.id == targetId) {
        removed[0] = true;
        continue;
      }
      final updatedReplies = _removeCommentRecursive(
        c.replies,
        targetId,
        removed,
      );
      result.add(c.copyWith(replies: updatedReplies));
    }
    return result;
  }

  static int _countCommentAndDescendants(CommunityComment comment) {
    var count = 1;
    for (final r in comment.replies) {
      count += _countCommentAndDescendants(r);
    }
    return count;
  }

  List<CommunityPost> _decrementCommentsBy(
    List<CommunityPost> list,
    String postId,
    int count,
  ) => list
      .map(
        (p) => p.id == postId
            ? p.copyWith(
                comments: (p.comments >= count ? p.comments - count : 0),
              )
            : p,
      )
      .toList();

  /// @backend PATCH /api/v1/community/posts/{postId}
  /// Body: { "body": String, ... }
  /// Returns: CommunityPost JSON
  Future<void> editPost(
    String postId,
    String newBody, {
    List<String>? tickers,
    List<String>? tags,
    String? topic,
    bool clearTopic = false,
    CommunityTradeSetup? tradeSetup,
    bool clearTradeSetup = false,
    CommunityLinkPreview? linkPreview,
    bool clearLinkPreview = false,
    AppWritingPostAttachment? attachment,
    bool clearAttachment = false,
    CommunityPoll? poll,
    bool clearPoll = false,
    CommunitySentiment? sentiment,
    bool clearSentiment = false,
    CommunityPost? quoted,
    bool clearQuoted = false,
    String? videoUrl,
    bool clearVideoUrl = false,
    CommunityAudioAttachment? audioAttachment,
    bool clearAudioAttachment = false,
    CommunityReplyAudience? replyAudience,
    DateTime? scheduledFor,
    bool clearScheduledFor = false,
    String? contentWarning,
    bool clearContentWarning = false,
    bool? isNfaDisclosed,
    List<String>? imageUrls,
  }) async {
    RecordAccess.requireService();
    final existing = loadPostById(postId);
    if (existing == null) throw StateError('This post is no longer available.');
    final actor =
        SupabaseConfig.client?.auth.currentUser?.id ?? currentAuthor.id;
    if (existing.author.id != actor) {
      throw StateError('Only the author can edit this post.');
    }
    final CommunityPost? effectiveQuoted = clearQuoted
        ? null
        : (quoted ?? existing.quoted);
    final String? effectiveVideoUrl = clearVideoUrl
        ? null
        : (videoUrl ?? existing.videoUrl);
    final CommunitySentiment? effectiveSentiment = clearSentiment
        ? null
        : (sentiment ?? existing.sentiment);
    final CommunityLinkPreview? effectiveLinkPreview = clearLinkPreview
        ? null
        : (linkPreview ?? existing.linkPreview);
    final String? effectiveWarning = clearContentWarning
        ? null
        : (contentWarning ?? existing.contentWarning);
    final DateTime? effectiveScheduledFor = clearScheduledFor
        ? null
        : (scheduledFor ?? existing.scheduledFor);
    final bool effectiveNfa = isNfaDisclosed ?? existing.isNfaDisclosed;
    final CommunityReplyAudience effectiveReplyAudience =
        replyAudience ?? existing.replyAudience;

    final removedAttachmentUrls = <String>{
      if (imageUrls != null)
        ...existing.effectiveImageUrls.toSet().difference(imageUrls.toSet()),
    };
    if (SupabaseConfig.isConfigured && _isUuid(postId)) {
      await (() async {
        try {
          final client = SupabaseConfig.client!;
          final String? quotedId =
              effectiveQuoted != null && _isUuid(effectiveQuoted.id)
              ? effectiveQuoted.id
              : null;
          final String? cleanVideo =
              effectiveVideoUrl != null && effectiveVideoUrl.trim().isNotEmpty
              ? effectiveVideoUrl.trim()
              : null;
          final String? cleanWarning =
              effectiveWarning != null && effectiveWarning.trim().isNotEmpty
              ? effectiveWarning.trim()
              : null;
          final bool isFutureSchedule =
              effectiveScheduledFor != null &&
              effectiveScheduledFor.isAfter(DateTime.now());

          final richPayload = <String, dynamic>{
            'body': newBody,
            'tickers': ?tickers,
            'tags': ?tags,
            if (clearTopic)
              'topic': null
            else if (topic != null)
              'topic': topic.trim().isEmpty ? null : topic.trim(),
            'sentiment': effectiveSentiment?.name,
            'video_url': cleanVideo,
            'quoted_post_id': quotedId,
            'link_preview': effectiveLinkPreview?.toJson(),
            'reply_audience': effectiveReplyAudience.name,
            'content_warning': cleanWarning,
            'is_nfa_disclosed': effectiveNfa,
            if (scheduledFor != null || clearScheduledFor) ...<String, dynamic>{
              'scheduled_for': isFutureSchedule
                  ? effectiveScheduledFor.toUtc().toIso8601String()
                  : null,
              'publish_status': isFutureSchedule ? 'scheduled' : 'published',
              'is_public': !isFutureSchedule,
              'visibility': isFutureSchedule ? 'private' : 'public',
            },
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          };
          try {
            await client
                .from('community_posts')
                .update(richPayload)
                .eq('id', postId)
                .eq('author_id', actor)
                .select('id')
                .single();
          } catch (_) {
            final StringBuffer bodyBuf = StringBuffer(newBody);
            if (cleanVideo != null) {
              bodyBuf.write('\n\nVideo: $cleanVideo');
            }
            if (effectiveQuoted != null) {
              bodyBuf.write(
                '\n\nQuoted post: /community?post=${Uri.encodeQueryComponent(effectiveQuoted.id)}',
              );
            }
            final legacyPayload = <String, dynamic>{
              'body': bodyBuf.toString(),
              'tickers': ?tickers,
              'tags': ?tags,
              if (clearTopic)
                'topic': null
              else if (topic != null)
                'topic': topic.trim().isEmpty ? null : topic.trim(),
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            };
            try {
              await client
                  .from('community_posts')
                  .update(legacyPayload)
                  .eq('id', postId)
                  .eq('author_id', actor)
                  .select('id')
                  .single();
            } catch (_) {
              final fallback = Map<String, dynamic>.of(legacyPayload)
                ..remove('topic');
              await client
                  .from('community_posts')
                  .update(fallback)
                  .eq('id', postId)
                  .eq('author_id', actor)
                  .select('id')
                  .single();
            }
          }

          if (tradeSetup != null) {
            final entry = double.tryParse(tradeSetup.entry);
            if (entry == null || !entry.isFinite || entry <= 0) {
              throw StateError('Enter a valid entry price.');
            }
            final Map<String, dynamic> richSetup = <String, dynamic>{
              'post_id': postId,
              'ticker': tradeSetup.ticker,
              'side': tradeSetup.side.toLowerCase(),
              'entry': entry,
              'stop_loss': double.tryParse(tradeSetup.stopLoss ?? ''),
              'target1': double.tryParse(tradeSetup.target ?? ''),
              'exit_price': double.tryParse(tradeSetup.exit ?? ''),
              'instrument_type': tradeSetup.instrumentType?.trim(),
              'catalyst': tradeSetup.catalyst?.trim(),
              'timeframe': tradeSetup.timeframe?.trim(),
              'r_multiple': tradeSetup.rMultiple?.trim(),
            };
            try {
              await client
                  .from('community_post_trade_setups')
                  .upsert(richSetup, onConflict: 'post_id');
            } catch (_) {
              await client.from('community_post_trade_setups').upsert({
                'post_id': postId,
                'ticker': tradeSetup.ticker,
                'side': tradeSetup.side.toLowerCase(),
                'entry': entry,
                'stop_loss': double.tryParse(tradeSetup.stopLoss ?? ''),
                'target1': double.tryParse(tradeSetup.target ?? ''),
              }, onConflict: 'post_id');
            }
          } else if (clearTradeSetup) {
            await client
                .from('community_post_trade_setups')
                .delete()
                .eq('post_id', postId);
          }

          // Persist poll edits in-place, preserving existing poll & option
          // UUIDs so existing community_poll_votes are never wiped.
          if (clearPoll) {
            await client
                .from('community_polls')
                .delete()
                .eq('post_id', postId);
          } else if (poll != null) {
            final existingPollRows = await client
                .from('community_polls')
                .select('id')
                .eq('post_id', postId);
            final String? existingPollId =
                (existingPollRows as List).isNotEmpty
                ? (existingPollRows.first as Map)['id']?.toString()
                : null;
            final String pollId =
                existingPollId ??
                (_isUuid(poll.id) ? poll.id : const Uuid().v4());
            final Map<String, dynamic> pollPayload = <String, dynamic>{
              'question': poll.question,
              'allow_multiple': poll.allowMultiple,
              'expires_at': (poll.expiresAt ??
                      DateTime.now().add(const Duration(hours: 24)))
                  .toUtc()
                  .toIso8601String(),
            };
            if (existingPollId != null) {
              try {
                await client
                    .from('community_polls')
                    .update(pollPayload)
                    .eq('id', pollId);
              } catch (_) {
                final fallback = Map<String, dynamic>.of(pollPayload)
                  ..remove('allow_multiple');
                await client
                    .from('community_polls')
                    .update(fallback)
                    .eq('id', pollId);
              }
              final existingOptRows = await client
                  .from('community_poll_options')
                  .select('id, option_text')
                  .eq('poll_id', pollId);
              final Set<String> existingOptIds = (existingOptRows as List)
                  .whereType<Map>()
                  .map((r) => r['id']?.toString() ?? '')
                  .where((id) => id.isNotEmpty)
                  .toSet();
              final Set<String> keptOptIds = <String>{};
              for (int i = 0; i < poll.options.length; i++) {
                final opt = poll.options[i];
                if (existingOptIds.contains(opt.id)) {
                  keptOptIds.add(opt.id);
                  await client
                      .from('community_poll_options')
                      .update(<String, dynamic>{
                        'option_text': opt.text,
                        'position': i,
                      })
                      .eq('id', opt.id);
                } else {
                  final newOptId =
                      _isUuid(opt.id) ? opt.id : const Uuid().v4();
                  keptOptIds.add(newOptId);
                  await client.from('community_poll_options').insert({
                    'id': newOptId,
                    'poll_id': pollId,
                    'option_text': opt.text,
                    'position': i,
                    'votes_count': 0,
                  });
                }
              }
              final removedOptIds = existingOptIds.difference(keptOptIds);
              if (removedOptIds.isNotEmpty) {
                await client
                    .from('community_poll_options')
                    .delete()
                    .eq('poll_id', pollId)
                    .inFilter('id', removedOptIds.toList());
              }
            } else {
              try {
                await client.from('community_polls').insert({
                  'id': pollId,
                  'post_id': postId,
                  ...pollPayload,
                });
              } catch (_) {
                final fallback = Map<String, dynamic>.of(pollPayload)
                  ..remove('allow_multiple');
                await client.from('community_polls').insert({
                  'id': pollId,
                  'post_id': postId,
                  ...fallback,
                });
              }
              await client.from('community_poll_options').insert([
                for (int i = 0; i < poll.options.length; i++)
                  {
                    'id': _isUuid(poll.options[i].id)
                        ? poll.options[i].id
                        : const Uuid().v4(),
                    'poll_id': pollId,
                    'option_text': poll.options[i].text,
                    'position': i,
                    'votes_count': 0,
                  },
              ]);
            }
          }
          if (imageUrls != null) {
            final rows = await client
                .from('community_post_attachments')
                .select('id, url, ref_id')
                .eq('post_id', postId)
                .eq('kind', 'image');
            final currentUrls = rows
                .map((row) => row['url'] ?? row['ref_id'])
                .toSet();
            final wanted = imageUrls.toSet();
            final added = wanted.difference(currentUrls);
            if (added.isNotEmpty) {
              await client.from('community_post_attachments').insert([
                for (final url in added)
                  {
                    'post_id': postId,
                    'kind': 'image',
                    'ref_id': url,
                    'title': 'Chart Image',
                    'url': url,
                  },
              ]);
            }
            final removedIds = <String>[];
            for (final row in rows) {
              final rowUrl = (row['url'] ?? row['ref_id'])?.toString();
              if (!wanted.contains(rowUrl)) {
                removedIds.add(row['id'] as String);
                if (rowUrl != null && rowUrl.isNotEmpty) {
                  removedAttachmentUrls.add(rowUrl);
                }
              }
            }
            if (removedIds.isNotEmpty) {
              await client
                  .from('community_post_attachments')
                  .delete()
                  .eq('post_id', postId)
                  .eq('kind', 'image')
                  .inFilter('id', removedIds);
            }
          }
          if (audioAttachment != null &&
              audioAttachment.url.trim().isNotEmpty) {
            await client
                .from('community_post_attachments')
                .delete()
                .eq('post_id', postId)
                .eq('kind', 'audio');
            await client.from('community_post_attachments').insert({
              'post_id': postId,
              'kind': 'audio',
              'url': audioAttachment.url.trim(),
              'title': audioAttachment.title.trim(),
              'ref_id': jsonEncode(audioAttachment.toJson()),
            });
          } else if (clearAudioAttachment) {
            await client
                .from('community_post_attachments')
                .delete()
                .eq('post_id', postId)
                .eq('kind', 'audio');
          }
          if (attachment != null) {
            await client
                .from('community_post_attachments')
                .delete()
                .eq('post_id', postId)
                .inFilter('kind', ['note', 'journal', 'strategy']);
            await client.from('community_post_attachments').insert({
              'post_id': postId,
              'kind': attachment.source.kind.name,
              'ref_id': attachment.source.id,
              'title': attachment.source.title,
              'url': attachment.source.subtitle,
            });
          } else if (clearAttachment) {
            await client
                .from('community_post_attachments')
                .delete()
                .eq('post_id', postId)
                .inFilter('kind', ['note', 'journal', 'strategy']);
          }
          if (tradeSetup != null || clearTradeSetup) {
            final existing = await client
                .from('community_post_attachments')
                .select('id')
                .eq('post_id', postId)
                .eq('kind', 'chart_candles');
            if (tradeSetup != null && tradeSetup.candles.isNotEmpty) {
              final row = CommunityPostWriter.candleAttachment(
                postId,
                tradeSetup,
              );
              if (existing.isEmpty) {
                await client.from('community_post_attachments').insert(row);
              } else {
                await client
                    .from('community_post_attachments')
                    .update(row)
                    .eq('id', existing.first['id'])
                    .eq('post_id', postId);
                if (existing.length > 1) {
                  await client
                      .from('community_post_attachments')
                      .delete()
                      .eq('post_id', postId)
                      .eq('kind', 'chart_candles')
                      .inFilter(
                        'id',
                        existing.skip(1).map((row) => row['id']).toList(),
                      );
                }
              }
            } else {
              await client
                  .from('community_post_attachments')
                  .delete()
                  .eq('post_id', postId)
                  .eq('kind', 'chart_candles');
            }
          }
        } catch (e) {
          debugPrint('[CommunityRepository] editPost Supabase error: $e');
          rethrow;
        }
      }());
    }
    if (removedAttachmentUrls.isNotEmpty) {
      await discardUnusedAttachments(removedAttachmentUrls);
    }

    _forYouPosts = _editPostInList(
      _forYouPosts,
      postId,
      newBody,
      tickers: tickers,
      tags: tags,
      topic: topic,
      clearTopic: clearTopic,
      tradeSetup: tradeSetup,
      clearTradeSetup: clearTradeSetup,
      linkPreview: linkPreview,
      clearLinkPreview: clearLinkPreview,
      attachment: attachment,
      clearAttachment: clearAttachment,
      poll: poll,
      clearPoll: clearPoll,
      sentiment: sentiment,
      clearSentiment: clearSentiment,
      quoted: quoted,
      clearQuoted: clearQuoted,
      videoUrl: videoUrl,
      clearVideoUrl: clearVideoUrl,
      audioAttachment: audioAttachment,
      clearAudioAttachment: clearAudioAttachment,
      replyAudience: replyAudience,
      scheduledFor: scheduledFor,
      clearScheduledFor: clearScheduledFor,
      contentWarning: contentWarning,
      clearContentWarning: clearContentWarning,
      isNfaDisclosed: isNfaDisclosed,
      imageUrls: imageUrls,
    );
    _followingPosts = _editPostInList(
      _followingPosts,
      postId,
      newBody,
      tickers: tickers,
      tags: tags,
      topic: topic,
      clearTopic: clearTopic,
      tradeSetup: tradeSetup,
      clearTradeSetup: clearTradeSetup,
      linkPreview: linkPreview,
      clearLinkPreview: clearLinkPreview,
      attachment: attachment,
      clearAttachment: clearAttachment,
      poll: poll,
      clearPoll: clearPoll,
      sentiment: sentiment,
      clearSentiment: clearSentiment,
      quoted: quoted,
      clearQuoted: clearQuoted,
      videoUrl: videoUrl,
      clearVideoUrl: clearVideoUrl,
      audioAttachment: audioAttachment,
      clearAudioAttachment: clearAudioAttachment,
      replyAudience: replyAudience,
      scheduledFor: scheduledFor,
      clearScheduledFor: clearScheduledFor,
      contentWarning: contentWarning,
      clearContentWarning: clearContentWarning,
      isNfaDisclosed: isNfaDisclosed,
      imageUrls: imageUrls,
    );
    _signalPosts = _editPostInList(
      _signalPosts,
      postId,
      newBody,
      tickers: tickers,
      tags: tags,
      topic: topic,
      clearTopic: clearTopic,
      tradeSetup: tradeSetup,
      clearTradeSetup: clearTradeSetup,
      linkPreview: linkPreview,
      clearLinkPreview: clearLinkPreview,
      attachment: attachment,
      clearAttachment: clearAttachment,
      poll: poll,
      clearPoll: clearPoll,
      sentiment: sentiment,
      clearSentiment: clearSentiment,
      quoted: quoted,
      clearQuoted: clearQuoted,
      videoUrl: videoUrl,
      clearVideoUrl: clearVideoUrl,
      audioAttachment: audioAttachment,
      clearAudioAttachment: clearAudioAttachment,
      replyAudience: replyAudience,
      scheduledFor: scheduledFor,
      clearScheduledFor: clearScheduledFor,
      contentWarning: contentWarning,
      clearContentWarning: clearContentWarning,
      isNfaDisclosed: isNfaDisclosed,
      imageUrls: imageUrls,
    );
    _bookmarkedPosts = _editPostInList(
      _bookmarkedPosts,
      postId,
      newBody,
      tickers: tickers,
      tags: tags,
      topic: topic,
      clearTopic: clearTopic,
      tradeSetup: tradeSetup,
      clearTradeSetup: clearTradeSetup,
      linkPreview: linkPreview,
      clearLinkPreview: clearLinkPreview,
      attachment: attachment,
      clearAttachment: clearAttachment,
      poll: poll,
      clearPoll: clearPoll,
      sentiment: sentiment,
      clearSentiment: clearSentiment,
      quoted: quoted,
      clearQuoted: clearQuoted,
      videoUrl: videoUrl,
      clearVideoUrl: clearVideoUrl,
      audioAttachment: audioAttachment,
      clearAudioAttachment: clearAudioAttachment,
      replyAudience: replyAudience,
      scheduledFor: scheduledFor,
      clearScheduledFor: clearScheduledFor,
      contentWarning: contentWarning,
      clearContentWarning: clearContentWarning,
      isNfaDisclosed: isNfaDisclosed,
      imageUrls: imageUrls,
    );
    final CommunityPost? editedPost = _forYouPosts
        .where((post) => post.id == postId)
        .firstOrNull ??
        _bookmarkedPosts.where((post) => post.id == postId).firstOrNull;
    if (editedPost != null) {
      List<CommunityPost> replaceQuotedReference(List<CommunityPost> posts) =>
          posts
              .map(
                (post) => post.quoted?.id == postId
                    ? post.copyWith(quoted: editedPost)
                    : post,
              )
              .toList();
      _forYouPosts = replaceQuotedReference(_forYouPosts);
      _followingPosts = replaceQuotedReference(_followingPosts);
      _signalPosts = replaceQuotedReference(_signalPosts);
      _bookmarkedPosts = replaceQuotedReference(_bookmarkedPosts);
    }
    _schedulePersistCache();
    notifyListeners();

    final Set<String> linkedTickers = <String>{
      ...?tickers,
      if (tradeSetup?.ticker != null && tradeSetup!.ticker.isNotEmpty)
        tradeSetup.ticker,
      ...EntityTickerLinksRepository.extractTickers(newBody),
    };
    if (linkedTickers.isNotEmpty) {
      unawaited(
        EntityTickerLinksRepository.instance.recordLinks(
          entityType: 'community_post',
          entityId: postId,
          tickers: linkedTickers,
          contextSource: tradeSetup != null ? 'setup' : 'inline',
        ),
      );
    } else {
      unawaited(
        EntityTickerLinksRepository.instance.removeLinks(
          entityType: 'community_post',
          entityId: postId,
        ),
      );
    }
    _broadcastFeedEvent(
      event: feedBroadcastPostUpdatedEvent,
      payload: <String, dynamic>{
        'event_type': 'UPDATE',
        'id': postId,
        'author_id': actor,
      },
    );
  }

  Future<CommunityPost?> setPostVisibility(String postId, bool isPublic) async {
    RecordAccess.requireService();
    final existing = loadPostById(postId);
    if (existing == null) throw StateError('This post is no longer available.');
    final actor =
        SupabaseConfig.client?.auth.currentUser?.id ?? currentAuthor.id;
    if (existing.author.id != actor) {
      throw StateError('Only the author can change post visibility.');
    }
    if (SupabaseConfig.isConfigured) {
      await OwnedRecordWriter().update('community_posts', postId, {
        'is_public': isPublic,
        'visibility': isPublic ? 'public' : 'private',
      }, ownerColumn: 'author_id');
      _broadcastFeedEvent(
        event: isPublic
            ? feedBroadcastPostPublishedEvent
            : feedBroadcastPostDeletedEvent,
        payload: <String, dynamic>{
          'event_type': 'UPDATE',
          'id': postId,
          'author_id': actor,
          'is_public': isPublic,
          'moderation_status': existing.moderationStatus,
          'created_at': existing.createdAt.toUtc().toIso8601String(),
        },
      );
    }
    final updated = existing.copyWith(isPublic: isPublic);
    CommunityPost replace(CommunityPost post) =>
        post.id == postId ? updated : post;
    _forYouPosts = _forYouPosts.map(replace).toList();
    _followingPosts = _followingPosts.map(replace).toList();
    _signalPosts = _signalPosts.map(replace).toList();
    _bookmarkedPosts = _bookmarkedPosts.map(replace).toList();
    _schedulePersistCache();
    notifyListeners();
    return updated;
  }

  List<CommunityPost> _editPostInList(
    List<CommunityPost> list,
    String id,
    String newBody, {
    List<String>? tickers,
    List<String>? tags,
    String? topic,
    bool clearTopic = false,
    CommunityTradeSetup? tradeSetup,
    bool clearTradeSetup = false,
    CommunityLinkPreview? linkPreview,
    bool clearLinkPreview = false,
    AppWritingPostAttachment? attachment,
    bool clearAttachment = false,
    CommunityPoll? poll,
    bool clearPoll = false,
    CommunitySentiment? sentiment,
    bool clearSentiment = false,
    CommunityPost? quoted,
    bool clearQuoted = false,
    String? videoUrl,
    bool clearVideoUrl = false,
    CommunityAudioAttachment? audioAttachment,
    bool clearAudioAttachment = false,
    CommunityReplyAudience? replyAudience,
    DateTime? scheduledFor,
    bool clearScheduledFor = false,
    String? contentWarning,
    bool clearContentWarning = false,
    bool? isNfaDisclosed,
    List<String>? imageUrls,
  }) {
    return list.map((p) {
      if (p.id != id) return p;
      final bool isFutureSchedule =
          !clearScheduledFor &&
          (scheduledFor ?? p.scheduledFor)?.isAfter(DateTime.now()) == true;
      return p.copyWith(
        body: newBody,
        tickers: tickers,
        tags: tags,
        topic: topic,
        clearTopic: clearTopic,
        tradeSetup: tradeSetup,
        clearTradeSetup: clearTradeSetup,
        linkPreview: linkPreview,
        clearLinkPreview: clearLinkPreview,
        attachment: attachment,
        clearAttachment: clearAttachment,
        poll: poll,
        clearPoll: clearPoll,
        sentiment: sentiment,
        clearSentiment: clearSentiment,
        quoted: quoted,
        clearQuoted: clearQuoted,
        videoUrl: videoUrl,
        clearVideoUrl: clearVideoUrl,
        audioAttachment: audioAttachment,
        clearAudioAttachment: clearAudioAttachment,
        replyAudience: replyAudience,
        scheduledFor: scheduledFor,
        clearScheduledFor: clearScheduledFor,
        publishStatus: (scheduledFor != null || clearScheduledFor)
            ? (isFutureSchedule ? 'scheduled' : 'published')
            : null,
        contentWarning: contentWarning,
        clearContentWarning: clearContentWarning,
        isNfaDisclosed: isNfaDisclosed,
        imageUrls: imageUrls,
        isEdited: true,
        editedAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
    }).toList();
  }

  /// @backend POST /api/v1/community/posts/{postId}/pin
  /// Returns: { "is_pinned": bool }
  void pinPost(String postId) {
    _forYouPosts = _forYouPosts.map((p) {
      if (p.id != postId) return p;
      return p.copyWith(isPinned: !p.isPinned);
    }).toList();
    notifyListeners();
  }

  /// @backend POST /api/v1/community/posts/{postId}/vote
  /// Body: { "option_index": int }
  /// Returns: CommunityPoll JSON
  void votePoll(String postId, int optionIndex) {
    CommunityPoll? targetPoll;
    CommunityPollOption? chosenOption;
    bool removedVote = false;

    _forYouPosts = _forYouPosts.map((p) {
      if (p.id != postId || p.poll == null) return p;
      final poll = p.poll!;
      final updatedOptions = List<CommunityPollOption>.from(poll.options);
      if (optionIndex < 0 || optionIndex >= updatedOptions.length) return p;

      if (poll.allowMultiple) {
        final currentIndices = List<int>.from(poll.votedOptionIndices);
        final opt = updatedOptions[optionIndex];
        if (currentIndices.contains(optionIndex)) {
          removedVote = true;
          currentIndices.remove(optionIndex);
          updatedOptions[optionIndex] = opt.copyWith(
            votes: (opt.votes - 1).clamp(0, 999999),
          );
        } else {
          currentIndices.add(optionIndex);
          updatedOptions[optionIndex] = opt.copyWith(votes: opt.votes + 1);
        }
        final updatedPoll = poll.copyWith(
          options: updatedOptions,
          votedOptionIndices: currentIndices,
          votedOptionIndex: currentIndices.isEmpty
              ? null
              : currentIndices.first,
        );
        targetPoll = updatedPoll;
        chosenOption = opt;
        return p.copyWith(poll: updatedPoll);
      } else {
        if (poll.hasVoted) return p;
        final opt = updatedOptions[optionIndex];
        updatedOptions[optionIndex] = opt.copyWith(votes: opt.votes + 1);
        final updatedPoll = poll.copyWith(
          options: updatedOptions,
          votedOptionIndex: optionIndex,
          votedOptionIndices: [optionIndex],
        );
        targetPoll = updatedPoll;
        chosenOption = opt;
        return p.copyWith(poll: updatedPoll);
      }
    }).toList();

    if (targetPoll != null) {
      _followingPosts = _followingPosts.map((p) {
        if (p.id == postId) return p.copyWith(poll: targetPoll);
        return p;
      }).toList();
      _signalPosts = _signalPosts.map((p) {
        if (p.id == postId) return p.copyWith(poll: targetPoll);
        return p;
      }).toList();
    }
    _schedulePersistCache();
    notifyListeners();

    if (SupabaseConfig.isConfigured &&
        targetPoll != null &&
        chosenOption != null) {
      try {
        final client = SupabaseConfig.client!;
        final currentUserId = _resolveUserId();
        if (_isUuid(targetPoll!.id) && _isUuid(chosenOption!.id)) {
          if (removedVote) {
            unawaited(
              client
                  .from('community_poll_votes')
                  .delete()
                  .eq('poll_id', targetPoll!.id)
                  .eq('option_id', chosenOption!.id)
                  .eq('user_id', currentUserId)
                  .catchError((e) {
                    debugPrint('[CommunityRepository] unvotePoll error: $e');
                  }),
            );
          } else {
            unawaited(
              client
                  .from('community_poll_votes')
                  .upsert(
                    {
                      'poll_id': targetPoll!.id,
                      'option_id': chosenOption!.id,
                      'user_id': currentUserId,
                    },
                    onConflict: 'poll_id,option_id,user_id',
                  )
                  .catchError((e) {
                    debugPrint('[CommunityRepository] votePoll error: $e');
                  }),
            );
          }
        }
      } catch (e) {
        debugPrint('[CommunityRepository] votePoll error: $e');
      }
    }
  }

  /// Submits a batch of selected option indices for a multi-select poll.
  void votePollMultiple(String postId, List<int> optionIndices) {
    final Set<int> uniqueSorted = optionIndices.toSet();
    if (uniqueSorted.isEmpty) return;

    CommunityPoll? targetPoll;
    List<CommunityPollOption> chosenOptions = const <CommunityPollOption>[];
    Set<int> previousIndices = const <int>{};

    _forYouPosts = _forYouPosts.map((p) {
      if (p.id != postId || p.poll == null) return p;
      final poll = p.poll!;
      if (!poll.allowMultiple) return p;
      previousIndices = poll.votedOptionIndices.toSet();
      final validNext = uniqueSorted
          .where((idx) => idx >= 0 && idx < poll.options.length)
          .toList()
        ..sort();
      if (validNext.isEmpty) return p;
      final updatedOptions = List<CommunityPollOption>.from(poll.options);
      for (final oldIdx in previousIndices) {
        if (!validNext.contains(oldIdx) &&
            oldIdx >= 0 &&
            oldIdx < updatedOptions.length) {
          final opt = updatedOptions[oldIdx];
          updatedOptions[oldIdx] = opt.copyWith(
            votes: (opt.votes - 1).clamp(0, 999999),
          );
        }
      }
      for (final newIdx in validNext) {
        if (!previousIndices.contains(newIdx)) {
          final opt = updatedOptions[newIdx];
          updatedOptions[newIdx] = opt.copyWith(votes: opt.votes + 1);
        }
      }
      final updatedPoll = poll.copyWith(
        options: updatedOptions,
        votedOptionIndices: validNext,
        votedOptionIndex: validNext.first,
      );
      targetPoll = updatedPoll;
      chosenOptions = [for (final idx in validNext) updatedOptions[idx]];
      return p.copyWith(poll: updatedPoll);
    }).toList();

    if (targetPoll == null) return;
    _followingPosts = _followingPosts
        .map((p) => p.id == postId ? p.copyWith(poll: targetPoll) : p)
        .toList();
    _signalPosts = _signalPosts
        .map((p) => p.id == postId ? p.copyWith(poll: targetPoll) : p)
        .toList();
    _bookmarkedPosts = _bookmarkedPosts
        .map((p) => p.id == postId ? p.copyWith(poll: targetPoll) : p)
        .toList();
    _schedulePersistCache();
    notifyListeners();

    if (SupabaseConfig.isConfigured && _isUuid(targetPoll!.id)) {
      final client = SupabaseConfig.client!;
      final currentUserId = _resolveUserId();
      if (_isUuid(currentUserId)) {
        final rows = <Map<String, dynamic>>[
          for (final opt in chosenOptions)
            if (_isUuid(opt.id))
              <String, dynamic>{
                'poll_id': targetPoll!.id,
                'option_id': opt.id,
                'user_id': currentUserId,
              },
        ];
        if (rows.isNotEmpty) {
          unawaited(
            client
                .from('community_poll_votes')
                .upsert(rows, onConflict: 'poll_id,option_id,user_id')
                .catchError((e) {
                  debugPrint('[CommunityRepository] votePollMultiple error: $e');
                }),
          );
        }
      }
    }
  }

  /// @backend POST /api/v1/community/reports
  /// Body: { "target_id": String, "reason": String, "notes": String? }
  /// Returns: { "report_id": String, "status": "received" }
  void reportPost(
    String postId,
    CommunityReportReason reason, {
    String? notes,
  }) {
    throw StateError(
      'Moderation delivery is not connected. No report has been submitted.',
    );
  }

  /// @backend POST /api/v1/community/moderation/mute
  /// Body: { "user_id": String }
  /// Returns: { "muted": true }
  void muteUser(String userId) {
    _mutedUsers.add(userId);
    notifyListeners();
  }

  /// @backend POST /api/v1/community/moderation/unmute
  /// Body: { "user_id": String }
  /// Returns: { "muted": false }
  void unmuteUser(String userId) {
    _mutedUsers.remove(userId);
    notifyListeners();
  }

  /// @backend POST /api/v1/community/moderation/block
  /// Body: { "user_id": String }
  /// Returns: { "blocked": true }
  Future<void> blockUser(String userId) async {
    final priorOutgoing = Set<String>.from(_outgoingBlockedUserIds);
    _blockRefreshEpoch++;
    _outgoingBlockedUserIds.add(userId);
    _blockedUsers = {..._outgoingBlockedUserIds, ..._incomingBlockedUserIds};
    notifyListeners();

    if (SupabaseConfig.isConfigured && _isUuid(userId)) {
      final targetUserId = _resolveUserId();
      if (targetUserId.isEmpty && !CustomerDataPolicy.allowDemo) {
        _outgoingBlockedUserIds = priorOutgoing;
        _blockedUsers = {
          ..._outgoingBlockedUserIds,
          ..._incomingBlockedUserIds,
        };
        notifyListeners();
        throw StateError(
          'Cannot block user without an authenticated identity.',
        );
      }
      if (targetUserId.isNotEmpty) {
        try {
          final client = SupabaseConfig.client!;
          await client.from('blocks').upsert({
            'blocker_id': targetUserId,
            'blocked_id': userId,
          });
        } catch (e, stack) {
          debugPrint('[CommunityRepository] blockUser error: $e');
          _outgoingBlockedUserIds = priorOutgoing;
          _blockedUsers = {
            ..._outgoingBlockedUserIds,
            ..._incomingBlockedUserIds,
          };
          notifyListeners();
          Error.throwWithStackTrace(e, stack);
        }
      }
    }
  }

  /// @backend POST /api/v1/community/moderation/unblock
  /// Body: { "user_id": String }
  /// Returns: { "blocked": false }
  Future<void> unblockUser(String userId) async {
    final priorOutgoing = Set<String>.from(_outgoingBlockedUserIds);
    _blockRefreshEpoch++;
    _outgoingBlockedUserIds.remove(userId);
    // Unblocking an outgoing block must NOT erase an independent incoming block
    _blockedUsers = {..._outgoingBlockedUserIds, ..._incomingBlockedUserIds};
    notifyListeners();

    if (SupabaseConfig.isConfigured && _isUuid(userId)) {
      final targetUserId = _resolveUserId();
      if (targetUserId.isEmpty && !CustomerDataPolicy.allowDemo) {
        _outgoingBlockedUserIds = priorOutgoing;
        _blockedUsers = {
          ..._outgoingBlockedUserIds,
          ..._incomingBlockedUserIds,
        };
        notifyListeners();
        throw StateError(
          'Cannot unblock user without an authenticated identity.',
        );
      }
      if (targetUserId.isNotEmpty) {
        try {
          final client = SupabaseConfig.client!;
          await client
              .from('blocks')
              .delete()
              .eq('blocker_id', targetUserId)
              .eq('blocked_id', userId);
        } catch (e, stack) {
          debugPrint('[CommunityRepository] unblockUser error: $e');
          _outgoingBlockedUserIds = priorOutgoing;
          _blockedUsers = {
            ..._outgoingBlockedUserIds,
            ..._incomingBlockedUserIds,
          };
          notifyListeners();
          Error.throwWithStackTrace(e, stack);
        }
      }
    }
  }

  /// @backend GET /api/v1/community/posts/{postId}
  /// Returns: CommunityPost JSON
  CommunityPost? loadPostById(String postId) {
    final all = <CommunityPost>[
      ..._forYouPosts,
      ..._signalPosts,
      ..._followingPosts,
      ..._bookmarkedPosts,
    ];
    final String mappedId = switch (postId) {
      'post-101' => 'post_q1',
      'post-102' => 'post_a2',
      'post-103' => 'post_a1',
      'post-104' => 'post_nitish_1',
      'post-105' => 'post_a3',
      'post_1' => 'post_nitish_1',
      'post_2' => 'post_a1',
      'post_3' => 'post_a2',
      'post_4' => 'post_a3',
      'post_5' => 'post_p1',
      'post_6' => 'post_m1',
      _ => postId,
    };
    try {
      final found = all.firstWhere(
        (p) =>
            (p.id == postId || p.id == mappedId) &&
            (p.author.id == currentAuthor.id ||
                (p.isPublic && !p.isPendingApproval)),
      );
      if (_blockedUsers.contains(found.author.id)) {
        return null;
      }
      return found;
    } catch (_) {
      return null;
    }
  }

  /// Asynchronously fetches a post from Supabase if not present in the local cache.
  Future<CommunityPost?> fetchPostById(String postId) async {
    final cached = loadPostById(postId);
    if (!SupabaseConfig.isConfigured) return cached;
    try {
      final client = SupabaseConfig.client!;
      final dynamic res = await _runPostsSelect(
        client,
        (String cols) => client
            .from('community_posts')
            .select(cols)
            .eq('id', postId)
            .maybeSingle(),
      );
      if (res is Map<String, dynamic>) {
        final row = res;
        final authorProfile = row['profiles'] as Map<String, dynamic>?;
        final authorId = row['author_id']?.toString() ?? '';
        if (_blockedUsers.contains(authorId)) {
          return null;
        }
        final currentAuthId = SupabaseConfig.client?.auth.currentUser?.id;
        final moderationStatus =
            row['moderation_status']?.toString().toLowerCase() ?? 'approved';
        if (moderationStatus != 'approved' && authorId != currentAuthId) {
          return null;
        }
        if (row['is_public'] != true && authorId != currentAuthId) {
          return null;
        }
        final author = mapProfileToCommunityAuthor(
          authorId: authorId,
          authorProfile: authorProfile,
          isFollowing: _followedAuthorIds.contains(authorId),
        );
        CommunityTradeSetup? setup = _parseTradeSetupField(
          row['community_post_trade_setups'],
        );
        final List<String> imageUrls = <String>[];
        AppWritingPostAttachment? attachment;
        CommunityAudioAttachment? audioAttachment;
        final attachmentsList = row['community_post_attachments'];
        if (attachmentsList != null && attachmentsList is List) {
          for (final attItem in attachmentsList) {
            final attMap = attItem as Map<String, dynamic>;
            final kind = attMap['kind']?.toString() ?? '';
            final url = attMap['url']?.toString();
            final title = attMap['title']?.toString() ?? '';
            final refId = attMap['ref_id']?.toString() ?? '';
            if (kind == 'image') {
              var img = url ?? refId;
              if (img.isNotEmpty) {
                if (SupabaseConfig.isConfigured) {
                  try {
                    img = SupabaseStorageEgress.resolvePublicCdnUrl(
                      client: client,
                      bucket:
                          SupabaseStorageEgress.communityAttachments.bucketId,
                      ref: img,
                    );
                  } catch (_) {}
                }
                if (!imageUrls.contains(img)) {
                  imageUrls.add(img);
                }
              }
            } else if (kind == 'audio') {
              audioAttachment = _parseAudioAttachmentRow(
                client: client,
                url: url,
                title: title,
                refId: refId,
              );
            } else if (kind == 'note' ||
                kind == 'journal' ||
                kind == 'strategy' ||
                kind == 'manual' ||
                kind == 'document') {
              final linkKind = AppLinkKind.fromHost(kind) ?? AppLinkKind.note;
              attachment = AppWritingPostAttachment.manual(
                source: AppLinkRef(
                  kind: linkKind,
                  id: refId,
                  title: title,
                  subtitle: url,
                ),
                excerpt: title,
              );
            } else if (kind == 'chart_candles' && url != null) {
              try {
                final decoded = jsonDecode(url);
                if (decoded is List) {
                  final candles = <UiCandle>[];
                  for (final item in decoded) {
                    if (item is Map) {
                      final time = DateTime.tryParse('${item['time']}');
                      if (time != null) {
                        candles.add(
                          UiCandle(
                            time: time,
                            open: (item['open'] as num?)?.toDouble() ?? 0.0,
                            high: (item['high'] as num?)?.toDouble() ?? 0.0,
                            low: (item['low'] as num?)?.toDouble() ?? 0.0,
                            close: (item['close'] as num?)?.toDouble() ?? 0.0,
                            volume: (item['volume'] as num?)?.toDouble() ?? 0.0,
                          ),
                        );
                      }
                    }
                  }
                  if (candles.isNotEmpty && setup != null) {
                    setup = setup.copyWith(
                      candles: candles,
                      candlesFromImage:
                          title == 'Image-derived candles (approximate)',
                    );
                  }
                }
              } catch (_) {}
            }
          }
        }
        final Set<String> userVotedOptionIds = <String>{};
        final rawPoll = row['community_polls'];
        final String? fetchedPollId =
            (rawPoll is List && rawPoll.isNotEmpty && rawPoll.first is Map)
            ? (rawPoll.first as Map)['id']?.toString()
            : (rawPoll is Map ? rawPoll['id']?.toString() : null);
        if (fetchedPollId != null &&
            fetchedPollId.isNotEmpty &&
            currentAuthId != null &&
            currentAuthId.isNotEmpty) {
          try {
            final votesRes = await client
                .from('community_poll_votes')
                .select('option_id')
                .eq('poll_id', fetchedPollId)
                .eq('user_id', currentAuthId);
            for (final v in (votesRes as List).whereType<Map>()) {
              final oid = v['option_id']?.toString();
              if (oid != null && oid.isNotEmpty) userVotedOptionIds.add(oid);
            }
          } catch (_) {}
        }
        final CommunityPoll? poll = _parsePollField(
          rawPoll,
          userVotedOptionIds: userVotedOptionIds,
        );
        final ({String body, String? quotedId, String? videoUrl}) parsedBody =
            _extractQuotedPostRef(row['body'] as String? ?? '');
        final String? structuredQuotedId =
            row['quoted_post_id']?.toString().trim().isNotEmpty == true
            ? row['quoted_post_id'].toString().trim()
            : parsedBody.quotedId;
        CommunityPost? quotedPost;
        if (structuredQuotedId != null && structuredQuotedId.isNotEmpty) {
          quotedPost = findPost(structuredQuotedId);
          if (quotedPost == null && _isUuid(structuredQuotedId)) {
            final fetched = await _fetchMinimalQuotedPosts(client, <String>{
              structuredQuotedId,
            });
            quotedPost = fetched[structuredQuotedId];
          }
        }
        final String? structuredVideoUrl =
            row['video_url']?.toString().trim().isNotEmpty == true
            ? row['video_url'].toString().trim()
            : parsedBody.videoUrl;
        final DateTime createdAt =
            DateTime.tryParse(row['created_at']?.toString() ?? '') ??
            DateTime.now();
        final DateTime? updatedAt = DateTime.tryParse(
          row['updated_at']?.toString() ?? '',
        );
        final post = CommunityPost(
          id: postId,
          author: author,
          body: parsedBody.body,
          createdAt: createdAt,
          updatedAt: updatedAt,
          isPinned: row['is_pinned'] as bool? ?? false,
          isPublic: row['is_public'] as bool? ?? false,
          tickers:
              (row['tickers'] as List?)?.map((e) => e.toString()).toList() ??
              const [],
          tags:
              (row['tags'] as List?)?.map((e) => e.toString()).toList() ??
              const [],
          topic: row['topic']?.toString().trim().isNotEmpty == true
              ? row['topic'].toString().trim()
              : null,
          tradeSetup: setup,
          linkPreview: CommunityLinkPreview.fromJson(row['link_preview']),
          imageUrl: imageUrls.isNotEmpty ? imageUrls.first : null,
          imageUrls: imageUrls,
          audioAttachment: audioAttachment,
          videoUrl: structuredVideoUrl,
          quotedDiscussionId:
              row['quoted_discussion_id']?.toString().trim().isNotEmpty == true
              ? row['quoted_discussion_id'].toString().trim()
              : null,
          quotedDiscussionReplyId:
              row['quoted_discussion_reply_id']?.toString().trim().isNotEmpty ==
                  true
              ? row['quoted_discussion_reply_id'].toString().trim()
              : null,
          promotedDiscussionId:
              row['promoted_discussion_id']?.toString().trim().isNotEmpty ==
                  true
              ? row['promoted_discussion_id'].toString().trim()
              : null,
          sentiment: _parseSentimentField(row['sentiment']),
          replyAudience: _parseReplyAudienceField(row['reply_audience']),
          scheduledFor: DateTime.tryParse(
            row['scheduled_for']?.toString() ?? '',
          ),
          publishStatus:
              row['publish_status']?.toString().trim().isNotEmpty == true
              ? row['publish_status'].toString().trim()
              : 'published',
          contentWarning:
              row['content_warning']?.toString().trim().isNotEmpty == true
              ? row['content_warning'].toString().trim()
              : null,
          isNfaDisclosed: row['is_nfa_disclosed'] == true,
          threadRootId: row['thread_root_id']?.toString(),
          threadPosition: (row['thread_position'] as num?)?.toInt() ?? 0,
          isEdited:
              updatedAt != null &&
              updatedAt.difference(createdAt).inSeconds > 15,
          editedAt:
              updatedAt != null &&
                  updatedAt.difference(createdAt).inSeconds > 15
              ? updatedAt
              : null,
          attachment: attachment,
          poll: poll,
          quoted: quotedPost,
          likes: (row['likes_count'] as num?)?.toInt() ?? 0,
          comments: (row['comments_count'] as num?)?.toInt() ?? 0,
          reposts: (row['reposts_count'] as num?)?.toInt() ?? 0,
          views: (row['views_count'] as num?)?.toInt() ?? 0,
          moderationStatus: row['moderation_status']?.toString() ?? 'approved',
        );
        final hydratedList = <CommunityPost>[post];
        await _hydrateQuotedDiscussions(hydratedList);
        final hydratedPost = hydratedList.first;
        final existingIndex = _forYouPosts.indexWhere(
          (p) => p.id == hydratedPost.id,
        );
        if (existingIndex >= 0) {
          _forYouPosts[existingIndex] = hydratedPost;
        } else {
          _forYouPosts.insert(0, hydratedPost);
        }
        notifyListeners();
        return hydratedPost;
      }
    } catch (e) {
      debugPrint('[CommunityRepository] fetchPostById error: $e');
    }
    return null;
  }

  /// Hydrates embedded [CommunityPost.quotedDiscussion] summaries for a batch
  /// of loaded posts in a single deduplicated repository lookup so linked
  /// Topic Discussion cards stay attached across page reloads, cache restores,
  /// and cold starts on both web and native apps.
  Future<void> _hydrateQuotedDiscussions(List<CommunityPost> posts) async {
    if (posts.isEmpty) return;
    final Set<String> neededDiscussionIds = <String>{};
    final Set<String> neededReplyIds = <String>{};
    final Map<int, CommunityDiscussionSummary> preservedSummaries =
        <int, CommunityDiscussionSummary>{};

    for (int i = 0; i < posts.length; i++) {
      final post = posts[i];
      final String? discId = post.quotedDiscussionId?.trim();
      if (discId == null || discId.isEmpty) continue;
      final existing = findPost(post.id)?.quotedDiscussion;
      if (existing != null && existing.id == discId) {
        preservedSummaries[i] = existing;
      }
      if (post.quotedDiscussion == null && _isUuid(discId)) {
        neededDiscussionIds.add(discId);
      }
      final String? replyId = post.quotedDiscussionReplyId?.trim();
      if (replyId != null && replyId.isNotEmpty && _isUuid(replyId)) {
        neededReplyIds.add(replyId);
      }
    }

    Map<String, CommunityDiscussion> fetchedDiscussions =
        const <String, CommunityDiscussion>{};
    Map<String, CommunityDiscussionReply> fetchedReplies =
        const <String, CommunityDiscussionReply>{};

    if (neededDiscussionIds.isNotEmpty) {
      try {
        final discRepo = CommunityDiscussionsRepositoryScope.ensureActive(
          autoFetch: false,
        );
        fetchedDiscussions = await discRepo.fetchDiscussionsByIds(
          neededDiscussionIds,
        );
        if (neededReplyIds.isNotEmpty) {
          fetchedReplies = await discRepo.fetchRepliesByIds(neededReplyIds);
        }
      } catch (e) {
        debugPrint(
          '[CommunityRepository] _hydrateQuotedDiscussions error: $e',
        );
      }
    }

    for (int i = 0; i < posts.length; i++) {
      final post = posts[i];
      if (post.quotedDiscussion != null) continue;
      final String? discId = post.quotedDiscussionId?.trim();
      if (discId == null || discId.isEmpty) continue;
      final disc =
          fetchedDiscussions[discId] ??
          CommunityDiscussionsRepositoryScope.active?.findById(discId);
      if (disc != null) {
        final String? replyId = post.quotedDiscussionReplyId?.trim();
        final CommunityDiscussionReply? reply =
            (replyId != null && replyId.isNotEmpty)
            ? fetchedReplies[replyId]
            : null;
        posts[i] = post.copyWith(
          quotedDiscussion: disc.toSummary(quotedReply: reply),
        );
      } else if (preservedSummaries.containsKey(i)) {
        posts[i] = post.copyWith(quotedDiscussion: preservedSummaries[i]);
      }
    }
  }

  /// Returns true when [postId] has already been recorded as viewed in this
  /// session or hydrated from persistent cache.
  bool hasViewedPost(String postId) => _viewedPostIds.contains(postId.trim());

  void _incrementPostViewsInPlace(List<CommunityPost> list, String postId) {
    for (int i = 0; i < list.length; i++) {
      final CommunityPost p = list[i];
      if (p.id == postId) {
        list[i] = p.copyWith(views: p.views + 1);
        return;
      }
    }
  }

  /// Records a view for the given post. Deduplicated across cold restarts via
  /// `StaleCacheStore` and flushed in batches via `increment_post_views_batch`
  /// to eliminate per-card RPC storms and log ingestion on scroll/reopen.
  ///
  /// Pass [notify] as `false` during passive feed scrolling so mounting cards
  /// do not trigger full-feed rebuilds or per-card local storage writes.
  Future<void> recordView(String postId, {bool notify = true}) async {
    final normalizedId = postId.trim();
    if (normalizedId.isEmpty) return;
    if (_viewedPostIds.contains(normalizedId)) return;

    final existing = loadPostById(normalizedId);
    if (existing == null && !SupabaseConfig.isConfigured) {
      return;
    }
    if (existing != null &&
        existing.moderationStatus.isNotEmpty &&
        existing.moderationStatus != 'approved' &&
        existing.author.id != _resolveUserId()) {
      return;
    }

    _viewedPostIds.add(normalizedId);

    _incrementPostViewsInPlace(_forYouPosts, normalizedId);
    _incrementPostViewsInPlace(_signalPosts, normalizedId);
    _incrementPostViewsInPlace(_followingPosts, normalizedId);
    _incrementPostViewsInPlace(_bookmarkedPosts, normalizedId);

    _insightsByPost.remove(normalizedId);
    if (notify) {
      scheduleMicrotask(() {
        if (!_disposed) notifyListeners();
      });
    }

    if (_isUuid(normalizedId)) {
      _pendingViewFlushIds.add(normalizedId);
      if (notify) {
        await StaleCacheStore.addToRecentIdSet(
          _viewedPostsNamespace,
          <String>[normalizedId],
          actor: _resolveUserId(),
        );
      } else {
        _pendingViewedCacheIds.add(normalizedId);
      }
      if (SupabaseConfig.isConfigured) {
        if (_pendingViewFlushIds.length >= 15) {
          _viewFlushTimer?.cancel();
          _viewFlushTimer = null;
          unawaited(_flushPendingViews());
        } else {
          _viewFlushTimer ??= Timer(const Duration(seconds: 3), () {
            _viewFlushTimer = null;
            unawaited(_flushPendingViews());
          });
        }
      }
    }
  }

  /// Sends queued unique post views in a single batched RPC call
  /// (`increment_post_views_batch`) with graceful fallback when the migration
  /// has not yet been applied.
  Future<void> _flushPendingViews() async {
    if (_pendingViewedCacheIds.isNotEmpty) {
      final List<String> viewedBatch = _pendingViewedCacheIds.toList();
      _pendingViewedCacheIds.clear();
      await StaleCacheStore.addToRecentIdSet(
        _viewedPostsNamespace,
        viewedBatch,
        actor: _resolveUserId(),
      );
    }
    if (_pendingViewFlushIds.isEmpty || !SupabaseConfig.isConfigured) return;
    final client = SupabaseConfig.client;
    if (client == null || client.auth.currentUser == null) {
      _pendingViewFlushIds.clear();
      return;
    }
    final List<String> batch = _pendingViewFlushIds.take(30).toList();
    _pendingViewFlushIds.removeAll(batch);
    if (batch.isEmpty) return;

    try {
      await client.rpc(
        'increment_post_views_batch',
        params: <String, dynamic>{'p_post_ids': batch},
      );
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202' && error.code != '42883') {
        debugPrint('[CommunityRepository] _flushPendingViews error: $error');
        return;
      }
      // Fallback for pre-migration environments: flush at most 5 per cycle.
      for (final String postId in batch.take(5)) {
        try {
          await client.rpc(
            'increment_post_views',
            params: <String, dynamic>{'p_post_id': postId},
          );
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('[CommunityRepository] _flushPendingViews error: $e');
    }
  }

  /// Records that a trader tapped into the detail / full thread of a post.
  void recordDetailExpand(String postId) {
    if (postId.trim().isEmpty) return;
    _detailExpandsByPost[postId] = (_detailExpandsByPost[postId] ?? 0) + 1;
    _insightsByPost.remove(postId);
  }

  /// Records a visit to the author's profile from this post.
  void recordProfileVisit(String postId) {
    if (postId.trim().isEmpty) return;
    _profileVisitsByPost[postId] = (_profileVisitsByPost[postId] ?? 0) + 1;
    _insightsByPost.remove(postId);
  }

  /// Records a link, ticker, attachment, or trade setup click from this post.
  void recordLinkClick(String postId) {
    if (postId.trim().isEmpty) return;
    _linkClicksByPost[postId] = (_linkClicksByPost[postId] ?? 0) + 1;
    _insightsByPost.remove(postId);
  }

  /// Returns the recorded outbound share count for [postId].
  int shareCountFor(String postId) => _sharesByPost[postId] ?? 0;

  /// Records an outbound share (via DM or external app) from this post.
  void recordShare(String postId) {
    if (postId.trim().isEmpty) return;
    _sharesByPost[postId] = (_sharesByPost[postId] ?? 0) + 1;
    _insightsByPost.remove(postId);
    WorkspacePostService.instance.recordShare(postId);
    scheduleMicrotask(() {
      if (!_disposed) notifyListeners();
    });
  }

  /// @backend GET /api/v1/community/posts/{postId}/insights
  /// Returns: CommunityPostInsights JSON
  CommunityPostInsights getPostInsights(String postId, {CommunityPost? post}) {
    final effectivePost = post ?? loadPostById(postId);
    if (effectivePost == null) {
      return CommunityPostInsights(
        postId: postId,
        impressions: 0,
        engagements: 0,
        detailExpands: 0,
        profileVisits: 0,
        linkClicks: 0,
        shares: 0,
      );
    }

    final int likes = effectivePost.likes;
    final int comments = effectivePost.comments;
    final int reposts = effectivePost.reposts;
    final int saves = effectivePost.bookmarked ? 1 : 0;
    final int totalEngagements = likes + comments + reposts + saves;

    // Impressions: reach in trader feeds. Logically must always exceed engagements.
    final int rawViews = effectivePost.views;
    final int impressions = rawViews > 0
        ? (rawViews >= totalEngagements ? rawViews : totalEngagements + 6)
        : (totalEngagements > 0 ? (totalEngagements * 4 + 14) : 1);

    final int detailExpands =
        _detailExpandsByPost[postId] ??
        (comments + (likes > 0 ? (likes / 2).ceil() : 0));

    final int profileVisits =
        _profileVisitsByPost[postId] ?? (likes > 0 ? (likes * 0.35).ceil() : 0);

    final bool hasAttachments =
        effectivePost.tradeSetup != null ||
        effectivePost.imageUrls.isNotEmpty ||
        effectivePost.attachment != null ||
        effectivePost.tickers.isNotEmpty ||
        effectivePost.tags.isNotEmpty;

    final int linkClicks =
        _linkClicksByPost[postId] ??
        (hasAttachments ? (likes > 0 ? (likes * 0.6).ceil() : 1) : 0);

    final int shares = reposts + (_sharesByPost[postId] ?? 0);

    final insights = CommunityPostInsights(
      postId: postId,
      impressions: impressions,
      engagements: totalEngagements,
      detailExpands: detailExpands,
      profileVisits: profileVisits,
      linkClicks: linkClicks,
      shares: shares,
    );
    _insightsByPost[postId] = insights;
    return insights;
  }

  /// @backend GET /api/v1/community/search
  /// Query: q=..., category=...
  /// Returns: `List<CommunityPost>` JSON
  List<CommunityPost> searchPosts(String query, {String? category}) {
    if (query.trim().isEmpty) return forYouPosts;
    final q = query.toLowerCase();
    return forYouPosts.where((p) {
      final matchesText =
          p.body.toLowerCase().contains(q) ||
          p.author.displayName.toLowerCase().contains(q) ||
          p.author.handle.toLowerCase().contains(q) ||
          p.tickers.any((t) => t.toLowerCase().contains(q)) ||
          p.tags.any((t) => t.toLowerCase().contains(q));
      if (!matchesText) return false;
      if (category != null && category != 'All') {
        final c = category.toLowerCase();
        return p.tags.any((t) => t.toLowerCase().contains(c)) ||
            p.body.toLowerCase().contains(c);
      }
      return true;
    }).toList();
  }

  /// @backend GET /api/v1/community/search/users
  /// Query: q=...
  /// Returns: `List<CommunityAuthor>` JSON
  List<CommunityAuthor> searchUsers(String query) {
    if (query.trim().isEmpty) return _suggestedTraders;
    final q = query.toLowerCase();
    final all = <CommunityAuthor>[
      if (!CustomerDataPolicy.allowDemo) ...{
        for (final post in _forYouPosts) post.author,
      },
      if (CustomerDataPolicy.allowDemo) ...[
        _alexVance,
        _marcoSilva,
        _elenaRostova,
        _priyaSharma,
        _alphajournalWire,
        _arisThorne,
        _rajeshPatel,
        _sarahWong,
      ],
    ];
    final authorsById = <String, CommunityAuthor>{
      for (final author in all) author.id: author,
      for (final author in allKnownAuthors) author.id: author,
    };
    return authorsById.values.map((author) => _transformAuthor(author)).where((
      a,
    ) {
      if (_blockedUsers.contains(a.id)) return false;
      return a.displayName.toLowerCase().contains(q) ||
          a.handle.toLowerCase().contains(q) ||
          (a.tradingStyle?.toLowerCase().contains(q) ?? false);
    }).toList();
  }

  /// @backend GET /api/v1/community/tags/{hashtag}/posts
  /// Returns: `List<CommunityPost>` JSON
  List<CommunityPost> fetchHashtagPosts(String hashtag) {
    final clean = hashtag
        .replaceAll('#', '')
        .replaceAll('\$', '')
        .toLowerCase();
    return _forYouPosts.where((p) {
      return p.tickers.any((t) => t.toLowerCase() == clean) ||
          p.tags.any((t) => t.toLowerCase() == clean) ||
          p.body.toLowerCase().contains(clean);
    }).toList();
  }

  /// Custom sub-tabs management
  void addCustomFeedTab(String label) {
    if (label.trim().isEmpty || _customFeedTabs.contains(label.trim())) return;
    _customFeedTabs.add(label.trim());
    notifyListeners();
  }

  void removeCustomFeedTab(String label) {
    _customFeedTabs.remove(label);
    notifyListeners();
  }

  void reorderCustomFeedTabs(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _customFeedTabs.length) return;
    if (newIndex < 0 || newIndex > _customFeedTabs.length) return;
    if (oldIndex < newIndex) newIndex -= 1;
    final String item = _customFeedTabs.removeAt(oldIndex);
    _customFeedTabs.insert(newIndex, item);
    notifyListeners();
  }

  /// @backend GET /api/v1/community/inbox/{peerId}/messages
  /// Returns: `List<CommunityChatMessage>` JSON
  List<CommunityChatMessage> messagesForConversation(String conversationId) {
    return _messagesByConversation[conversationId] ??
        const <CommunityChatMessage>[];
  }

  /// @backend POST /api/v1/community/inbox/{peerId}/messages
  /// Body: { "text": String, "shared_post_id": String? }
  /// Returns: CommunityChatMessage JSON
  void sendDirectMessage(
    String peerId,
    String text, {
    CommunityPost? sharedPost,
  }) {
    final peer = authorById(peerId);
    if (peer == null) return;
    final msg = CommunityChatMessage(
      id: 'msg_${DateTime.now().millisecondsSinceEpoch}',
      senderId: _alexVance.id,
      text: text,
      sentAt: DateTime.now(),
      isMine: true,
      sharedPost: sharedPost,
    );
    final convId = 'conv_$peerId';
    final existingMsgs = List<CommunityChatMessage>.from(
      _messagesByConversation[convId] ?? [],
    );
    existingMsgs.add(msg);
    _messagesByConversation[convId] = existingMsgs;

    // Update or insert conversation item
    final convIndex = _conversations.indexWhere((c) => c.peer.id == peerId);
    final updatedConv = CommunityConversation(
      id: convId,
      peer: peer,
      lastMessage: text.isNotEmpty ? text : 'Shared a trade setup',
      updatedAt: DateTime.now(),
      unreadCount: 0,
    );
    if (convIndex >= 0) {
      _conversations[convIndex] = updatedConv;
    } else {
      _conversations.insert(0, updatedConv);
    }
    notifyListeners();
  }

  void dismissPushNotificationsPrompt() {
    _pushNotificationsPromptVisible = false;
    notifyListeners();
  }

  /// Delta-fetches only notifications created after the newest cached item.
  /// Falls back to [fetchNotificationsFromSupabase] on cold cache.
  Future<void> fetchNewNotificationsFromSupabase() async {
    if (!SupabaseConfig.isConfigured || _disposed) return;
    final targetUserId = _resolveUserId();
    if (targetUserId.isEmpty) return;
    if (_notifications.isEmpty) {
      await fetchNotificationsFromSupabase();
      return;
    }
    DateTime? newestAt;
    for (final n in _notifications) {
      final utc = n.createdAt.toUtc();
      if (newestAt == null || utc.isAfter(newestAt)) {
        newestAt = utc;
      }
    }
    if (newestAt == null) {
      await fetchNotificationsFromSupabase();
      return;
    }
    try {
      final client = SupabaseConfig.client!;
      final rows = await _selectNotificationRows(
        client,
        targetUserId: targetUserId,
        createdAfterIso: newestAt.toIso8601String(),
        limit: 30,
      );
      if (rows.isEmpty || _disposed) return;

      final items = await _mapNotificationRows(client, rows);
      if (items.isEmpty || _disposed) return;
      final existingIds = _notifications.map((n) => n.id).toSet();
      final fresh = items
          .where((item) => item.id.isNotEmpty && !existingIds.contains(item.id))
          .toList(growable: false);
      if (fresh.isNotEmpty) {
        _notifications = <CommunityNotificationItem>[
          ...fresh,
          ..._notifications,
        ].take(60).toList();
        _schedulePersistCache();
        notifyListeners();
      }
    } catch (e) {
      debugPrint(
        '[CommunityRepository] fetchNewNotificationsFromSupabase error: $e',
      );
    }
  }

  Future<List<CommunityNotificationItem>> _mapNotificationRows(
    SupabaseClient client,
    List<Map<String, dynamic>> rows,
  ) async {
    final actorIds = rows
        .map((row) => row['actor_id']?.toString())
        .whereType<String>()
        .where((id) => id.isNotEmpty)
        .toSet();

    final Map<String, CommunityAuthor> actorMap = {};
    final Set<String> uncachedActorIds = <String>{};
    for (final id in actorIds) {
      final cached = _findCachedAuthor(id);
      if (cached != null) {
        actorMap[id] = cached;
      } else {
        uncachedActorIds.add(id);
      }
    }
    if (uncachedActorIds.isNotEmpty) {
      try {
        final profRes = await client
            .from('profiles')
            .select(
              'id, handle, display_name, avatar_url, role, verified, subscription_tier',
            )
            .inFilter('id', uncachedActorIds.toList());
        for (final raw in profRes as List) {
          final p = raw as Map<String, dynamic>;
          final id = p['id']?.toString() ?? '';
          final rawHandle = p['handle']?.toString() ?? 'trader';
          final handle = rawHandle.startsWith('@')
              ? rawHandle.substring(1)
              : rawHandle;
          final subTier =
              (p['subscription_tier'] as String?)?.toLowerCase().trim() ??
              'free';
          actorMap[id] = CommunityAuthor(
            id: id,
            handle: handle,
            displayName: p['display_name']?.toString() ?? handle,
            avatarUrl: _resolveAvatarUrl(p['avatar_url']?.toString()),
            userRole: _parseUserRole(p['role']?.toString()),
            verified: p['verified'] as bool? ?? false,
            subscriptionTier: subTier,
            tier: AppTokens.parseTier(subTier),
          );
        }
      } catch (_) {}
    }

    final List<CommunityNotificationItem> items = [];
    for (final row in rows) {
      final actorId = row['actor_id']?.toString();
      final actor = actorId != null ? actorMap[actorId] : null;

      final typeStr =
          (row['type'] ?? row['category'])?.toString().toLowerCase() ??
          'system';
      final type = CommunityNotificationType.fromWire(typeStr);

      final data = row['data'] as Map<String, dynamic>? ?? const {};
      final postId = data['post_id']?.toString();
      final postImage =
          row['image_url']?.toString() ?? data['post_image']?.toString();
      final isFollowingBack =
          actor != null && _followedAuthorIds.contains(actor.id);
      final bool isRead =
          row['read'] == true ||
          row['is_read'] == true ||
          row['read_at'] != null;
      final rawSecondary = row['secondary_actor_ids'];
      final secondaryIds = rawSecondary is List
          ? rawSecondary
              .map((e) => e.toString())
              .where((s) => s.isNotEmpty)
              .toList(growable: false)
          : const <String>[];
      final secondaryAvatars = secondaryIds
          .map((id) => actorMap[id]?.avatarUrl)
          .whereType<String>()
          .where((u) => u.isNotEmpty)
          .take(2)
          .toList(growable: false);

      items.add(
        CommunityNotificationItem(
          id: row['id']?.toString() ?? '',
          actor: actor,
          type: type,
          rawType: typeStr,
          category: row['category']?.toString(),
          createdAt:
              DateTime.tryParse(row['created_at']?.toString() ?? '') ??
              DateTime.now(),
          title: row['title']?.toString(),
          body: row['body']?.toString(),
          postSnippet: data['post_snippet']?.toString(),
          postId: postId,
          postImageUrl: data['post_image']?.toString(),
          targetKind: row['target_kind']?.toString(),
          targetId: row['target_id']?.toString(),
          deepLink: row['deep_link']?.toString(),
          groupKey: row['group_key']?.toString(),
          actorCount: (row['actor_count'] as num?)?.toInt().clamp(1, 9999) ?? 1,
          secondaryActorIds: secondaryIds,
          secondaryAvatarUrls: secondaryAvatars,
          imageUrl: postImage,
          priority: row['priority']?.toString(),
          archivedAt: DateTime.tryParse(row['archived_at']?.toString() ?? ''),
          data: data,
          read: isRead,
          isFollowingBack: isFollowingBack,
        ),
      );
    }
    return items;
  }

  Future<List<Map<String, dynamic>>> _selectNotificationRows(
    SupabaseClient client, {
    required String targetUserId,
    String? createdAfterIso,
    String? createdBeforeIso,
    int limit = 50,
  }) async {
    try {
      var query = client
          .from('notifications')
          .select(_notificationSelectColumnsV2)
          .eq('user_id', targetUserId)
          .isFilter('archived_at', null);
      if (createdAfterIso != null) {
        query = query.gt('created_at', createdAfterIso);
      }
      if (createdBeforeIso != null) {
        query = query.lt('created_at', createdBeforeIso);
      }
      final res = await query
          .order('created_at', ascending: false)
          .limit(limit);
      return (res as List).whereType<Map<String, dynamic>>().toList();
    } on PostgrestException catch (error) {
      if (error.code != '42703' && error.code != 'PGRST204') rethrow;
      var fallback = client
          .from('notifications')
          .select(_notificationSelectColumns)
          .eq('user_id', targetUserId);
      if (createdAfterIso != null) {
        fallback = fallback.gt('created_at', createdAfterIso);
      }
      if (createdBeforeIso != null) {
        fallback = fallback.lt('created_at', createdBeforeIso);
      }
      final res = await fallback
          .order('created_at', ascending: false)
          .limit(limit);
      return (res as List).whereType<Map<String, dynamic>>().toList();
    }
  }

  Future<void> fetchNotificationsFromSupabase() async {
    if (!SupabaseConfig.isConfigured) return;
    try {
      final client = SupabaseConfig.client!;
      final targetUserId = _resolveUserId();
      if (targetUserId.isEmpty) return;

      final rows = await _selectNotificationRows(
        client,
        targetUserId: targetUserId,
        limit: 50,
      );
      final items = await _mapNotificationRows(client, rows);
      if (_disposed) return;

      _notificationsHasMore = rows.length >= 50;
      _notifications = items;
      _schedulePersistCache();
      notifyListeners();
    } catch (e) {
      debugPrint(
        '[CommunityRepository] fetchNotificationsFromSupabase error: $e',
      );
    }
  }

  Future<void> loadMoreNotifications({int pageSize = 40}) async {
    if (!SupabaseConfig.isConfigured ||
        _disposed ||
        _loadingMoreNotifications ||
        !_notificationsHasMore ||
        _notifications.isEmpty) {
      return;
    }
    final targetUserId = _resolveUserId();
    if (targetUserId.isEmpty) return;
    _loadingMoreNotifications = true;
    notifyListeners();
    try {
      final oldest = _notifications.last.createdAt.toUtc().toIso8601String();
      final client = SupabaseConfig.client!;
      final rows = await _selectNotificationRows(
        client,
        targetUserId: targetUserId,
        createdBeforeIso: oldest,
        limit: pageSize,
      );
      if (_disposed) return;
      _notificationsHasMore = rows.length >= pageSize;
      if (rows.isNotEmpty) {
        final mapped = await _mapNotificationRows(client, rows);
        final existing = _notifications.map((n) => n.id).toSet();
        final fresh = mapped
            .where((n) => n.id.isNotEmpty && !existing.contains(n.id))
            .toList(growable: false);
        if (fresh.isNotEmpty) {
          _notifications = <CommunityNotificationItem>[
            ..._notifications,
            ...fresh,
          ];
          _schedulePersistCache();
        }
      }
    } catch (e) {
      debugPrint('[CommunityRepository] loadMoreNotifications error: $e');
    } finally {
      _loadingMoreNotifications = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Ensures the realtime notifications subscription is active for the
  /// current signed-in user, re-attaching if the channel was dropped or if
  /// the authenticated account changed.
  void ensureRealtimeNotificationsSubscribed() {
    if (_disposed || !SupabaseConfig.isConfigured) return;
    final targetUserId = _resolveUserId();
    if (!_isUuid(targetUserId)) return;
    if (_notificationsChannel != null &&
        _notificationsSubscribedUserId == targetUserId) {
      return;
    }
    final old = _notificationsChannel;
    _notificationsChannel = null;
    _notificationsSubscribedUserId = null;
    if (old != null) {
      final client = SupabaseConfig.client;
      if (client != null) {
        unawaited(client.removeChannel(old).catchError((_) => ''));
      }
    }
    subscribeToRealtimeNotifications();
  }

  CommunityAuthor? _findCachedAuthorById(String actorId) {
    if (actorId.isEmpty) return null;
    for (final p in _forYouPosts) {
      if (p.author.id == actorId) return p.author;
    }
    for (final p in _followingPosts) {
      if (p.author.id == actorId) return p.author;
    }
    for (final n in _notifications) {
      if (n.actor?.id == actorId) return n.actor;
    }
    return null;
  }

  void subscribeToRealtimeNotifications() {
    if (_disposed || !SupabaseConfig.isConfigured) return;
    try {
      final client = SupabaseConfig.client;
      if (client == null) return;
      final targetUserId = _resolveUserId();
      if (!_isUuid(targetUserId)) return;
      if (_notificationsChannel != null &&
          _notificationsSubscribedUserId == targetUserId) {
        return;
      }
      final previous = _notificationsChannel;
      if (previous != null) {
        _notificationsChannel = null;
        _notificationsSubscribedUserId = null;
        unawaited(client.removeChannel(previous).catchError((_) => ''));
      }

      _notificationsSubscribedUserId = targetUserId;
      final channel = client
          .channel('public:notifications:$targetUserId')
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'notifications',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'user_id',
              value: targetUserId,
            ),
            callback: (payload) async {
              final newRow = payload.newRecord;
              if (newRow.isEmpty) return;
              // Ignore rows already created as archived.
              if (newRow['archived_at'] != null) return;

              CommunityAuthor? actor;
              final actorId = newRow['actor_id']?.toString();
              if (actorId != null && actorId.isNotEmpty) {
                try {
                  final p = await client
                      .from('profiles')
                      .select(
                        'id, handle, display_name, avatar_url, role, verified, subscription_tier',
                      )
                      .eq('id', actorId)
                      .maybeSingle();
                  if (p != null) {
                    final subTier =
                        (p['subscription_tier'] as String?)
                            ?.toLowerCase()
                            .trim() ??
                        'free';
                    actor = CommunityAuthor(
                      id: p['id']?.toString() ?? '',
                      handle: p['handle']?.toString() ?? 'trader',
                      displayName: p['display_name']?.toString() ?? 'Trader',
                      avatarUrl: _resolveAvatarUrl(p['avatar_url']?.toString()),
                      userRole: _parseUserRole(p['role']?.toString()),
                      verified: p['verified'] as bool? ?? false,
                      subscriptionTier: subTier,
                      tier: AppTokens.parseTier(subTier),
                    );
                  }
                } catch (_) {}
                actor ??= _findCachedAuthorById(actorId);
              }
              if (_disposed) return;

              final typeStr =
                  newRow['type']?.toString().toLowerCase() ?? 'system';
              final type = CommunityNotificationType.fromWire(typeStr);

              final data = newRow['data'] as Map<String, dynamic>? ?? const {};
              final item = CommunityNotificationItem(
                id: newRow['id']?.toString() ?? const Uuid().v4(),
                actor: actor,
                type: type,
                rawType: typeStr,
                category: newRow['category']?.toString(),
                createdAt:
                    DateTime.tryParse(newRow['created_at']?.toString() ?? '') ??
                    DateTime.now(),
                title: newRow['title']?.toString(),
                body: newRow['body']?.toString(),
                postSnippet: data['post_snippet']?.toString(),
                postId: data['post_id']?.toString(),
                postImageUrl: data['post_image']?.toString(),
                targetKind: newRow['target_kind']?.toString(),
                targetId: newRow['target_id']?.toString(),
                deepLink: newRow['deep_link']?.toString(),
                groupKey: newRow['group_key']?.toString(),
                actorCount:
                    (newRow['actor_count'] as num?)?.toInt().clamp(1, 9999) ??
                    1,
                imageUrl:
                    newRow['image_url']?.toString() ??
                    data['post_image']?.toString(),
                priority: newRow['priority']?.toString(),
                data: data,
                read: newRow['read'] == true || newRow['read_at'] != null,
                isFollowingBack:
                    actor != null && _followedAuthorIds.contains(actor.id),
              );

              _notifications.removeWhere((n) => n.id == item.id);
              _notifications.insert(0, item);
              _schedulePersistCache();
              notifyListeners();

              // A like/comment/reply/repost/quote notification means this post's
              // counters just changed: refresh them now instead of waiting for
              // the next poll so the feed matches the notification.
              final String? engagedPostId = item.postId?.trim().isNotEmpty == true
                  ? item.postId
                  : (item.targetKind == 'post' ? item.targetId : null);
              if (engagedPostId != null && engagedPostId.isNotEmpty) {
                scheduleTargetedCounterSync(engagedPostId);
              }

              // A discussion reply / accepted-answer / mention / share event
              // means the discussion's live counters and reply list changed:
              // refresh the active discussions cache immediately.
              final String? discId = item.discussionId;
              if (discId != null && discId.isNotEmpty) {
                final discRepo = CommunityDiscussionsRepositoryScope.active;
                if (discRepo != null) {
                  unawaited(discRepo.fetchDiscussionById(discId, force: true));
                  unawaited(discRepo.loadReplies(discId, force: true));
                }
              }

              if (!item.read) {
                onLiveNotificationReceived?.call(item);
              }
            },
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'notifications',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'user_id',
              value: targetUserId,
            ),
            callback: (payload) {
              if (_disposed) return;
              final updated = payload.newRecord;
              final id = updated['id']?.toString();
              if (id == null || id.isEmpty) return;
              final archived = DateTime.tryParse(
                updated['archived_at']?.toString() ?? '',
              );
              final idx = _notifications.indexWhere((n) => n.id == id);

              // Archived rows disappear from the active inbox immediately.
              if (archived != null) {
                if (idx != -1) {
                  _notifications.removeAt(idx);
                  _schedulePersistCache();
                  notifyListeners();
                }
                return;
              }

              // Coalesced or uncached notification updated on the server:
              // fetch the latest page so the user sees it immediately.
              if (idx == -1) {
                unawaited(fetchNotificationsFromSupabase());
                return;
              }

              final existing = _notifications[idx];
              final isRead =
                  updated['read'] == true || updated['read_at'] != null;
              final nextCount =
                  (updated['actor_count'] as num?)?.toInt().clamp(1, 9999) ??
                  existing.actorCount;
              final bumped = nextCount > existing.actorCount && !isRead;
              final nextItem = existing.copyWith(
                title: updated['title']?.toString() ?? existing.title,
                body: updated['body']?.toString() ?? existing.body,
                actorCount: nextCount,
                read: isRead,
                archivedAt: archived,
                clearArchivedAt:
                    archived == null && updated.containsKey('archived_at'),
              );
              if (bumped) {
                _notifications.removeAt(idx);
                _notifications.insert(0, nextItem);
              } else {
                _notifications[idx] = nextItem;
              }
              _schedulePersistCache();
              notifyListeners();
              if (bumped) {
                onLiveNotificationReceived?.call(nextItem);
              }
            },
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.delete,
            schema: 'public',
            table: 'notifications',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'user_id',
              value: targetUserId,
            ),
            callback: (payload) {
              if (_disposed) return;
              final deletedId = payload.oldRecord['id']?.toString();
              if (deletedId == null || deletedId.isEmpty) return;
              final before = _notifications.length;
              _notifications.removeWhere((n) => n.id == deletedId);
              if (_notifications.length != before) {
                _schedulePersistCache();
                notifyListeners();
              }
            },
          );

      _notificationsChannel = channel;
      channel.subscribe((status, [error]) {
        if (_disposed) return;
        if (status == RealtimeSubscribeStatus.channelError ||
            status == RealtimeSubscribeStatus.timedOut ||
            status == RealtimeSubscribeStatus.closed) {
          if (identical(_notificationsChannel, channel)) {
            _notificationsChannel = null;
            _notificationsSubscribedUserId = null;
          }
        }
      });
    } catch (e) {
      debugPrint(
        '[CommunityRepository] Realtime notifications subscription error: $e',
      );
    }
  }

  Future<void> markNotificationRead(String id) async {
    final idx = _notifications.indexWhere((n) => n.id == id);
    if (idx != -1) {
      _notifications[idx] = _notifications[idx].copyWith(read: true);
      _schedulePersistCache();
      notifyListeners();
    }
    if (SupabaseConfig.isConfigured) {
      try {
        final nowIso = DateTime.now().toIso8601String();
        try {
          await SupabaseConfig.client!
              .from('notifications')
              .update({'read': true, 'read_at': nowIso})
              .eq('id', id);
        } catch (_) {
          await SupabaseConfig.client!
              .from('notifications')
              .update({'read_at': nowIso})
              .eq('id', id);
        }
      } catch (e) {
        debugPrint('[CommunityRepository] markNotificationRead error: $e');
      }
    }
  }

  Future<void> markAllNotificationsRead() async {
    _notifications = _notifications.map((n) => n.copyWith(read: true)).toList();
    _schedulePersistCache();
    notifyListeners();

    if (SupabaseConfig.isConfigured) {
      try {
        final client = SupabaseConfig.client!;
        final targetUserId = _resolveUserId();
        final nowIso = DateTime.now().toIso8601String();
        try {
          await client
              .from('notifications')
              .update({'read': true, 'read_at': nowIso})
              .eq('user_id', targetUserId);
        } catch (_) {
          await client
              .from('notifications')
              .update({'read_at': nowIso})
              .eq('user_id', targetUserId)
              .isFilter('read_at', null);
        }
      } catch (e) {
        debugPrint('[CommunityRepository] markAllNotificationsRead error: $e');
      }
    }
  }

  Future<void> markNotificationUnread(String id) async {
    final idx = _notifications.indexWhere((n) => n.id == id);
    if (idx != -1) {
      _notifications[idx] = _notifications[idx].copyWith(read: false);
      _schedulePersistCache();
      notifyListeners();
    }
    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!
          .from('notifications')
          .update({'read': false, 'read_at': null})
          .eq('id', id);
    } catch (_) {}
  }

  Future<void> markNotificationsReadByIds(Iterable<String> ids) async {
    final idSet = ids.where((id) => id.isNotEmpty).toSet();
    if (idSet.isEmpty) return;
    _notifications = _notifications
        .map((n) => idSet.contains(n.id) ? n.copyWith(read: true) : n)
        .toList();
    _schedulePersistCache();
    notifyListeners();
    if (!SupabaseConfig.isConfigured) return;
    try {
      final nowIso = DateTime.now().toUtc().toIso8601String();
      await SupabaseConfig.client!
          .from('notifications')
          .update({'read': true, 'read_at': nowIso})
          .inFilter('id', idSet.toList(growable: false));
    } catch (_) {}
  }

  Future<void> archiveNotification(String id) async {
    final now = DateTime.now().toUtc();
    final idx = _notifications.indexWhere((n) => n.id == id);
    if (idx != -1) {
      _notifications[idx] = _notifications[idx].copyWith(
        archivedAt: now,
        read: true,
      );
      _schedulePersistCache();
      notifyListeners();
    }
    if (!SupabaseConfig.isConfigured) return;
    try {
      final nowIso = now.toIso8601String();
      await SupabaseConfig.client!
          .from('notifications')
          .update({'archived_at': nowIso, 'read': true, 'read_at': nowIso})
          .eq('id', id);
    } catch (_) {}
  }

  Future<void> restoreNotification(String id) async {
    final idx = _notifications.indexWhere((n) => n.id == id);
    if (idx != -1) {
      _notifications[idx] = _notifications[idx].copyWith(clearArchivedAt: true);
      _schedulePersistCache();
      notifyListeners();
    }
    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!
          .from('notifications')
          .update({'archived_at': null})
          .eq('id', id);
    } catch (_) {}
  }

  Future<void> archiveReadNotifications() async {
    final readIds = _notifications
        .where((n) => n.read && !n.isArchived && n.id.isNotEmpty)
        .map((n) => n.id)
        .toList(growable: false);
    if (readIds.isEmpty) return;
    final now = DateTime.now().toUtc();
    _notifications = _notifications
        .map((n) => n.read ? n.copyWith(archivedAt: now) : n)
        .toList();
    _schedulePersistCache();
    notifyListeners();
    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!
          .from('notifications')
          .update({'archived_at': now.toIso8601String()})
          .inFilter('id', readIds);
    } catch (_) {}
  }

  TraderNotifyPreference traderNotifyPreferenceFor(
    String traderId, {
    String displayName = '',
    String handle = '',
    String? avatarUrl,
  }) {
    final existing = _traderNotifyPrefs[traderId];
    if (existing != null) {
      return existing.copyWith(
        displayName: displayName.isNotEmpty ? displayName : null,
        handle: handle.isNotEmpty ? handle : null,
        avatarUrl: avatarUrl,
      );
    }
    return TraderNotifyPreference(
      traderId: traderId,
      displayName: displayName,
      handle: handle,
      avatarUrl: avatarUrl,
    );
  }

  Future<TraderNotifyPreference> loadTraderNotifyPreference(
    String traderId, {
    String displayName = '',
    String handle = '',
    String? avatarUrl,
  }) async {
    final fallback = traderNotifyPreferenceFor(
      traderId,
      displayName: displayName,
      handle: handle,
      avatarUrl: avatarUrl,
    );
    if (!SupabaseConfig.isConfigured || !_isUuid(traderId)) return fallback;
    final myId = _resolveUserId();
    if (!_isUuid(myId)) return fallback;
    try {
      final row = await SupabaseConfig.client!
          .from('community_follows')
          .select(
            'notify_level, notify_live, notify_workspace_shares, notify_muted_until',
          )
          .eq('follower_id', myId)
          .eq('following_id', traderId)
          .maybeSingle();
      if (row == null) return fallback;
      final loaded = fallback.copyWith(
        level: TraderNotifyLevel.fromWire(row['notify_level']?.toString()),
        notifyLive: row['notify_live'] != false,
        notifyWorkspaceShares: row['notify_workspace_shares'] == true,
        mutedUntil:
            DateTime.tryParse(row['notify_muted_until']?.toString() ?? ''),
      );
      _traderNotifyPrefs[traderId] = loaded;
      notifyListeners();
      return loaded;
    } catch (_) {
      return fallback;
    }
  }

  Future<void> setTraderNotifyPreference(TraderNotifyPreference pref) async {
    _traderNotifyPrefs[pref.traderId] = pref;
    notifyListeners();
    if (!SupabaseConfig.isConfigured || !_isUuid(pref.traderId)) return;
    final myId = _resolveUserId();
    if (!_isUuid(myId)) return;
    final client = SupabaseConfig.client!;
    if (!_followedAuthorIds.contains(pref.traderId)) {
      _followedAuthorIds.add(pref.traderId);
      try {
        await client.from('community_follows').upsert({
          'follower_id': myId,
          'following_id': pref.traderId,
        }, onConflict: 'follower_id,following_id');
      } catch (_) {}
    }
    await client
        .from('community_follows')
        .update({
          'notify_level': pref.level.wireValue,
          'notify_live': pref.notifyLive,
          'notify_workspace_shares': pref.notifyWorkspaceShares,
          'notify_muted_until': pref.mutedUntil?.toUtc().toIso8601String(),
          'notify_updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('follower_id', myId)
        .eq('following_id', pref.traderId);
  }

  Future<void> snoozeTraderAlerts(
    String traderId, {
    Duration duration = const Duration(days: 7),
  }) async {
    final current = traderNotifyPreferenceFor(traderId);
    await setTraderNotifyPreference(
      current.copyWith(mutedUntil: DateTime.now().toUtc().add(duration)),
    );
  }

  Future<List<TraderNotifyPreference>> fetchNotifiedTraders() async {
    if (!SupabaseConfig.isConfigured) {
      return _traderNotifyPrefs.values
          .where(
            (p) => p.level != TraderNotifyLevel.off || p.notifyWorkspaceShares,
          )
          .toList(growable: false);
    }
    final myId = _resolveUserId();
    if (!_isUuid(myId)) return const <TraderNotifyPreference>[];
    try {
      final client = SupabaseConfig.client!;
      final rows = await client
          .from('community_follows')
          .select(
            'following_id, notify_level, notify_live, notify_workspace_shares, notify_muted_until',
          )
          .eq('follower_id', myId)
          .or('notify_level.neq.off,notify_workspace_shares.eq.true')
          .limit(200);
      final list = (rows as List).whereType<Map<String, dynamic>>().toList();
      if (list.isEmpty) return const <TraderNotifyPreference>[];
      final targetIds = list
          .map((r) => r['following_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList(growable: false);
      final profRes = await client
          .from('profiles')
          .select('id, handle, display_name, avatar_url')
          .inFilter('id', targetIds);
      final profMap = <String, Map<String, dynamic>>{
        for (final raw in (profRes as List).whereType<Map<String, dynamic>>())
          if (raw['id'] != null) raw['id'].toString(): raw,
      };
      final out = <TraderNotifyPreference>[];
      for (final row in list) {
        final tid = row['following_id']?.toString() ?? '';
        if (tid.isEmpty) continue;
        final prof = profMap[tid];
        final rawHandle = prof?['handle']?.toString() ?? '';
        final pref = TraderNotifyPreference(
          traderId: tid,
          displayName: prof?['display_name']?.toString() ?? rawHandle,
          handle: rawHandle.replaceFirst(RegExp(r'^@+'), ''),
          avatarUrl: _resolveAvatarUrl(prof?['avatar_url']?.toString()),
          level: TraderNotifyLevel.fromWire(row['notify_level']?.toString()),
          notifyLive: row['notify_live'] != false,
          notifyWorkspaceShares: row['notify_workspace_shares'] == true,
          mutedUntil:
              DateTime.tryParse(row['notify_muted_until']?.toString() ?? ''),
        );
        _traderNotifyPrefs[tid] = pref;
        out.add(pref);
      }
      notifyListeners();
      return out;
    } catch (_) {
      return const <TraderNotifyPreference>[];
    }
  }

  Future<void> silenceAllTraderAlerts() async {
    for (final entry in _traderNotifyPrefs.entries.toList()) {
      _traderNotifyPrefs[entry.key] = entry.value.copyWith(
        level: TraderNotifyLevel.off,
        notifyWorkspaceShares: false,
      );
    }
    notifyListeners();
    if (!SupabaseConfig.isConfigured) return;
    final myId = _resolveUserId();
    if (!_isUuid(myId)) return;
    try {
      await SupabaseConfig.client!
          .from('community_follows')
          .update({
            'notify_level': 'off',
            'notify_workspace_shares': false,
            'notify_updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('follower_id', myId);
    } catch (_) {}
  }

  void toggleFollowFromNotification(CommunityNotificationItem item) {
    final actor = item.actor;
    if (actor == null) return;
    toggleFollow(actor.id);
  }

  @visibleForTesting
  void setNotificationsForTesting(List<CommunityNotificationItem> items) {
    _notifications = List<CommunityNotificationItem>.from(items);
    notifyListeners();
  }

  @visibleForTesting
  void seedFeedForTesting({
    required List<CommunityPost> posts,
    List<CommunityAuthor>? suggestedTraders,
    DateTime? watermark,
    bool? hasMorePosts,
  }) {
    _forYouPosts = List<CommunityPost>.from(posts);
    if (suggestedTraders != null) {
      _suggestedTraders = List<CommunityAuthor>.from(suggestedTraders);
    }
    if (hasMorePosts != null) {
      _hasMorePosts = hasMorePosts;
    }
    _feedWatermarkCreatedAt =
        watermark ?? _computeNewestPostCreatedAt(_forYouPosts);
    _hasCompletedInitialFeedFetch = _forYouPosts.isNotEmpty;
    _rebuildDerivedFeedCollections();
    _rebuildBookmarks();
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Live Audio Spaces Controls & Database Sync
  // -------------------------------------------------------------------------

  Future<void> tuneIntoRoom(String roomId) async {
    if (_tunedRoomId == roomId) return;
    _tunedRoomId = roomId;
    final index = _liveRooms.indexWhere((r) => r.id == roomId);
    if (index != -1) {
      final room = _liveRooms[index];
      _liveRooms[index] = room.copyWith(listenerCount: room.listenerCount + 1);
    }
    notifyListeners();

    if (SupabaseConfig.isConfigured && _isUuid(roomId)) {
      try {
        final client = SupabaseConfig.client!;
        await client.rpc('tune_into_live_room', params: {'p_room_id': roomId});
      } catch (e) {
        debugPrint('[CommunityRepository] tune_into_live_room RPC error: $e');
      }
    }
  }

  Future<void> leaveRoom() async {
    final leavingRoomId = _tunedRoomId;
    if (leavingRoomId == null) return;

    final index = _liveRooms.indexWhere((r) => r.id == leavingRoomId);
    if (index != -1) {
      final room = _liveRooms[index];
      _liveRooms[index] = room.copyWith(
        listenerCount: (room.listenerCount - 1).clamp(0, 999999),
      );
    }
    _tunedRoomId = null;
    _isHandRaised = false;
    notifyListeners();

    if (SupabaseConfig.isConfigured && _isUuid(leavingRoomId)) {
      try {
        final client = SupabaseConfig.client!;
        await client.rpc(
          'leave_live_room',
          params: {'p_room_id': leavingRoomId},
        );
      } catch (e) {
        debugPrint('[CommunityRepository] leave_live_room RPC error: $e');
      }
    }
  }

  void toggleMute() {
    _isAudioMuted = !_isAudioMuted;
    notifyListeners();
  }

  Future<void> toggleHandRaised([String? roomId]) async {
    _isHandRaised = !_isHandRaised;
    notifyListeners();

    final targetRoom = roomId ?? _tunedRoomId;
    if (SupabaseConfig.isConfigured &&
        targetRoom != null &&
        _isUuid(targetRoom)) {
      try {
        final client = SupabaseConfig.client!;
        await client.rpc(
          'toggle_live_room_hand',
          params: {'p_room_id': targetRoom},
        );
      } catch (e) {
        debugPrint('[CommunityRepository] toggle_live_room_hand RPC error: $e');
      }
    }
  }

  Future<void> toggleRoomReminder(String roomId) async {
    final index = _liveRooms.indexWhere((r) => r.id == roomId);
    if (index != -1) {
      final room = _liveRooms[index];
      _liveRooms[index] = room.copyWith(hasReminder: !room.hasReminder);
      notifyListeners();
    }

    if (SupabaseConfig.isConfigured && _isUuid(roomId)) {
      try {
        final client = SupabaseConfig.client!;
        await client.rpc(
          'toggle_live_room_reminder',
          params: {'p_room_id': roomId},
        );
      } catch (e) {
        debugPrint(
          '[CommunityRepository] toggle_live_room_reminder RPC error: $e',
        );
      }
    }
  }

  Future<void> voteLiveRoomPoll(String roomId, String vote) async {
    final index = _liveRooms.indexWhere((r) => r.id == roomId);
    if (index != -1) {
      final room = _liveRooms[index];
      if (vote == 'bullish') {
        _liveRooms[index] = room.copyWith(
          pollBullishVotes: room.pollBullishVotes + 1,
        );
      } else {
        _liveRooms[index] = room.copyWith(
          pollBearishVotes: room.pollBearishVotes + 1,
        );
      }
      notifyListeners();
    }

    if (SupabaseConfig.isConfigured && _isUuid(roomId)) {
      try {
        final client = SupabaseConfig.client!;
        await client.rpc(
          'vote_live_room_poll',
          params: {'p_room_id': roomId, 'p_vote': vote},
        );
      } catch (e) {
        debugPrint('[CommunityRepository] vote_live_room_poll RPC error: $e');
      }
    }
  }

  /// Keeps a completed host session available to public profile history.
  Future<void> endLiveRoom(String roomId) async {
    final index = _liveRooms.indexWhere((room) => room.id == roomId);
    if (index >= 0) {
      _liveRooms[index] = _liveRooms[index].copyWith(
        status: LiveRoomStatus.ended,
        endedAt: DateTime.now(),
      );
    }
    if (_tunedRoomId == roomId) {
      _tunedRoomId = null;
      _isAudioMuted = true;
      _isHandRaised = false;
    }
    notifyListeners();

    if (SupabaseConfig.isConfigured && _isUuid(roomId)) {
      try {
        final client = SupabaseConfig.client!;
        await client
            .from('community_live_rooms')
            .update({
              'status': 'ended',
              'ended_at': DateTime.now().toIso8601String(),
            })
            .eq('id', roomId);
      } catch (e) {
        debugPrint('[CommunityRepository] endLiveRoom error: $e');
      }
    }
  }

  Future<LiveAudioRoom> createLiveRoom({
    required String title,
    required String topic,
    required String category,
    LivePinnedSetup? pinnedSetup,
    bool startNow = true,
    DateTime? scheduledFor,
    List<String> tags = const <String>[],
  }) async {
    final roomId = const Uuid().v4();
    final now = DateTime.now();
    final room = LiveAudioRoom(
      id: roomId,
      title: title,
      topic: topic,
      host: currentAuthor,
      category: category,
      status: startNow ? LiveRoomStatus.live : LiveRoomStatus.scheduled,
      listenerCount: startNow ? 1 : 0,
      speakerCount: 1,
      speakers: <String>[currentAuthor.displayName],
      pinnedSetup: pinnedSetup,
      scheduledFor: scheduledFor,
      startedAt: startNow ? now : null,
      isRecording: true,
      tags: tags,
    );

    _liveRooms.insert(0, room);
    if (startNow) {
      _tunedRoomId = roomId;
    }
    notifyListeners();

    if (SupabaseConfig.isConfigured) {
      try {
        final client = SupabaseConfig.client!;
        final hostUserId = _resolveUserId();

        await client.from('community_live_rooms').insert({
          'id': roomId,
          'host_id': hostUserId,
          'title': title,
          'topic': topic,
          'category': category,
          'status': startNow ? 'live' : 'scheduled',
          'listener_count': startNow ? 1 : 0,
          'speaker_count': 1,
          'started_at': startNow ? now.toIso8601String() : null,
          'scheduled_for': scheduledFor?.toIso8601String(),
          'recording_available': true,
          'tags': tags,
          'pinned_ticker': pinnedSetup?.ticker,
          'pinned_side': pinnedSetup?.side,
          'pinned_entry': pinnedSetup?.entry,
          'pinned_stop_loss': pinnedSetup?.stopLoss,
          'pinned_target': pinnedSetup?.target,
          'pinned_note': pinnedSetup?.note,
        });

        if (startNow) {
          await client.rpc(
            'tune_into_live_room',
            params: {'p_room_id': roomId},
          );
        }
      } catch (e) {
        debugPrint('[CommunityRepository] createLiveRoom Supabase error: $e');
      }
    }

    return room;
  }

  // --- Realtime In-Room Participants, Messages, and Q&A Methods ---

  Future<List<LiveRoomParticipant>> fetchRoomParticipants(String roomId) async {
    if (!SupabaseConfig.isConfigured || !_isUuid(roomId)) {
      // Local fallback with host
      return <LiveRoomParticipant>[
        LiveRoomParticipant(
          roomId: roomId,
          userId: currentAuthor.id,
          displayName: currentAuthor.displayName,
          handle: currentAuthor.handle,
          avatarUrl: currentAuthor.avatarUrl,
          role: 'host',
          isMuted: _isAudioMuted,
          isHandRaised: _isHandRaised,
          joinedAt: DateTime.now(),
        ),
      ];
    }

    try {
      final client = SupabaseConfig.client!;
      final res = await client
          .from('community_live_room_participants')
          .select('*, profiles:user_id(id, handle, display_name, avatar_url)')
          .eq('room_id', roomId)
          .order('joined_at', ascending: true)
          .limit(100);

      return (res as List)
          .map((e) => LiveRoomParticipant.fromMap(e as Map<String, dynamic>))
          .toList();
    } catch (e) {
      debugPrint('[CommunityRepository] fetchRoomParticipants error: $e');
      return <LiveRoomParticipant>[];
    }
  }

  Future<void> updateParticipantRole(
    String roomId,
    String targetUserId,
    String role,
  ) async {
    if (SupabaseConfig.isConfigured && _isUuid(roomId)) {
      try {
        final client = SupabaseConfig.client!;
        await client
            .from('community_live_room_participants')
            .update({'role': role})
            .eq('room_id', roomId)
            .eq('user_id', targetUserId);
      } catch (e) {
        debugPrint('[CommunityRepository] updateParticipantRole error: $e');
      }
    }
  }

  Future<void> setParticipantMute(
    String roomId,
    String targetUserId,
    bool isMuted,
  ) async {
    if (SupabaseConfig.isConfigured && _isUuid(roomId)) {
      try {
        final client = SupabaseConfig.client!;
        await client
            .from('community_live_room_participants')
            .update({'is_muted': isMuted})
            .eq('room_id', roomId)
            .eq('user_id', targetUserId);
      } catch (e) {
        debugPrint('[CommunityRepository] setParticipantMute error: $e');
      }
    }
  }

  Future<List<LiveRoomMessage>> fetchRoomMessages(String roomId) async {
    if (!SupabaseConfig.isConfigured || !_isUuid(roomId)) {
      return <LiveRoomMessage>[];
    }

    try {
      final client = SupabaseConfig.client!;
      final res = await client
          .from('community_live_room_messages')
          .select('*, profiles:sender_id(id, handle, display_name, avatar_url)')
          .eq('room_id', roomId)
          .order('created_at', ascending: false)
          .limit(150);

      return (res as List)
          .map((e) => LiveRoomMessage.fromMap(e as Map<String, dynamic>))
          .toList()
          .reversed
          .toList();
    } catch (e) {
      debugPrint('[CommunityRepository] fetchRoomMessages error: $e');
      return <LiveRoomMessage>[];
    }
  }

  Future<LiveRoomMessage?> sendRoomMessage(String roomId, String text) async {
    if (text.trim().isEmpty) return null;

    if (!SupabaseConfig.isConfigured || !_isUuid(roomId)) {
      // Local fallback
      return LiveRoomMessage(
        id: 'msg_${DateTime.now().millisecondsSinceEpoch}',
        roomId: roomId,
        senderId: currentAuthor.id,
        senderName: currentAuthor.displayName,
        senderAvatarUrl: currentAuthor.avatarUrl,
        senderRole: 'speaker',
        message: text.trim(),
        createdAt: DateTime.now(),
      );
    }

    try {
      final client = SupabaseConfig.client!;
      final userId = _resolveUserId();
      final res = await client
          .from('community_live_room_messages')
          .insert({
            'room_id': roomId,
            'sender_id': userId,
            'message': text.trim(),
          })
          .select('*, profiles:sender_id(id, handle, display_name, avatar_url)')
          .single();

      return LiveRoomMessage.fromMap(res);
    } catch (e) {
      debugPrint('[CommunityRepository] sendRoomMessage error: $e');
      return null;
    }
  }

  Future<List<LiveRoomQuestion>> fetchRoomQuestions(String roomId) async {
    if (!SupabaseConfig.isConfigured || !_isUuid(roomId)) {
      return <LiveRoomQuestion>[];
    }

    try {
      final client = SupabaseConfig.client!;
      final userId = _resolveUserId();

      final res = await client
          .from('community_live_room_questions')
          .select('*, profiles:author_id(id, handle, display_name, avatar_url)')
          .eq('room_id', roomId)
          .order('upvotes_count', ascending: false)
          .order('created_at', ascending: false)
          .limit(100);

      final questionRows = (res as List)
          .whereType<Map<String, dynamic>>()
          .toList(growable: false);
      final questionIds = questionRows
          .map((m) => m['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList(growable: false);

      final Set<String> upvotedQuestionIds = <String>{};
      if (questionIds.isNotEmpty && _isUuid(userId)) {
        try {
          final upvotesRes = await client
              .from('community_live_room_question_upvotes')
              .select('question_id')
              .eq('user_id', userId)
              .inFilter('question_id', questionIds);
          for (final item in upvotesRes as List) {
            final qId = item['question_id']?.toString();
            if (qId != null) upvotedQuestionIds.add(qId);
          }
        } catch (e) {
          debugPrint('[CommunityRepository] fetch question upvotes error: $e');
        }
      }

      return questionRows.map((map) {
        final qId = map['id']?.toString() ?? '';
        return LiveRoomQuestion.fromMap(
          map,
          hasUpvoted: upvotedQuestionIds.contains(qId),
        );
      }).toList();
    } catch (e) {
      debugPrint('[CommunityRepository] fetchRoomQuestions error: $e');
      return <LiveRoomQuestion>[];
    }
  }

  Future<LiveRoomQuestion?> submitRoomQuestion(
    String roomId,
    String text,
  ) async {
    if (text.trim().isEmpty) return null;

    if (!SupabaseConfig.isConfigured || !_isUuid(roomId)) {
      return LiveRoomQuestion(
        id: 'q_${DateTime.now().millisecondsSinceEpoch}',
        roomId: roomId,
        authorId: currentAuthor.id,
        authorName: currentAuthor.displayName,
        authorAvatarUrl: currentAuthor.avatarUrl,
        question: text.trim(),
        upvotesCount: 1,
        hasUpvoted: true,
        createdAt: DateTime.now(),
      );
    }

    try {
      final client = SupabaseConfig.client!;
      final userId = _resolveUserId();
      final res = await client
          .from('community_live_room_questions')
          .insert({
            'room_id': roomId,
            'author_id': userId,
            'question': text.trim(),
            'upvotes_count': 1,
          })
          .select('*, profiles:author_id(id, handle, display_name, avatar_url)')
          .single();

      final question = LiveRoomQuestion.fromMap(res, hasUpvoted: true);

      // Auto-upvote author's own question
      try {
        await client.from('community_live_room_question_upvotes').insert({
          'question_id': question.id,
          'user_id': userId,
        });
      } catch (_) {}

      return question;
    } catch (e) {
      debugPrint('[CommunityRepository] submitRoomQuestion error: $e');
      return null;
    }
  }

  Future<void> toggleQuestionUpvote(String questionId) async {
    if (SupabaseConfig.isConfigured && _isUuid(questionId)) {
      try {
        final client = SupabaseConfig.client!;
        final userId = _resolveUserId();
        final check = await client
            .from('community_live_room_question_upvotes')
            .select('question_id')
            .eq('question_id', questionId)
            .eq('user_id', userId)
            .maybeSingle();

        if (check != null) {
          await client
              .from('community_live_room_question_upvotes')
              .delete()
              .eq('question_id', questionId)
              .eq('user_id', userId);
        } else {
          await client.from('community_live_room_question_upvotes').insert({
            'question_id': questionId,
            'user_id': userId,
          });
        }
      } catch (e) {
        debugPrint('[CommunityRepository] toggleQuestionUpvote error: $e');
      }
    }
  }

  Future<void> markQuestionAnswered(String questionId, bool answered) async {
    if (SupabaseConfig.isConfigured && _isUuid(questionId)) {
      try {
        final client = SupabaseConfig.client!;
        await client
            .from('community_live_room_questions')
            .update({
              'is_answered': answered,
              'answered_at': answered ? DateTime.now().toIso8601String() : null,
            })
            .eq('id', questionId);
      } catch (e) {
        debugPrint('[CommunityRepository] markQuestionAnswered error: $e');
      }
    }
  }

  // -------------------------------------------------------------------------
  // Seed
  // -------------------------------------------------------------------------

  void _initSeedData() {
    _alexVance = const CommunityAuthor(
      id: 'usr_alex_vance',
      handle: 'alextrades',
      displayName: 'Alex Vance',
      userRole: UserRole.customer,
      bio:
          'Disciplined swing trader & price action specialist. Sharing execution notes, market structure, and verified playbooks. 84% win rate over 3 years.',
      tier: AppTier.premium,
      verified: true,
      isFollowing: true,
      followers: 12400,
      following: 234,
      winRate: 84.0,
      tradingStyle: 'Swing Trading',
      primaryMarket: 'Indian Equities & F&O',
      joinedDate: 'January 2024',
      mutualFollowers: <String>['Priya Sharma', 'Dr. Aris Thorne', '4 others'],
      postsCount: 892,
      location: 'Mumbai, India',
      website: 'alextrades.in',
    );

    _marcoSilva = const CommunityAuthor(
      id: 'usr_marco_silva',
      handle: 'marcosilva_edu',
      displayName: 'Marco Silva',
      userRole: UserRole.affiliate,
      bio:
          'Official AlphaJournal Partner & trading educator. Sharing setups, execution blueprints, and exclusive member discounts. 50K+ community members.',
      tier: AppTier.enterprise,
      verified: true,
      isFollowing: false,
      followers: 52800,
      following: 180,
      winRate: 79.0,
      tradingStyle: 'Positional & Education',
      primaryMarket: 'Global Equities & Crypto',
      joinedDate: 'March 2023',
      mutualFollowers: <String>['Alex Vance', '12 others'],
      postsCount: 3421,
      referralCode: 'ALPHAJOURNAL-MARCO-2026',
      channelHandle: '@MarcoSilvaEdu',
      audienceReach: '50,000+',
      location: 'Singapore',
      website: 'marcosilva.edu',
    );

    _elenaRostova = const CommunityAuthor(
      id: 'usr_elena_cro',
      handle: 'elena_cro',
      displayName: 'Elena Rostova',
      userRole: UserRole.userAdmin,
      bio:
          'Chief Risk Officer & Proprietary Desk Overseer. Managing firm-wide risk boundaries, capital allocation matrices, and trading engine infrastructure.',
      tier: AppTier.enterprise,
      verified: true,
      isFollowing: true,
      followers: 8900,
      following: 55,
      tradingStyle: 'Institutional Risk',
      primaryMarket: 'Derivatives & Structured Products',
      joinedDate: 'June 2022',
      mutualFollowers: <String>['Alex Vance'],
      postsCount: 234,
      location: 'London, UK',
    );

    _priyaSharma = const CommunityAuthor(
      id: 'usr_priya_sharma',
      handle: 'priya_options',
      displayName: 'Priya Sharma',
      userRole: UserRole.customer,
      bio:
          'Options specialist. Iron condors, calendar spreads, and IV crush plays. Nifty & Banknifty expert with 6+ years in derivatives.',
      tier: AppTier.premium,
      verified: true,
      isFollowing: false,
      followers: 18200,
      following: 310,
      winRate: 77.0,
      tradingStyle: 'Options & Derivatives',
      primaryMarket: 'Nifty F&O',
      joinedDate: 'April 2023',
      mutualFollowers: <String>['Alex Vance', 'Marco Silva'],
      postsCount: 1105,
      location: 'Bangalore, India',
    );

    _alphajournalWire = const CommunityAuthor(
      id: 'usr_alphajournal_wire',
      handle: 'alphajournal_wire',
      displayName: 'AlphaJournal Market Wire',
      userRole: UserRole.customer,
      bio:
          'Official market news desk: earnings beats, macro data, FII flows, and sector rotation alerts — all in real time.',
      tier: AppTier.enterprise,
      verified: true,
      isFollowing: true,
      followers: 124000,
      following: 12,
      tradingStyle: 'News & Analysis',
      primaryMarket: 'Global',
      joinedDate: 'January 2023',
      postsCount: 8924,
    );

    _arisThorne = const CommunityAuthor(
      id: 'usr_aris_thorne',
      handle: 'aris_quant',
      displayName: 'Dr. Aris Thorne',
      userRole: UserRole.customer,
      bio:
          'Quantitative researcher. Python-driven momentum and mean-reversion algos. Sharing backtests, factor research, and live strategy equity curves.',
      tier: AppTier.premium,
      verified: true,
      isFollowing: false,
      followers: 29700,
      following: 88,
      winRate: 69.0,
      tradingStyle: 'Algorithmic / Quant',
      primaryMarket: 'US Equities & Crypto',
      joinedDate: 'September 2023',
      mutualFollowers: <String>['Priya Sharma', '3 others'],
      postsCount: 628,
      location: 'Amsterdam, Netherlands',
      website: 'arisquant.io',
    );

    _rajeshPatel = const CommunityAuthor(
      id: 'usr_rajesh_patel',
      handle: 'rajesh_macro',
      displayName: 'Rajesh Patel',
      userRole: UserRole.customer,
      bio:
          'Global macro trader. FX, commodities, rates. Following the money flows across DM and EM markets.',
      tier: AppTier.premium,
      verified: false,
      isFollowing: false,
      followers: 4200,
      following: 567,
      winRate: 61.0,
      tradingStyle: 'Global Macro',
      primaryMarket: 'FX & Commodities',
      joinedDate: 'November 2024',
      mutualFollowers: <String>['Alex Vance'],
      postsCount: 234,
    );

    _sarahWong = const CommunityAuthor(
      id: 'usr_sarah_wong',
      handle: 'sarahwong_tech',
      displayName: 'Sarah Wong',
      userRole: UserRole.customer,
      bio:
          'Technical analyst specializing in breakout trades and Elliott Wave theory. US & HK markets.',
      tier: AppTier.free,
      verified: false,
      isFollowing: false,
      followers: 1890,
      following: 420,
      winRate: 58.0,
      tradingStyle: 'Technical Analysis',
      primaryMarket: 'US Tech Stocks',
      joinedDate: 'May 2025',
      mutualFollowers: <String>['Dr. Aris Thorne', '2 others'],
      postsCount: 87,
    );

    if (!CustomerDataPolicy.allowDemo) return;
    _attachableRecords = _buildAttachableRecords();
    _seedPosts();
    _seedComments();

    _seedTrending();
    _seedNotifications();
    _seedDirectMessages();
    _followerAuthorIds.addAll(<String>[
      _priyaSharma.id,
      _sarahWong.id,
      _rajeshPatel.id,
    ]);
    _followedAuthorIds.add(_arisThorne.id);
    _suggestedTraders = <CommunityAuthor>[
      _marcoSilva,
      _priyaSharma,
      _arisThorne.copyWith(isFollowing: true),
      _rajeshPatel,
      _sarahWong,
      _alphajournalWire,
    ];
    _leaderboard = <MapEntry<CommunityAuthor, double>>[
      MapEntry<CommunityAuthor, double>(_alexVance, 84.2),
      MapEntry<CommunityAuthor, double>(_marcoSilva, 79.4),
      MapEntry<CommunityAuthor, double>(_priyaSharma, 77.1),
      MapEntry<CommunityAuthor, double>(_arisThorne, 69.8),
      MapEntry<CommunityAuthor, double>(_rajeshPatel, 61.5),
    ];
  }

  void _seedPosts() {
    final now = DateTime.now();
    final AppWritingPostAttachment? noteAttachment = _attachableRecords
        .where((a) => a.kind == AppLinkKind.note && a.isPublic)
        .firstOrNull;
    final AppWritingPostAttachment? journalAttachment = _attachableRecords
        .where((a) => a.kind == AppLinkKind.journal && a.isPublic)
        .firstOrNull;
    final AppWritingPostAttachment? strategyAttachment = _attachableRecords
        .where((a) => a.kind == AppLinkKind.strategy && a.isPublic)
        .firstOrNull;

    final postPoll = CommunityPost(
      id: 'post_poll_1',
      author: _arisThorne,
      body:
          'NIFTY Sentiment Poll for this weekly expiry: Where do you expect the index to close? Vote below to see the collective community positioning 📊',
      createdAt: now.subtract(const Duration(hours: 3)),
      tickers: const <String>['NIFTY'],
      tags: const <String>['Poll', 'ExpiryWeek', 'MarketOutlook'],
      poll: CommunityPoll(
        id: 'poll_1',
        question: 'Where will NIFTY close this Thursday?',
        options: const <CommunityPollOption>[
          CommunityPollOption(
            id: 'opt_1',
            text: 'Above 24,600 (Bullish Expansion)',
            votes: 342,
          ),
          CommunityPollOption(
            id: 'opt_2',
            text: '24,200 - 24,600 (Rangebound)',
            votes: 512,
          ),
          CommunityPollOption(
            id: 'opt_3',
            text: 'Below 24,200 (Mean Reversion)',
            votes: 198,
          ),
        ],
        expiresAt: now.add(const Duration(days: 2)),
      ),
      likes: 289,
      reactions: const <String>['🚀', '👍', '💡'],
      comments: 48,
      reposts: 37,
      views: 6200,
    );

    final postNitish1 = CommunityPost(
      id: 'post_nitish_1',
      author: currentAuthor,
      sentiment: CommunitySentiment.bullish,
      body:
          'BANKNIFTY breaking out of the 15-minute consolidation range. Looking for follow-through momentum towards 52,200 resistance with tight trailing stops. Disciplined execution over emotion always. 📈',
      createdAt: now.subtract(const Duration(minutes: 45)),
      tickers: const <String>['BANKNIFTY'],
      tags: const <String>['Breakout', 'PriceAction', 'Execution'],
      tradeSetup: CommunityTradeSetup(
        ticker: 'BANKNIFTY 52000 CE',
        side: 'LONG',
        entry: '₹310.00',
        exit: '₹420.00',
        stopLoss: '₹265.00',
        target: '₹450.00',
        rMultiple: '+2.44R',
        pnl: '+₹24,750',
        isWin: true,
        candles: _generateCandles(16, 300.0, rising: true),
      ),
      likes: 56,
      reactions: const <String>['🚀', '👍'],
      comments: 12,
      reposts: 8,
      views: 1420,
    );

    final postA1 = CommunityPost(
      id: 'post_a1',
      author: _alexVance,
      isPinned: true,
      sentiment: CommunitySentiment.bullish,
      body:
          'NIFTY reclaimed the opening range with improving breadth. Waited for the retest instead of chasing the first expansion candle. Scaled out at 2R, trailing under the prior 15-min swing pivot.',
      createdAt: now.subtract(const Duration(hours: 2)),
      tickers: const <String>['NIFTY'],
      tags: const <String>['MarketStructure', 'PriceAction', 'Discipline'],
      tradeSetup: CommunityTradeSetup(
        ticker: 'NIFTY 24400 CE',
        side: 'LONG',
        entry: '₹142.50',
        exit: '₹188.00',
        stopLoss: '₹125.00',
        target: '₹200.00',
        rMultiple: '+2.4R',
        pnl: '+₹34,500',
        isWin: true,
        candles: _generateCandles(18, 140.0, rising: true),
      ),
      likes: 148,
      reactions: const <String>['🚀', '🔥', '👍'],
      comments: 19,
      reposts: 32,
      views: 3400,
      attachment: journalAttachment,
    );

    final postA2 = CommunityPost(
      id: 'post_a2',
      author: _alexVance,
      body:
          'Weekly review: best trades came from following the plan. The two avoidable losses both happened after moving stops without new information. Sticking strictly to the 2-Strike Rule next week.\n\nKey lesson: process over outcome. Every time.',
      createdAt: now.subtract(const Duration(days: 1)),
      tags: const <String>['WeeklyReview', 'Discipline', 'RiskRules'],
      likes: 94,
      comments: 11,
      reposts: 16,
      views: 2100,
      attachment: noteAttachment,
    );

    final postA3 = CommunityPost(
      id: 'post_a3',
      author: _alexVance,
      sentiment: CommunitySentiment.bullish,
      body:
          'RELIANCE broke out of a 3-week consolidation base on 2.5x volume. This was a textbook continuation breakout setup.',
      createdAt: now.subtract(const Duration(days: 3)),
      tickers: const <String>['RELIANCE'],
      tags: const <String>['Breakout', 'SwingTrade'],
      tradeSetup: CommunityTradeSetup(
        ticker: 'RELIANCE',
        side: 'LONG',
        entry: '₹2,890.00',
        exit: '₹2,955.00',
        stopLoss: '₹2,860.00',
        target: '₹3,020.00',
        rMultiple: '+2.8R',
        pnl: '+₹42,800',
        isWin: true,
        candles: _generateCandles(14, 2860.0, rising: true),
      ),
      likes: 215,
      comments: 27,
      reposts: 48,
      views: 5800,
    );

    final postP1 = CommunityPost(
      id: 'post_p1',
      author: _priyaSharma,
      sentiment: CommunitySentiment.neutral,
      body:
          'BANKNIFTY Iron Condor expiry day setup: sold 47500CE + 46500PE. IV crush post 10AM worked perfectly. This is why I love selling options on expiry days! 🎯',
      createdAt: now.subtract(const Duration(hours: 5)),
      tickers: const <String>['BANKNIFTY'],
      tags: const <String>['Options', 'IronCondor', 'IVCrush'],
      tradeSetup: CommunityTradeSetup(
        ticker: 'BANKNIFTY Weekly',
        side: 'SHORT',
        entry: '₹180 (net premium)',
        exit: '₹45',
        stopLoss: '₹240',
        target: '₹20',
        rMultiple: '+3.1R',
        pnl: '+₹67,500',
        isWin: true,
        candles: _generateCandles(12, 47200.0, rising: false),
      ),
      likes: 312,
      comments: 44,
      reposts: 71,
      views: 9200,
    );

    final postM1 = CommunityPost(
      id: 'post_m1',
      author: _marcoSilva,
      repostedBy: 'Alex Vance',
      body:
          '🚀 New module just dropped for AlphaJournal members: "Earnings Season Playbook" — how I trade pre-earnings IV expansion and post-earnings crush. 47 real trades, video walkthroughs, Q&A session this weekend.\n\nUse code ALPHAJOURNAL-MARCO-2026 for 30% off.',
      createdAt: now.subtract(const Duration(hours: 8)),
      tickers: const <String>['AAPL', 'MSFT', 'NVDA'],
      tags: const <String>['Education', 'EarningsSeason', 'OptionsStrategy'],
      linkPreview: const CommunityLinkPreview(
        title: 'Earnings Season Playbook — Marco Silva Education',
        domain: 'marcosilva.edu',
        description:
            'Complete earnings trading system with 47 documented trades and video walkthroughs.',
      ),
      likes: 587,
      comments: 82,
      reposts: 134,
      views: 18700,
    );

    final postW1 = CommunityPost(
      id: 'post_w1',
      author: _alphajournalWire,
      body:
          '🔴 BREAKING: RBI holds repo rate at 6.50% for the 7th consecutive meeting. MPC remains focused on "withdrawal of accommodation." Markets expecting a rate cut cycle to begin Q4 2026. FII flows may accelerate into domestic banking names.',
      createdAt: now.subtract(const Duration(minutes: 45)),
      tickers: const <String>['NIFTYBANK', 'HDFCBANK', 'ICICIBANK'],
      tags: const <String>['RBI', 'MonetaryPolicy', 'MacroIndia'],
      likes: 1240,
      comments: 156,
      reposts: 389,
      views: 54000,
    );

    final postQ1 = CommunityPost(
      id: 'post_q1',
      author: _arisThorne,
      body:
          'Backtest results: My momentum strategy on the S&P 500 universe, 2015–2026. Annualised return 23.4%, Sharpe 1.82, Max Drawdown 14.2%. Full Python code and methodology write-up in the thread 🧵',
      createdAt: now.subtract(const Duration(hours: 14)),
      tickers: const <String>['SPY', 'QQQ'],
      tags: const <String>['Quantitative', 'Momentum', 'Backtest'],
      likes: 834,
      comments: 91,
      reposts: 207,
      views: 23400,
      attachment: strategyAttachment,
    );

    final postE1 = CommunityPost(
      id: 'post_e1',
      author: _elenaRostova,
      isDeskAlert: true,
      sentiment: CommunitySentiment.bearish,
      body:
          '🚨 DESK RISK ALERT: Gross prop exposure reduced by 15% firm-wide heading into RBI announcement and US CPI release. Elevated tail-risk detected across derivative surface. Capital preservation first.',
      createdAt: now.subtract(const Duration(hours: 18)),
      tags: const <String>['RiskManagement', 'PropDesk', 'MacroRisk'],
      likes: 423,
      comments: 67,
      reposts: 89,
      views: 11200,
    );

    final postR1 = CommunityPost(
      id: 'post_r1',
      author: _rajeshPatel,
      body:
          'USD/INR looks stretched near 84.50. Historically, RBI intervenes around these levels via FX swaps. Watching for a quick mean-reversion to 83.80. Positioning via options to limit drawdown.',
      createdAt: now.subtract(const Duration(hours: 28)),
      tickers: const <String>['USDINR'],
      tags: const <String>['FX', 'GlobalMacro', 'RBIIntervention'],
      likes: 178,
      comments: 23,
      views: 4100,
    );

    _forYouPosts = <CommunityPost>[
      postNitish1,
      postA1,
      postPoll,
      postW1,
      postP1,
      postM1,
      postQ1,
      postA2,
      postE1,
      postR1,
      postA3,
    ];
    _followingPosts = <CommunityPost>[
      postNitish1,
      postA1,
      postPoll,
      postW1,
      postA2,
      postE1,
      postA3,
    ];
    _signalPosts = <CommunityPost>[postNitish1, postA1, postP1, postA3, postQ1];
  }

  void _seedComments() {
    final now = DateTime.now();
    _commentsByPost = <String, List<CommunityComment>>{
      'post_nitish1': <CommunityComment>[
        CommunityComment(
          id: 'cmt_n1',
          postId: 'post_nitish1',
          author: _priyaSharma,
          body:
              'Massive move on \$RELIANCE! The weekly volume expansion confirmed the structural breakout before open. Targeting 3,020 next?',
          createdAt: now.subtract(const Duration(minutes: 55)),
          likes: 18,
          reactions: const <String>['🚀', '👍'],
          sentiment: 'BULLISH',
          replies: <CommunityComment>[
            CommunityComment(
              id: 'cmt_n1_r1',
              postId: 'post_nitish1',
              parentCommentId: 'cmt_n1',
              author: _alexVance,
              body:
                  'Spot on Priya. Confluence of 50-day EMA and VWAP retest provided an optimal 1:3.4 risk-to-reward entry.',
              createdAt: now.subtract(const Duration(minutes: 35)),
              likes: 9,
              reactions: const <String>['💡'],
              sentiment: 'INSIGHTFUL',
            ),
          ],
        ),
        CommunityComment(
          id: 'cmt_n2',
          postId: 'post_nitish1',
          author: _arisThorne,
          body:
              'Notice the delivery percentage was above 62%. Strong institutional accumulation rather than speculative intraday churn.',
          createdAt: now.subtract(const Duration(minutes: 25)),
          likes: 11,
          reactions: const <String>['🔥', '👍'],
          sentiment: 'INSIGHTFUL',
        ),
      ],
      'post_a1': <CommunityComment>[
        CommunityComment(
          id: 'cmt_1',
          postId: 'post_a1',
          author: _priyaSharma,
          body:
              'Love the patience! Waiting for the retest is so hard but always pays off. What was your initial RR on this setup?',
          createdAt: now.subtract(const Duration(hours: 1, minutes: 40)),
          likes: 12,
          reactions: const <String>['👍', '🚀'],
          sentiment: 'BULLISH',
          replies: <CommunityComment>[
            CommunityComment(
              id: 'cmt_1_r1',
              postId: 'post_a1',
              parentCommentId: 'cmt_1',
              author: _alexVance,
              body:
                  'Initial stop was placed exactly 0.5% below the consolidation low, delivering a 1:2.8 R:R before scaling out.',
              createdAt: now.subtract(const Duration(hours: 1, minutes: 15)),
              likes: 5,
              reactions: const <String>['💡'],
              sentiment: 'INSIGHTFUL',
            ),
          ],
        ),
        CommunityComment(
          id: 'cmt_2',
          postId: 'post_a1',
          author: _arisThorne,
          body:
              'Clean execution. The volume confirmation before entry is what separates this from a random trade. 👏',
          createdAt: now.subtract(const Duration(hours: 1, minutes: 20)),
          likes: 8,
          reactions: const <String>['🔥'],
          sentiment: 'INSIGHTFUL',
        ),
        CommunityComment(
          id: 'cmt_3',
          postId: 'post_a1',
          author: _rajeshPatel,
          body:
              'Alex, do you use VWAP as an anchor for the opening range, or pure H/L of first candle?',
          createdAt: now.subtract(const Duration(minutes: 45)),
          likes: 3,
          reactions: const <String>['💡'],
        ),
      ],
      'post_poll': <CommunityComment>[
        CommunityComment(
          id: 'cmt_poll_1',
          postId: 'post_poll',
          author: _elenaRostova,
          body:
              'Voted 25,000+. The call open interest unwinding at 24,800 points towards an imminent gamma squeeze.',
          createdAt: now.subtract(const Duration(hours: 2)),
          likes: 14,
          reactions: const <String>['🚀', '👍'],
          sentiment: 'BULLISH',
        ),
      ],
      'post_w1': <CommunityComment>[
        CommunityComment(
          id: 'cmt_w1',
          postId: 'post_w1',
          author: _rajeshPatel,
          body:
              'The liquidity sweep on BankNifty was textbook today. 48,200 put buyers got completely trapped.',
          createdAt: now.subtract(const Duration(hours: 3)),
          likes: 7,
          reactions: const <String>['💡'],
          sentiment: 'INSIGHTFUL',
        ),
      ],
      'post_p1': <CommunityComment>[
        CommunityComment(
          id: 'cmt_4',
          postId: 'post_p1',
          author: _alexVance,
          body:
              'Priya crushing it as usual. Expiry day IV crush is such a reliable edge.',
          createdAt: now.subtract(const Duration(hours: 4)),
          likes: 22,
          reactions: const <String>['🔥', '🚀'],
          sentiment: 'BULLISH',
          replies: <CommunityComment>[
            CommunityComment(
              id: 'cmt_4_r1',
              postId: 'post_p1',
              parentCommentId: 'cmt_4',
              author: _priyaSharma,
              body:
                  'Thanks Alex! Theta decay between 1:30 PM and 3:00 PM did all the heavy lifting.',
              createdAt: now.subtract(const Duration(hours: 3, minutes: 20)),
              likes: 8,
              reactions: const <String>['❤️'],
            ),
          ],
        ),
      ],
      'post_m1': <CommunityComment>[
        CommunityComment(
          id: 'cmt_m1',
          postId: 'post_m1',
          author: _arisThorne,
          body:
              'Tracking momentum breadth across Midcaps. Advance/Decline ratio looks promising for continuation.',
          createdAt: now.subtract(const Duration(hours: 5)),
          likes: 6,
          reactions: const <String>['💡'],
          sentiment: 'BULLISH',
        ),
      ],
      'post_q1': <CommunityComment>[
        CommunityComment(
          id: 'cmt_q1',
          postId: 'post_q1',
          author: _priyaSharma,
          body:
              'Quantitative hedge ratios on the pair trade look tightly bounded. Sharpe ratio above 2.1 is stellar.',
          createdAt: now.subtract(const Duration(hours: 6)),
          likes: 15,
          reactions: const <String>['🚀', '💡'],
          sentiment: 'INSIGHTFUL',
        ),
      ],
      'post_a2': <CommunityComment>[
        CommunityComment(
          id: 'cmt_a2',
          postId: 'post_a2',
          author: _elenaRostova,
          body:
              'Order book depth showed aggressive bids absorbing limit offers at the support pivot. Great catch.',
          createdAt: now.subtract(const Duration(hours: 12)),
          likes: 9,
          reactions: const <String>['🔥'],
          sentiment: 'BULLISH',
        ),
      ],
      'post_e1': <CommunityComment>[
        CommunityComment(
          id: 'cmt_e1',
          postId: 'post_e1',
          author: _rajeshPatel,
          body:
              'Wise decision Elena. Preserving dry powder during high-volatility macro prints always beats taking unnecessary beta.',
          createdAt: now.subtract(const Duration(hours: 16)),
          likes: 31,
          reactions: const <String>['💡', '👍'],
          sentiment: 'BEARISH',
        ),
      ],
      'post_r1': <CommunityComment>[
        CommunityComment(
          id: 'cmt_r1',
          postId: 'post_r1',
          author: _arisThorne,
          body:
              'The FX forward premia is pricing in minimal depreciation here. Good risk:reward on the collar structure.',
          createdAt: now.subtract(const Duration(hours: 24)),
          likes: 8,
          reactions: const <String>['💡'],
        ),
      ],
      'post_a3': <CommunityComment>[
        CommunityComment(
          id: 'cmt_a3',
          postId: 'post_a3',
          author: _priyaSharma,
          body:
              'VWAP band expansion setup executed to perfection. Looking forward to the post-market review.',
          createdAt: now.subtract(const Duration(hours: 30)),
          likes: 10,
          reactions: const <String>['🚀', '👍'],
          sentiment: 'BULLISH',
        ),
      ],
    };
  }

  void _seedTrending() {
    _trending = const <CommunityTrendItem>[
      CommunityTrendItem(
        id: 't1',
        topic: '#NIFTYBreakout',
        category: 'Business & Finance · Trending',
        postCount: '48.2K posts',
      ),
      CommunityTrendItem(
        id: 't2',
        topic: '\$BTC',
        category: 'Crypto · Trending',
        postCount: '204K posts',
      ),
      CommunityTrendItem(
        id: 't3',
        topic: '#RBIPolicy',
        category: 'India · Trending',
        postCount: '72.1K posts',
      ),
      CommunityTrendItem(
        id: 't4',
        topic: '#EarningsSeason',
        category: 'Markets · Trending',
        postCount: '91.5K posts',
      ),
      CommunityTrendItem(
        id: 't5',
        topic: '\$NVDA',
        category: 'Technology · Trending',
        postCount: '183K posts',
      ),
    ];
  }

  void _seedNotifications() {
    final now = DateTime.now();
    _notifications = <CommunityNotificationItem>[
      CommunityNotificationItem(
        id: 'n_sec_1',
        type: CommunityNotificationType.security,
        createdAt: now.subtract(const Duration(minutes: 1)),
        title: 'Security Alert',
        body:
            "Someone's trying to log into your AlphaJournal account. Let us know if it's you.",
        read: false,
      ),
      CommunityNotificationItem(
        id: 'n_sec_2',
        type: CommunityNotificationType.security,
        createdAt: now.subtract(const Duration(minutes: 2)),
        title: 'Security Alert',
        body:
            "Someone's trying to log into your AlphaJournal account. Let us know if it's you.",
        read: false,
      ),
      CommunityNotificationItem(
        id: 'n1',
        actor: _priyaSharma,
        type: CommunityNotificationType.like,
        createdAt: now.subtract(const Duration(minutes: 5)),
        title: 'New Like',
        body:
            'priya_sharma liked your post: "NIFTY reclaimed the opening range…"',
        postSnippet: 'NIFTY reclaimed the opening range…',
        read: false,
      ),
      CommunityNotificationItem(
        id: 'n2',
        actor: _marcoSilva,
        type: CommunityNotificationType.follow,
        createdAt: now.subtract(const Duration(minutes: 20)),
        title: 'New Follower',
        body: 'marco_silva started following you.',
        read: false,
        isFollowingBack: false,
      ),
      CommunityNotificationItem(
        id: 'n_trade_1',
        type: CommunityNotificationType.tradeExecution,
        createdAt: now.subtract(const Duration(hours: 1)),
        title: 'Trade Executed',
        body:
            'Bought 50 AAPL @ \$185.50 on SMART route. Execution latency: 4ms.',
        read: false,
      ),
      CommunityNotificationItem(
        id: 'n3',
        actor: _arisThorne,
        type: CommunityNotificationType.comment,
        createdAt: now.subtract(const Duration(days: 6)),
        title: 'New Comment',
        body:
            'aris_thorne and 12 others liked your comment: "Got mine just for 800 rs. 😂 And bro just spent almost 2 lakh ju…"',
        postSnippet:
            'Got mine just for 800 rs. 😂 And bro just spent almost 2 lakh ju…',
        read: true,
      ),
      CommunityNotificationItem(
        id: 'n4',
        actor: _alphajournalWire,
        type: CommunityNotificationType.repost,
        createdAt: now.subtract(const Duration(days: 8)),
        read: true,
        title: 'New Repost',
        body:
            'alphajournal_wire, deepanshukumar and others reposted your setup.',
        postSnippet: 'RBI holds repo rate at 6.50%…',
      ),
    ];
  }

  void _seedDirectMessages() {
    final now = DateTime.now();
    _conversations = <CommunityConversation>[
      CommunityConversation(
        id: 'conv_usr_priya_sharma',
        peer: _priyaSharma,
        lastMessage: 'Check out the Iron Condor Greeks on 47500CE!',
        updatedAt: now.subtract(const Duration(minutes: 25)),
        unreadCount: 1,
      ),
      CommunityConversation(
        id: 'conv_usr_marco_silva',
        peer: _marcoSilva,
        lastMessage: 'Thanks for sharing that weekly review, Alex.',
        updatedAt: now.subtract(const Duration(hours: 3)),
        unreadCount: 0,
      ),
      CommunityConversation(
        id: 'conv_usr_aris_thorne',
        peer: _arisThorne,
        lastMessage: 'Will look into the slippage model tonight.',
        updatedAt: now.subtract(const Duration(days: 1)),
        unreadCount: 0,
      ),
    ];

    _messagesByConversation['conv_usr_priya_sharma'] = <CommunityChatMessage>[
      CommunityChatMessage(
        id: 'm1',
        senderId: _priyaSharma.id,
        text: 'Hey Alex! How are you managing delta risk on expiry today?',
        sentAt: now.subtract(const Duration(hours: 1)),
      ),
      CommunityChatMessage(
        id: 'm2',
        senderId: _alexVance.id,
        text:
            'Hey Priya, keeping it tight with 15-min swing pivots. Scaled out half at 2R already.',
        sentAt: now.subtract(const Duration(minutes: 45)),
        isMine: true,
      ),
      CommunityChatMessage(
        id: 'm3',
        senderId: _priyaSharma.id,
        text: 'Check out the Iron Condor Greeks on 47500CE!',
        sentAt: now.subtract(const Duration(minutes: 25)),
      ),
    ];

    // Seed Live Audio Spaces (fallback for offline demo mode only)
    if (!SupabaseConfig.isConfigured) {
      _liveRooms = <LiveAudioRoom>[
        LiveAudioRoom(
          id: 'room_nifty_expiry',
          title: 'Nifty & BankNifty Live Expiry Floor',
          topic: 'VWAP breakout & strong CE OI unwinding at 24,800 strike',
          host: _rajeshPatel,
          category: 'Options & Expiry',
          status: LiveRoomStatus.live,
          listenerCount: 142,
          speakers: const <String>[
            'Rajesh Sharma, CMT',
            'Sarah Chen, Quant',
            'Vikram Joshi',
          ],
          pinnedSetup: const LivePinnedSetup(
            ticker: 'NIFTY 24,850 CE',
            side: 'LONG',
            entry: 142.50,
            stopLoss: 118.00,
            target: 210.00,
            note: 'VWAP breakout with strong CE OI unwinding at 24,800 strike.',
          ),
          startedAt: now.subtract(const Duration(minutes: 42)),
          isRecording: true,
          tags: const <String>['#Nifty', '#Options', '#ExpirySpecial'],
        ),
        LiveAudioRoom(
          id: 'room_crypto_macro',
          title: 'Crypto Alpha Desk: BTC ATH Retest & Altcoin Liquidity',
          topic: 'Spot ETF inflows, funding rates, and Solana breakout setups',
          host: _marcoSilva,
          category: 'Crypto',
          status: LiveRoomStatus.live,
          listenerCount: 89,
          speakers: const <String>[
            'Marco Silva',
            'Elena Rostova',
            'Dr. Aris Thorne',
          ],
          pinnedSetup: const LivePinnedSetup(
            ticker: 'BTC/USDT',
            side: 'LONG',
            entry: 94200.00,
            stopLoss: 91800.00,
            target: 104000.00,
            note: 'Daily 21 EMA bounce with open interest expansion.',
          ),
          startedAt: now.subtract(const Duration(minutes: 25)),
          isRecording: false,
          tags: const <String>['#Bitcoin', '#Crypto', '#Breakout'],
        ),
        LiveAudioRoom(
          id: 'room_post_expiry',
          title: 'Post-Expiry Debrief & Journaling',
          topic:
              'Analyzing gamma squeezes, mistake reviews, and journaling execution stats',
          host: _elenaRostova,
          category: 'Education',
          status: LiveRoomStatus.scheduled,
          listenerCount: 0,
          speakers: const <String>['Elena Rostova', 'Sarah Chen, Quant'],
          scheduledFor: now.add(const Duration(hours: 4)),
          isRecording: true,
          tags: const <String>['#Debrief', '#RiskManagement', '#Journal'],
        ),
        LiveAudioRoom(
          id: 'room_pre_market',
          title: 'Pre-Market Gameplan: Global Cues & Gift Nifty',
          topic: 'US Fed commentary, crude oil trends, and morning open levels',
          host: _priyaSharma,
          category: 'Macro',
          status: LiveRoomStatus.scheduled,
          listenerCount: 0,
          speakers: const <String>['Priya Sharma', 'Rajesh Patel'],
          scheduledFor: now.add(const Duration(hours: 18)),
          isRecording: true,
          tags: const <String>['#PreMarket', '#Macro', '#Levels'],
        ),
      ];
    } else {
      _liveRooms = <LiveAudioRoom>[];
    }
  }

  /// Marks an in-memory feed post as promoted to a Topic Discussion.
  void linkPostToPromotedDiscussion(String postId, String discussionId) {
    CommunityPost patch(CommunityPost p) =>
        p.id == postId ? p.copyWith(promotedDiscussionId: discussionId) : p;
    _forYouPosts = _forYouPosts.map(patch).toList();
    _followingPosts = _followingPosts.map(patch).toList();
    _signalPosts = _signalPosts.map(patch).toList();
    _schedulePersistCache();
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // Helpers
  // -------------------------------------------------------------------------

  static List<UiCandle> _generateCandles(
    int count,
    double basePrice, {
    bool rising = true,
  }) {
    final rng = math.Random(42);
    final List<UiCandle> candles = <UiCandle>[];
    double price = basePrice;
    for (int i = 0; i < count; i++) {
      final trend = rising ? 0.006 : -0.005;
      final noise = (rng.nextDouble() - 0.48) * 0.03;
      final close = price * (1 + trend + noise);
      final high = math.max(price, close) * (1 + rng.nextDouble() * 0.008);
      final low = math.min(price, close) * (1 - rng.nextDouble() * 0.008);
      final open = price;
      candles.add(
        UiCandle(
          time: DateTime.now().subtract(Duration(minutes: (count - i) * 15)),
          open: open,
          high: high,
          low: low,
          close: close,
          volume: 10000 + rng.nextInt(50000).toDouble(),
        ),
      );
      price = close;
    }
    return candles;
  }

  static List<AppWritingPostAttachment> _buildAttachableRecords() {
    final demo = DemoDataSource.instance;
    return <AppWritingPostAttachment>[
      ...demo.notes().map(AppWritingPostAttachment.note),
      ...demo.trades().map(AppWritingPostAttachment.journal),
      ...demo.strategies().map(AppWritingPostAttachment.strategy),
    ];
  }
}

/// Shared holder for the active app-wide [CommunityRepository] instance so
/// detached overlays, sheets, and secondary routes reuse the warm repository
/// cache and Realtime channel instead of spawning duplicate instances.
class CommunityRepositoryScope {
  CommunityRepositoryScope._();

  static CommunityRepository? _active;

  static CommunityRepository? get active => _active;

  static void register(CommunityRepository repository) {
    _active = repository;
  }

  static void unregister(CommunityRepository repository) {
    if (identical(_active, repository)) {
      _active = null;
    }
  }

  static CommunityRepository resolve([CommunityRepository? provided]) {
    if (provided != null) return provided;
    final current = _active;
    if (current != null && !current._disposed) {
      return current;
    }
    return CommunityRepository();
  }
}
