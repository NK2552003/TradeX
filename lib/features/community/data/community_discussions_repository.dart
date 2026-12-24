import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/models/community_models.dart';

/// Shared accessor for the active [CommunityDiscussionsRepository] so cards
/// across the feed, Topic Hubs, Notes, Journal, Strategies, and Copilot share a
/// single bounded cache instead of issuing duplicate per-widget queries.
class CommunityDiscussionsRepositoryScope {
  CommunityDiscussionsRepositoryScope._();
  static CommunityDiscussionsRepository? _active;
  static final ValueNotifier<CommunityDiscussionsRepository?> _notifier =
      ValueNotifier<CommunityDiscussionsRepository?>(null);

  static CommunityDiscussionsRepository? get active {
    final current = _active;
    if (current == null || current._disposed) return null;
    return current;
  }

  /// Fires whenever the active discussions repository instance changes.
  static ValueListenable<CommunityDiscussionsRepository?> get listenable =>
      _notifier;

  /// Returns the currently registered repository, or lazily instantiates and
  /// registers a shared bounded instance so surfaces outside Community (Notes,
  /// Journal, Strategies, Copilot) can link and preview discussions on demand.
  static CommunityDiscussionsRepository ensureActive({bool autoFetch = false}) {
    final existing = active;
    if (existing != null) return existing;
    final created = CommunityDiscussionsRepository(autoFetch: autoFetch);
    register(created);
    return created;
  }

  static void register(CommunityDiscussionsRepository repo) {
    if (repo._disposed || identical(_active, repo)) return;
    _active = repo;
    _notifier.value = repo;
  }

  static void unregister(CommunityDiscussionsRepository repo) {
    if (identical(_active, repo)) {
      _active = null;
      _notifier.value = null;
    }
  }
}

class _CachedListEntry {
  _CachedListEntry(this.ids, this.fetchedAt, this.hasMore);
  final List<String> ids;
  final DateTime fetchedAt;
  final bool hasMore;
}

/// Bounded, cached, deduplicated repository for AlphaJournal Topic Discussions.
///
/// Mirrors GitHub Discussions mechanics (categories, Q&A Accepted Answers,
/// upvoting, threaded replies, Watch/Subscribe, Bull/Neutral/Bear consensus,
/// and Feed <-> Discussion bridging) with full Supabase RPC persistence and a
/// deterministic local fallback for offline/test environments.
class CommunityDiscussionsRepository extends ChangeNotifier {
  CommunityDiscussionsRepository({
    bool autoFetch = true,
    bool seedWhenUnconfigured = true,
  }) : _disposed = false {
    if (!SupabaseConfig.isConfigured && seedWhenUnconfigured) {
      _seedDemoDiscussions();
    }
    if (autoFetch && SupabaseConfig.isConfigured) {
      unawaited(loadDiscussions());
    }
  }

  static const Duration _cacheTtl = Duration(seconds: 45);
  static const int defaultPageSize = 12;
  static const int defaultReplyPageSize = 25;

  final Map<String, CommunityDiscussion> _byId =
      <String, CommunityDiscussion>{};
  final Map<String, List<CommunityDiscussionReply>> _repliesByDiscussion =
      <String, List<CommunityDiscussionReply>>{};
  final Map<String, Map<String, CommunityDiscussionReply>>
  _flatRepliesByDiscussion =
      <String, Map<String, CommunityDiscussionReply>>{};
  final Map<String, DateTime> _repliesFetchedAt = <String, DateTime>{};
  final Map<String, bool> _repliesHasMore = <String, bool>{};
  final Map<String, Future<List<CommunityDiscussionReply>>> _inFlightReplies =
      <String, Future<List<CommunityDiscussionReply>>>{};
  final Map<String, _CachedListEntry> _listCache =
      <String, _CachedListEntry>{};
  final Map<String, _CachedListEntry> _pageCache =
      <String, _CachedListEntry>{};
  final Map<String, Future<List<CommunityDiscussion>>> _inFlightLists =
      <String, Future<List<CommunityDiscussion>>>{};
  final Map<String, Future<CommunityDiscussion?>> _inFlightById =
      <String, Future<CommunityDiscussion?>>{};
  final Set<String> _missingIds = <String>{};
  final Set<String> _viewedIds = <String>{};
  final List<CommunityDiscussionReport> _adminReports =
      <CommunityDiscussionReport>[];
  final Map<String, List<CommunityDiscussionModLogEntry>> _modLogByDiscussion =
      <String, List<CommunityDiscussionModLogEntry>>{};

  int _nextLocalNumber = 105;
  bool _loading = false;
  String? _lastError;
  bool _disposed;

  bool get isLoading => _loading;
  bool get isDisposed => _disposed;
  String? get lastError => _lastError;

  List<CommunityDiscussionReport> get adminReports =>
      List<CommunityDiscussionReport>.unmodifiable(_adminReports);

  int get openReportsCount => _adminReports.where((r) => r.isOpen).length;

  List<CommunityDiscussionModLogEntry> modLogFor(String discussionId) =>
      List<CommunityDiscussionModLogEntry>.unmodifiable(
        _modLogByDiscussion[discussionId] ??
            const <CommunityDiscussionModLogEntry>[],
      );

  /// Top hot discussions for quick-jump sidebars and discovery widgets.
  List<CommunityDiscussion> hotDiscussions({int limit = 4}) {
    final active = cachedDiscussions(
      filter: CommunityDiscussionFilterMode.all,
      sort: CommunityDiscussionSort.hot,
    );
    return active.take(limit).toList(growable: false);
  }

  List<CommunityDiscussion> get allDiscussions =>
      List<CommunityDiscussion>.unmodifiable(_byId.values);

  CommunityDiscussion? findById(String id) => _byId[id];

  /// True when the server explicitly returned no visible row for [id].
  bool isKnownMissing(String id) => _missingIds.contains(id);

  CommunityDiscussionSummary? summaryForId(String id) =>
      _byId[id]?.toSummary();

  List<CommunityDiscussionReply> repliesFor(String discussionId) =>
      List<CommunityDiscussionReply>.unmodifiable(
        _repliesByDiscussion[discussionId] ?? const <CommunityDiscussionReply>[],
      );

  bool hasMoreRepliesFor(String discussionId) =>
      _repliesHasMore[discussionId] ?? false;

  bool hasLoadedReplies(String discussionId) =>
      !SupabaseConfig.isConfigured ||
      _repliesFetchedAt.containsKey(discussionId);

  bool isLoadingRepliesFor(String discussionId) =>
      _inFlightReplies.keys.any((k) => k.startsWith('$discussionId|'));

  int loadedReplyCountFor(String discussionId) =>
      _flatRepliesByDiscussion[discussionId]?.length ??
      repliesFor(discussionId).fold<int>(
        0,
        (int sum, CommunityDiscussionReply r) => sum + 1 + r.replies.length,
      );

  void _invalidateListCaches() {
    _listCache.clear();
    _pageCache.clear();
  }

  int countForTopic(String topicSlug) {
    final clean = _normalizeSlug(topicSlug);
    return _byId.values
        .where((d) => _normalizeSlug(d.topicSlug) == clean)
        .length;
  }

  String _cacheKey({
    String? topicSlug,
    CommunityDiscussionCategory? category,
    CommunityDiscussionFilterMode filter = CommunityDiscussionFilterMode.all,
    String? tag,
    String? ticker,
    String? query,
    CommunityDiscussionSort sort = CommunityDiscussionSort.hot,
  }) =>
      '${_normalizeSlug(topicSlug ?? '')}|${category?.slug ?? ''}|${filter.slug ?? ''}|'
      '${(tag ?? '').trim().toLowerCase()}|${(ticker ?? '').trim().toUpperCase()}|'
      '${(query ?? '').trim().toLowerCase()}|${sort.slug}';

  bool hasMoreFor({
    String? topicSlug,
    CommunityDiscussionCategory? category,
    CommunityDiscussionFilterMode filter = CommunityDiscussionFilterMode.all,
    String? tag,
    String? ticker,
    String? query,
    CommunityDiscussionSort sort = CommunityDiscussionSort.hot,
  }) {
    final key = _cacheKey(
      topicSlug: topicSlug,
      category: category,
      filter: filter,
      tag: tag,
      ticker: ticker,
      query: query,
      sort: sort,
    );
    return _listCache[key]?.hasMore ?? false;
  }

  /// Whether at least one bounded server response is currently cached for this
  /// query (used to display skeletons instead of a premature empty state).
  bool hasCachedQuery({
    String? topicSlug,
    CommunityDiscussionCategory? category,
    CommunityDiscussionFilterMode filter = CommunityDiscussionFilterMode.all,
    String? tag,
    String? ticker,
    String? query,
    CommunityDiscussionSort sort = CommunityDiscussionSort.hot,
    int? offset,
    int limit = defaultPageSize,
  }) {
    if (!SupabaseConfig.isConfigured) return true;
    final key = _cacheKey(
      topicSlug: topicSlug,
      category: category,
      filter: filter,
      tag: tag,
      ticker: ticker,
      query: query,
      sort: sort,
    );
    if (offset != null) {
      return _pageCache.containsKey('$key|$offset|$limit');
    }
    return _listCache.containsKey(key);
  }

  /// Whether a specific zero-based page offset still has a fresh cached entry.
  bool hasFreshPage({
    String? topicSlug,
    CommunityDiscussionCategory? category,
    CommunityDiscussionFilterMode filter = CommunityDiscussionFilterMode.all,
    String? tag,
    String? ticker,
    String? query,
    CommunityDiscussionSort sort = CommunityDiscussionSort.hot,
    required int offset,
    int limit = defaultPageSize,
  }) {
    if (!SupabaseConfig.isConfigured) return true;
    final key = _cacheKey(
      topicSlug: topicSlug,
      category: category,
      filter: filter,
      tag: tag,
      ticker: ticker,
      query: query,
      sort: sort,
    );
    final entry = _pageCache['$key|$offset|$limit'];
    return entry != null &&
        DateTime.now().difference(entry.fetchedAt) < _cacheTtl;
  }

  /// Returns cached discussions for a single bounded page window (`offset` +
  /// `limit`), falling back to slicing [cachedDiscussions] offline/unconfigured.
  List<CommunityDiscussion> cachedPageDiscussions({
    String? topicSlug,
    CommunityDiscussionCategory? category,
    CommunityDiscussionFilterMode filter = CommunityDiscussionFilterMode.all,
    String? tag,
    String? ticker,
    String? query,
    CommunityDiscussionSort sort = CommunityDiscussionSort.hot,
    String? currentUserId,
    required int page,
    int pageSize = defaultPageSize,
  }) {
    final int safePage = page < 0 ? 0 : page;
    final int safeLimit = pageSize.clamp(1, 50);
    final int offset = safePage * safeLimit;
    if (SupabaseConfig.isConfigured) {
      final key = _cacheKey(
        topicSlug: topicSlug,
        category: category,
        filter: filter,
        tag: tag,
        ticker: ticker,
        query: query,
        sort: sort,
      );
      final entry = _pageCache['$key|$offset|$safeLimit'];
      if (entry != null) {
        return entry.ids
            .map((id) => _byId[id])
            .whereType<CommunityDiscussion>()
            .where(
              (d) =>
                  filter == CommunityDiscussionFilterMode.moderationQueue ||
                  !d.isHiddenByModeration,
            )
            .toList(growable: false);
      }
    }
    final all = cachedDiscussions(
      topicSlug: topicSlug,
      category: category,
      filter: filter,
      tag: tag,
      ticker: ticker,
      query: query,
      sort: sort,
      currentUserId: currentUserId,
    );
    if (offset >= all.length) return const <CommunityDiscussion>[];
    final int end = (offset + safeLimit).clamp(0, all.length);
    return all.sublist(offset, end);
  }

  bool hasMoreAfterPage({
    String? topicSlug,
    CommunityDiscussionCategory? category,
    CommunityDiscussionFilterMode filter = CommunityDiscussionFilterMode.all,
    String? tag,
    String? ticker,
    String? query,
    CommunityDiscussionSort sort = CommunityDiscussionSort.hot,
    String? currentUserId,
    required int page,
    int pageSize = defaultPageSize,
  }) {
    final int safePage = page < 0 ? 0 : page;
    final int safeLimit = pageSize.clamp(1, 50);
    final int offset = safePage * safeLimit;
    if (SupabaseConfig.isConfigured) {
      final key = _cacheKey(
        topicSlug: topicSlug,
        category: category,
        filter: filter,
        tag: tag,
        ticker: ticker,
        query: query,
        sort: sort,
      );
      final entry = _pageCache['$key|$offset|$safeLimit'];
      if (entry != null) return entry.hasMore;
    }
    final all = cachedDiscussions(
      topicSlug: topicSlug,
      category: category,
      filter: filter,
      tag: tag,
      ticker: ticker,
      query: query,
      sort: sort,
      currentUserId: currentUserId,
    );
    return offset + safeLimit < all.length ||
        hasMoreFor(
          topicSlug: topicSlug,
          category: category,
          filter: filter,
          tag: tag,
          ticker: ticker,
          query: query,
          sort: sort,
        );
  }

  /// Synchronously filters cached discussions for instant UI responsiveness.
  List<CommunityDiscussion> cachedDiscussions({
    String? topicSlug,
    CommunityDiscussionCategory? category,
    CommunityDiscussionFilterMode filter = CommunityDiscussionFilterMode.all,
    String? tag,
    String? ticker,
    String? query,
    CommunityDiscussionSort sort = CommunityDiscussionSort.hot,
    String? currentUserId,
  }) {
    final cleanTopic = topicSlug == null ? '' : _normalizeSlug(topicSlug);
    final cleanTag = (tag ?? '').trim().replaceFirst(RegExp(r'^#+'), '').toLowerCase();
    final cleanTicker = (ticker ?? '').trim().replaceFirst(RegExp(r'^\$+'), '').toUpperCase();
    final cleanQuery = (query ?? '').trim().toLowerCase();

    final filtered = _byId.values.where((d) {
      if (filter == CommunityDiscussionFilterMode.moderationQueue) {
        if (!d.isHiddenByModeration &&
            !_adminReports.any((r) => r.isOpen && r.discussionId == d.id)) {
          return false;
        }
      } else if (d.isHiddenByModeration) {
        return false;
      }
      if (cleanTopic.isNotEmpty && _normalizeSlug(d.topicSlug) != cleanTopic) {
        return false;
      }
      if (category != null && d.category != category) return false;
      switch (filter) {
        case CommunityDiscussionFilterMode.all:
        case CommunityDiscussionFilterMode.moderationQueue:
          break;
        case CommunityDiscussionFilterMode.open:
          if (d.status != CommunityDiscussionStatus.open) return false;
        case CommunityDiscussionFilterMode.answered:
          if (!d.isAnswered) return false;
        case CommunityDiscussionFilterMode.unanswered:
          if (d.isAnswered || d.status != CommunityDiscussionStatus.open) {
            return false;
          }
        case CommunityDiscussionFilterMode.watching:
          if (!d.isSubscribed) return false;
        case CommunityDiscussionFilterMode.saved:
          if (!d.isBookmarked) return false;
        case CommunityDiscussionFilterMode.pinned:
          if (!d.isPinned) return false;
        case CommunityDiscussionFilterMode.mine:
          if (currentUserId == null || d.author.id != currentUserId) {
            return false;
          }
      }
      if (cleanTag.isNotEmpty &&
          !d.tags.any((t) => t.toLowerCase() == cleanTag)) {
        return false;
      }
      if (cleanTicker.isNotEmpty &&
          !d.tickers.any((t) => t.toUpperCase() == cleanTicker)) {
        return false;
      }
      if (cleanQuery.isNotEmpty) {
        final haystack =
            '${d.title} ${d.body} ${d.topicName} ${d.tickers.join(' ')} ${d.tags.join(' ')} #${d.discussionNumber}'
                .toLowerCase();
        if (!haystack.contains(cleanQuery)) return false;
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
      switch (sort) {
        case CommunityDiscussionSort.top:
          final cmp = b.upvotesCount.compareTo(a.upvotesCount);
          if (cmp != 0) return cmp;
          return b.lastActivityAt.compareTo(a.lastActivityAt);
        case CommunityDiscussionSort.mostDiscussed:
          final cmp = b.repliesCount.compareTo(a.repliesCount);
          if (cmp != 0) return cmp;
          return b.lastActivityAt.compareTo(a.lastActivityAt);
        case CommunityDiscussionSort.newest:
          return b.createdAt.compareTo(a.createdAt);
        case CommunityDiscussionSort.hot:
          final scoreA =
              (a.upvotesCount * 2 + a.repliesCount * 3 + a.sharesCount * 4);
          final scoreB =
              (b.upvotesCount * 2 + b.repliesCount * 3 + b.sharesCount * 4);
          final cmp = scoreB.compareTo(scoreA);
          if (cmp != 0) return cmp;
          return b.lastActivityAt.compareTo(a.lastActivityAt);
      }
    });
    return filtered;
  }

  /// Loads discussions via bounded, deduplicated server RPC (or cache if fresh).
  Future<List<CommunityDiscussion>> loadDiscussions({
    String? topicSlug,
    CommunityDiscussionCategory? category,
    CommunityDiscussionFilterMode filter = CommunityDiscussionFilterMode.all,
    String? tag,
    String? ticker,
    String? query,
    CommunityDiscussionSort sort = CommunityDiscussionSort.hot,
    int limit = defaultPageSize,
    int offset = 0,
    bool force = false,
  }) async {
    final key = _cacheKey(
      topicSlug: topicSlug,
      category: category,
      filter: filter,
      tag: tag,
      ticker: ticker,
      query: query,
      sort: sort,
    );

    if (!SupabaseConfig.isConfigured) {
      return cachedDiscussions(
        topicSlug: topicSlug,
        category: category,
        filter: filter,
        tag: tag,
        ticker: ticker,
        query: query,
        sort: sort,
      );
    }

    final int safeLimit = limit.clamp(1, 49);
    final int safeOffset = offset < 0 ? 0 : offset;
    final String pageKey = '$key|$safeOffset|$safeLimit';
    if (!force) {
      final cachedPage = _pageCache[pageKey];
      if (cachedPage != null &&
          DateTime.now().difference(cachedPage.fetchedAt) < _cacheTtl) {
        return cachedPage.ids
            .map((id) => _byId[id])
            .whereType<CommunityDiscussion>()
            .toList(growable: false);
      }
      if (safeOffset == 0) {
        final cached = _listCache[key];
        if (cached != null &&
            DateTime.now().difference(cached.fetchedAt) < _cacheTtl) {
          return cached.ids
              .take(safeLimit)
              .map((id) => _byId[id])
              .whereType<CommunityDiscussion>()
              .toList(growable: false);
        }
      }
    }

    final flightKey = pageKey;
    final pending = _inFlightLists[flightKey];
    if (pending != null) return pending;

    final future = _fetchDiscussionsRemote(
      cacheKey: key,
      pageKey: pageKey,
      topicSlug: topicSlug,
      category: category,
      filter: filter,
      tag: tag,
      ticker: ticker,
      query: query,
      sort: sort,
      limit: safeLimit,
      offset: safeOffset,
    );
    _inFlightLists[flightKey] = future;
    try {
      return await future;
    } finally {
      _inFlightLists.remove(flightKey);
    }
  }

  Future<List<CommunityDiscussion>> _fetchDiscussionsRemote({
    required String cacheKey,
    required String pageKey,
    String? topicSlug,
    CommunityDiscussionCategory? category,
    required CommunityDiscussionFilterMode filter,
    String? tag,
    String? ticker,
    String? query,
    required CommunityDiscussionSort sort,
    required int limit,
    required int offset,
  }) async {
    _loading = true;
    _lastError = null;
    _safeNotify();
    try {
      final client = SupabaseConfig.client!;
      // Fetch limit + 1 to detect whether another page exists without issuing
      // a wasted follow-up RPC on exact page boundaries.
      final int requestLimit = (limit + 1).clamp(2, 50);
      final dynamic raw = await client.rpc(
        'search_community_discussions',
        params: <String, dynamic>{
          'p_topic_slug': topicSlug?.trim().isEmpty == true ? null : topicSlug,
          'p_category': category?.slug,
          'p_status': filter.slug,
          'p_tag': tag?.trim().isEmpty == true ? null : tag,
          'p_ticker': ticker?.trim().isEmpty == true ? null : ticker,
          'p_query': query?.trim().isEmpty == true ? null : query,
          'p_sort': sort.slug,
          'p_limit': requestLimit,
          'p_offset': offset,
        },
      );
      final List<dynamic> rows = raw is List ? raw : const <dynamic>[];
      final bool hasMore = rows.length > limit;
      final List<dynamic> pageRows = hasMore ? rows.take(limit).toList() : rows;
      final List<CommunityDiscussion> parsed = <CommunityDiscussion>[];
      for (final item in pageRows) {
        if (item is Map) {
          final disc = _parseRpcDiscussion(Map<String, dynamic>.from(item));
          _byId[disc.id] = disc;
          parsed.add(disc);
        }
      }
      final now = DateTime.now();
      final pageIds = parsed.map((e) => e.id).toList(growable: false);
      _pageCache[pageKey] = _CachedListEntry(pageIds, now, hasMore);
      final prev = offset > 0
          ? _listCache[cacheKey]?.ids ?? const <String>[]
          : const <String>[];
      final mergedIds = <String>{...prev, ...pageIds}.toList(growable: false);
      _listCache[cacheKey] = _CachedListEntry(mergedIds, now, hasMore);
      _loading = false;
      _safeNotify();
      return parsed;
    } catch (e) {
      _loading = false;
      _lastError = 'Could not load discussions right now.';
      debugPrint('[CommunityDiscussionsRepository] loadDiscussions error: $e');
      _safeNotify();
      return cachedDiscussions(
        topicSlug: topicSlug,
        category: category,
        filter: filter,
        tag: tag,
        ticker: ticker,
        query: query,
        sort: sort,
      );
    }
  }

  static const String _discussionRichSelectCols =
      'id, discussion_number, topic_slug, author_id, category, status, '
      'title, body, tickers, tags, trade_setup, writing_ref, '
      'image_urls, views_count, bookmarks_count, participants_count, '
      'poll_question, poll_options, poll_closes_at, '
      'moderation_status, moderation_note, '
      'accepted_reply_id, is_pinned, lock_reason, upvotes_count, '
      'replies_count, shares_count, bull_votes_count, '
      'neutral_votes_count, bear_votes_count, edited_at, '
      'last_activity_at, created_at';

  static const String _discussionFallbackSelectCols =
      'id, discussion_number, topic_slug, author_id, category, status, '
      'title, body, tickers, tags, trade_setup, writing_ref, '
      'accepted_reply_id, is_pinned, lock_reason, upvotes_count, '
      'replies_count, shares_count, bull_votes_count, '
      'neutral_votes_count, bear_votes_count, edited_at, '
      'last_activity_at, created_at';

  /// Best-effort bounded metadata hydration for direct `community_discussions`
  /// table queries (which do not embed `profiles` via FK because `author_id`
  /// references `auth.users`). Never throws so missing optional metadata never
  /// drops a valid discussion preview card.
  Future<void> _enrichDiscussionRowsWithMeta(
    dynamic client,
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty) return;
    final Set<String> authorIds = <String>{};
    final Set<String> topicSlugs = <String>{};
    for (final row in rows) {
      final existing = _byId[row['id']?.toString() ?? ''];
      final String aid = row['author_id']?.toString().trim() ?? '';
      if (aid.isNotEmpty &&
          row['author_display_name'] == null &&
          (existing == null || existing.author.displayName == 'Trader')) {
        authorIds.add(aid);
      }
      final String slug = row['topic_slug']?.toString().trim() ?? '';
      if (slug.isNotEmpty &&
          row['topic_name'] == null &&
          (existing == null || existing.topicName == slug)) {
        topicSlugs.add(slug);
      }
    }

    final Map<String, Map<String, dynamic>> profilesById =
        <String, Map<String, dynamic>>{};
    final Map<String, Map<String, dynamic>> topicsBySlug =
        <String, Map<String, dynamic>>{};

    await Future.wait<void>(<Future<void>>[
      if (authorIds.isNotEmpty)
        () async {
          try {
            final res = await client
                .from('profiles')
                .select(
                  'id, handle, display_name, avatar_url, role, subscription_tier',
                )
                .inFilter('id', authorIds.take(40).toList(growable: false))
                .limit(40);
            for (final item in (res as List).whereType<Map>()) {
              final map = Map<String, dynamic>.from(item);
              final id = map['id']?.toString() ?? '';
              if (id.isNotEmpty) profilesById[id] = map;
            }
          } catch (_) {}
        }(),
      if (topicSlugs.isNotEmpty)
        () async {
          try {
            final res = await client
                .from('community_topics')
                .select('slug, name, emoji')
                .inFilter('slug', topicSlugs.take(40).toList(growable: false))
                .limit(40);
            for (final item in (res as List).whereType<Map>()) {
              final map = Map<String, dynamic>.from(item);
              final slug = map['slug']?.toString() ?? '';
              if (slug.isNotEmpty) topicsBySlug[slug] = map;
            }
          } catch (_) {}
        }(),
    ]);

    for (final row in rows) {
      final profile = profilesById[row['author_id']?.toString().trim() ?? ''];
      if (profile != null) {
        row['author_handle'] ??= profile['handle'];
        row['author_display_name'] ??= profile['display_name'];
        row['author_avatar_url'] ??= profile['avatar_url'];
        row['author_role'] ??= profile['role'];
        row['author_tier'] ??= profile['subscription_tier'];
      }
      final topic = topicsBySlug[row['topic_slug']?.toString().trim() ?? ''];
      if (topic != null) {
        row['topic_name'] ??= topic['name'];
        row['topic_emoji'] ??= topic['emoji'];
      }
    }
  }

  /// Bounded batch lookup for embedded discussion preview cards across a feed
  /// page (avoids per-card duplicate queries and hydrates discussions even when
  /// the Discussions board uses `autoFetch: false` or the thread is past page 1).
  Future<Map<String, CommunityDiscussion>> fetchDiscussionsByIds(
    Iterable<String> ids, {
    bool force = false,
  }) async {
    final List<String> cleanIds = ids
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .take(40)
        .toList(growable: false);
    if (cleanIds.isEmpty) return const <String, CommunityDiscussion>{};

    final Map<String, CommunityDiscussion> resolved =
        <String, CommunityDiscussion>{};
    final List<String> toFetch = <String>[];
    final List<Future<void>> pendingWaits = <Future<void>>[];

    for (final id in cleanIds) {
      final cached = _byId[id];
      if (!force && cached != null) {
        resolved[id] = cached;
        continue;
      }
      if (!SupabaseConfig.isConfigured) continue;
      if (!force && _missingIds.contains(id)) continue;
      final inFlight = _inFlightById[id];
      if (inFlight != null) {
        pendingWaits.add(
          inFlight.then((d) {
            if (d != null) resolved[id] = d;
          }),
        );
        continue;
      }
      toFetch.add(id);
    }

    if (toFetch.isNotEmpty && SupabaseConfig.isConfigured) {
      final Map<String, Completer<CommunityDiscussion?>> completers =
          <String, Completer<CommunityDiscussion?>>{
            for (final id in toFetch) id: Completer<CommunityDiscussion?>(),
          };
      for (final entry in completers.entries) {
        _inFlightById[entry.key] = entry.value.future;
      }
      try {
        final client = SupabaseConfig.client!;
        List<dynamic> rawRows;
        try {
          rawRows =
              await client
                      .from('community_discussions')
                      .select(_discussionRichSelectCols)
                      .inFilter('id', toFetch)
                      .limit(toFetch.length)
                  as List<dynamic>;
        } catch (_) {
          rawRows =
              await client
                      .from('community_discussions')
                      .select(_discussionFallbackSelectCols)
                      .inFilter('id', toFetch)
                      .limit(toFetch.length)
                  as List<dynamic>;
        }
        final List<Map<String, dynamic>> maps = rawRows
            .whereType<Map>()
            .map((r) => Map<String, dynamic>.from(r))
            .toList(growable: false);
        await _enrichDiscussionRowsWithMeta(client, maps);
        final Set<String> returnedIds = <String>{};
        for (final map in maps) {
          final id = map['id']?.toString() ?? '';
          if (id.isEmpty) continue;
          final disc = _parseRpcDiscussion(map, existing: _byId[id]);
          _byId[id] = disc;
          _missingIds.remove(id);
          resolved[id] = disc;
          returnedIds.add(id);
        }
        for (final id in toFetch) {
          if (!returnedIds.contains(id)) {
            _missingIds.add(id);
          }
          completers[id]!.complete(resolved[id]);
        }
        if (returnedIds.isNotEmpty || toFetch.length > returnedIds.length) {
          _safeNotify();
        }
      } catch (e) {
        debugPrint(
          '[CommunityDiscussionsRepository] fetchDiscussionsByIds error: $e',
        );
        for (final id in toFetch) {
          final fallback = _byId[id];
          if (fallback != null) resolved[id] = fallback;
          if (!completers[id]!.isCompleted) {
            completers[id]!.complete(fallback);
          }
        }
      } finally {
        for (final entry in completers.entries) {
          if (identical(_inFlightById[entry.key], entry.value.future)) {
            _inFlightById.remove(entry.key);
          }
        }
      }
    }

    if (pendingWaits.isNotEmpty) {
      await Future.wait<void>(pendingWaits);
    }
    return resolved;
  }

  /// Bounded batch lookup for standout quoted discussion replies referenced by
  /// feed posts (`quoted_discussion_reply_id`).
  Future<Map<String, CommunityDiscussionReply>> fetchRepliesByIds(
    Iterable<String> replyIds,
  ) async {
    final List<String> cleanIds = replyIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .take(40)
        .toList(growable: false);
    if (cleanIds.isEmpty) return const <String, CommunityDiscussionReply>{};

    final Map<String, CommunityDiscussionReply> resolved =
        <String, CommunityDiscussionReply>{};
    final List<String> toFetch = <String>[];
    for (final id in cleanIds) {
      CommunityDiscussionReply? cached;
      for (final map in _flatRepliesByDiscussion.values) {
        final hit = map[id];
        if (hit != null) {
          cached = hit;
          break;
        }
      }
      if (cached != null) {
        resolved[id] = cached;
      } else if (SupabaseConfig.isConfigured) {
        toFetch.add(id);
      }
    }
    if (toFetch.isEmpty) return resolved;

    try {
      final client = SupabaseConfig.client!;
      final raw = await client
          .from('community_discussion_replies')
          .select(
            'id, discussion_id, parent_reply_id, author_id, body, is_accepted, upvotes_count, created_at',
          )
          .inFilter('id', toFetch)
          .limit(toFetch.length);
      final List<Map<String, dynamic>> rows = (raw as List)
          .whereType<Map>()
          .map((r) => Map<String, dynamic>.from(r))
          .toList(growable: false);
      final Set<String> authorIds = rows
          .map((r) => r['author_id']?.toString().trim() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet();
      final Map<String, Map<String, dynamic>> profilesById =
          <String, Map<String, dynamic>>{};
      if (authorIds.isNotEmpty) {
        try {
          final profRaw = await client
              .from('profiles')
              .select('id, handle, display_name, avatar_url, role, subscription_tier')
              .inFilter('id', authorIds.take(40).toList(growable: false))
              .limit(40);
          for (final item in (profRaw as List).whereType<Map>()) {
            final map = Map<String, dynamic>.from(item);
            final id = map['id']?.toString() ?? '';
            if (id.isNotEmpty) profilesById[id] = map;
          }
        } catch (_) {}
      }
      for (final r in rows) {
        final id = r['id']?.toString() ?? '';
        final discId = r['discussion_id']?.toString() ?? '';
        if (id.isEmpty || discId.isEmpty) continue;
        final aid = r['author_id']?.toString() ?? '';
        final prof = profilesById[aid];
        resolved[id] = CommunityDiscussionReply(
          id: id,
          discussionId: discId,
          parentReplyId: r['parent_reply_id']?.toString(),
          author: CommunityAuthor(
            id: aid,
            handle: prof?['handle']?.toString() ?? 'trader',
            displayName: prof?['display_name']?.toString() ?? 'Trader',
            avatarUrl: prof?['avatar_url']?.toString(),
            userRole: _parseRole(prof?['role']?.toString()),
            subscriptionTier: prof?['subscription_tier']?.toString() ?? 'free',
          ),
          body: r['body']?.toString() ?? '',
          createdAt:
              DateTime.tryParse(r['created_at']?.toString() ?? '') ??
              DateTime.now(),
          upvotesCount: (r['upvotes_count'] as num?)?.toInt() ?? 0,
          isAccepted: r['is_accepted'] == true,
        );
      }
    } catch (e) {
      debugPrint(
        '[CommunityDiscussionsRepository] fetchRepliesByIds error: $e',
      );
    }
    return resolved;
  }

  /// Fetches a single discussion by ID (used by deep links and embedded Feed cards).
  Future<CommunityDiscussion?> fetchDiscussionById(
    String id, {
    bool force = false,
  }) async {
    if (!force && _byId.containsKey(id)) return _byId[id];
    if (!SupabaseConfig.isConfigured) return _byId[id];
    if (!force && _missingIds.contains(id)) return null;
    final pending = _inFlightById[id];
    if (pending != null) return pending;

    final future = () async {
      try {
        final client = SupabaseConfig.client!;
        Map<String, dynamic>? map;
        try {
          final row = await client
              .from('community_discussions')
              .select(_discussionRichSelectCols)
              .eq('id', id)
              .maybeSingle();
          if (row != null) map = Map<String, dynamic>.from(row);
        } catch (_) {
          // Graceful fallback if power-enhancement columns are not yet applied.
          final row = await client
              .from('community_discussions')
              .select(_discussionFallbackSelectCols)
              .eq('id', id)
              .maybeSingle();
          if (row != null) map = Map<String, dynamic>.from(row);
        }
        if (map == null) {
          _missingIds.add(id);
          _safeNotify();
          return _byId[id];
        }
        await _enrichDiscussionRowsWithMeta(client, <Map<String, dynamic>>[map]);
        var disc = _parseRpcDiscussion(map, existing: _byId[id]);

        // Hydrate reactions, bookmark state, and poll votes in parallel.
        final viewer = client.auth.currentUser?.id;
        try {
          final rxRows = await client
              .from('community_discussion_reactions')
              .select('emoji, user_id')
              .eq('discussion_id', id)
              .limit(300);
          final counts = <String, int>{};
          final mine = <String>{};
          for (final r in (rxRows as List).whereType<Map>()) {
            final emoji = r['emoji']?.toString() ?? '';
            if (emoji.isEmpty) continue;
            counts[emoji] = (counts[emoji] ?? 0) + 1;
            if (viewer != null && r['user_id']?.toString() == viewer) {
              mine.add(emoji);
            }
          }
          disc = disc.copyWith(reactions: counts, viewerReactions: mine);
        } catch (_) {}

        if (viewer != null) {
          try {
            final bm = await client
                .from('community_discussion_bookmarks')
                .select('discussion_id')
                .eq('discussion_id', id)
                .eq('user_id', viewer)
                .maybeSingle();
            disc = disc.copyWith(isBookmarked: bm != null);
          } catch (_) {}
        }

        if (disc.poll != null) {
          try {
            final pollVotes = await client
                .from('community_discussion_poll_votes')
                .select('option_id, user_id')
                .eq('discussion_id', id)
                .limit(500);
            final tally = <String, int>{};
            String? viewerOpt;
            for (final v in (pollVotes as List).whereType<Map>()) {
              final opt = v['option_id']?.toString() ?? '';
              if (opt.isEmpty) continue;
              tally[opt] = (tally[opt] ?? 0) + 1;
              if (viewer != null && v['user_id']?.toString() == viewer) {
                viewerOpt = opt;
              }
            }
            disc = disc.copyWith(
              poll: disc.poll!.copyWith(
                viewerOptionId: viewerOpt,
                options: disc.poll!.options
                    .map((o) => o.copyWith(votesCount: tally[o.id] ?? 0))
                    .toList(growable: false),
              ),
            );
          } catch (_) {}
        }

        _byId[disc.id] = disc;
        _missingIds.remove(disc.id);
        _safeNotify();
        return disc;
      } catch (e) {
        debugPrint('[CommunityDiscussionsRepository] fetchById error: $e');
        return _byId[id];
      }
    }();
    _inFlightById[id] = future;
    try {
      return await future;
    } finally {
      _inFlightById.remove(id);
    }
  }

  /// Creates a new Topic Discussion.
  Future<CommunityDiscussion> createDiscussion({
    required String topicSlug,
    required String topicName,
    String topicEmoji = '💬',
    required CommunityDiscussionCategory category,
    required String title,
    required String body,
    required CommunityAuthor author,
    List<String> tickers = const <String>[],
    List<String> tags = const <String>[],
    CommunityTradeSetup? tradeSetup,
    AppWritingPostAttachment? attachment,
    List<String> imageUrls = const <String>[],
    CommunityDiscussionPoll? poll,
  }) async {
    final cleanTitle = title.trim();
    final cleanBody = body.trim();
    if (cleanTitle.length < 6) {
      throw ArgumentError('Title must be at least 6 characters.');
    }
    if (cleanBody.length < 10) {
      throw ArgumentError('Description must be at least 10 characters.');
    }
    final normalizedSlug = _normalizeSlug(topicSlug.isEmpty ? topicName : topicSlug);
    final cleanTickers = tickers
        .map((t) => t.trim().replaceFirst(RegExp(r'^\$+'), '').toUpperCase())
        .where((t) => t.isNotEmpty)
        .toSet()
        .take(8)
        .toList(growable: false);
    final cleanTags = tags
        .map((t) => CommunityTag.normalizeSlug(t))
        .where((t) => t.length >= 2)
        .toSet()
        .take(10)
        .toList(growable: false);
    final cleanImages = imageUrls
        .map((u) => u.trim())
        .where((u) => u.startsWith('https://'))
        .toSet()
        .take(4)
        .toList(growable: false);

    final now = DateTime.now();
    final id = SupabaseConfig.isConfigured
        ? const Uuid().v4()
        : 'disc_${now.millisecondsSinceEpoch}_$_nextLocalNumber';

    var created = CommunityDiscussion(
      id: id,
      discussionNumber: _nextLocalNumber++,
      topicSlug: normalizedSlug,
      topicName: topicName.trim().isEmpty ? normalizedSlug : topicName.trim(),
      topicEmoji: topicEmoji,
      author: author,
      category: category,
      status: CommunityDiscussionStatus.open,
      title: cleanTitle,
      body: cleanBody,
      createdAt: now,
      lastActivityAt: now,
      tickers: cleanTickers,
      tags: cleanTags,
      tradeSetup: tradeSetup,
      attachment: attachment,
      imageUrls: cleanImages,
      poll: poll,
      isSubscribed: true,
    );

    if (SupabaseConfig.isConfigured) {
      final client = SupabaseConfig.client!;
      final actor = client.auth.currentUser?.id;
      if (actor == null) {
        throw StateError('Please sign in to start a discussion.');
      }
      final payload = <String, dynamic>{
        'id': id,
        'topic_slug': normalizedSlug,
        'author_id': actor,
        'category': category.slug,
        'title': cleanTitle,
        'body': cleanBody,
        'tickers': cleanTickers,
        'tags': cleanTags,
        if (cleanImages.isNotEmpty) 'image_urls': cleanImages,
        if (poll != null && poll.options.length >= 2) ...<String, dynamic>{
          'poll_question': poll.question.trim(),
          'poll_options': poll.options
              .map((o) => <String, dynamic>{'id': o.id, 'label': o.label})
              .toList(growable: false),
          if (poll.closesAt != null)
            'poll_closes_at': poll.closesAt!.toUtc().toIso8601String(),
        },
        if (tradeSetup != null)
          'trade_setup': <String, dynamic>{
            'ticker': tradeSetup.ticker,
            'side': tradeSetup.side,
            'entry': tradeSetup.entry,
            'stop_loss': tradeSetup.stopLoss,
            'target': tradeSetup.target,
            'timeframe': tradeSetup.timeframe,
          },
        if (attachment != null)
          'writing_ref': <String, dynamic>{
            'kind': attachment.source.kind.host,
            'id': attachment.source.id,
            'title': attachment.source.title,
            'excerpt': attachment.excerpt,
          },
      };
      final inserted = await client
          .from('community_discussions')
          .insert(payload)
          .select('id, discussion_number, created_at, last_activity_at')
          .single();
      created = created.copyWith(
        lastActivityAt:
            DateTime.tryParse(inserted['last_activity_at']?.toString() ?? '') ??
            now,
      );
      created = CommunityDiscussion(
        id: inserted['id']?.toString() ?? id,
        discussionNumber:
            (inserted['discussion_number'] as num?)?.toInt() ??
            created.discussionNumber,
        topicSlug: created.topicSlug,
        topicName: created.topicName,
        topicEmoji: created.topicEmoji,
        author: author,
        category: category,
        status: CommunityDiscussionStatus.open,
        title: cleanTitle,
        body: cleanBody,
        createdAt:
            DateTime.tryParse(inserted['created_at']?.toString() ?? '') ?? now,
        lastActivityAt:
            DateTime.tryParse(inserted['last_activity_at']?.toString() ?? '') ??
            now,
        tickers: cleanTickers,
        tags: cleanTags,
        tradeSetup: tradeSetup,
        attachment: attachment,
        imageUrls: cleanImages,
        poll: poll,
        isSubscribed: true,
      );
    }

    _byId[created.id] = created;
    _invalidateListCaches();
    _safeNotify();
    return created;
  }

  /// Promotes an existing feed [CommunityPost] into a structured Topic Discussion.
  Future<CommunityDiscussion> promotePostToDiscussion({
    required CommunityPost post,
    required String topicSlug,
    required String topicName,
    String topicEmoji = '💬',
    required CommunityDiscussionCategory category,
    required String title,
  }) async {
    final normalizedSlug = _normalizeSlug(topicSlug.isEmpty ? topicName : topicSlug);
    if (SupabaseConfig.isConfigured) {
      final client = SupabaseConfig.client!;
      final dynamic newId = await client.rpc(
        'promote_post_to_discussion',
        params: <String, dynamic>{
          'p_post_id': post.id,
          'p_topic_slug': normalizedSlug,
          'p_category': category.slug,
          'p_title': title.trim(),
        },
      );
      final idStr = newId?.toString() ?? '';
      if (idStr.isNotEmpty) {
        final fetched = await fetchDiscussionById(idStr, force: true);
        if (fetched != null) {
          _invalidateListCaches();
          _safeNotify();
          return fetched;
        }
      }
    }

    return createDiscussion(
      topicSlug: normalizedSlug,
      topicName: topicName,
      topicEmoji: topicEmoji,
      category: category,
      title: title.trim().length >= 6 ? title.trim() : 'Discussion: ${post.body.split('\n').first}',
      body: post.body.trim().length >= 10
          ? post.body.trim()
          : '${post.body.trim()}\n\nPromoted from Community feed for deeper topic discussion.',
      author: post.author,
      tickers: post.tickers,
      tags: post.tags,
      tradeSetup: post.tradeSetup,
      attachment: post.attachment,
    );
  }

  /// Loads replies for a discussion (bounded, deduplicated, paginated, and
  /// cached with freshness TTL to minimize backend egress).
  Future<List<CommunityDiscussionReply>> loadReplies(
    String discussionId, {
    int limit = defaultReplyPageSize,
    int offset = 0,
    bool force = false,
  }) async {
    if (!SupabaseConfig.isConfigured) {
      return repliesFor(discussionId);
    }
    final int safeLimit = limit.clamp(1, 100);
    final int safeOffset = offset < 0 ? 0 : offset;
    final last = _repliesFetchedAt[discussionId];
    if (!force &&
        safeOffset == 0 &&
        last != null &&
        DateTime.now().difference(last) < _cacheTtl &&
        _repliesByDiscussion.containsKey(discussionId)) {
      return repliesFor(discussionId);
    }
    final flightKey = '$discussionId|$safeOffset|$safeLimit';
    final existingFlight = _inFlightReplies[flightKey];
    if (existingFlight != null) return existingFlight;

    final future = () async {
      try {
        final client = SupabaseConfig.client!;
        final int requestLimit = safeLimit + 1;
        final rows = await client
            .from('community_discussion_replies')
            .select(
              'id, discussion_id, parent_reply_id, author_id, body, stance, '
              'is_accepted, is_pinned, upvotes_count, moderation_status, '
              'edited_at, created_at',
            )
            .eq('discussion_id', discussionId)
            .eq('moderation_status', 'approved')
            .order('is_accepted', ascending: false)
            .order('is_pinned', ascending: false)
            .order('upvotes_count', ascending: false)
            .order('created_at', ascending: true)
            .range(safeOffset, safeOffset + requestLimit - 1);

        final List<Map<String, dynamic>> allFetched = (rows as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        final bool hasMore = allFetched.length > safeLimit;
        final List<Map<String, dynamic>> rawList = hasMore
            ? allFetched.take(safeLimit).toList()
            : allFetched;

        // Hydrate viewer's voted replies in one bounded query
        final Set<String> votedIds = <String>{};
        final viewer = client.auth.currentUser?.id;
        final replyIds = rawList
            .map((r) => r['id']?.toString() ?? '')
            .where((id) => id.isNotEmpty)
            .toList();
        if (viewer != null && replyIds.isNotEmpty) {
          try {
            final votes = await client
                .from('community_discussion_votes')
                .select('reply_id')
                .eq('user_id', viewer)
                .inFilter('reply_id', replyIds);
            for (final v in (votes as List)) {
              if (v is Map && v['reply_id'] != null) {
                votedIds.add(v['reply_id'].toString());
              }
            }
          } catch (_) {}
        }

        // Hydrate reply emoji reactions in one bounded query
        final Map<String, Map<String, int>> replyRxCounts =
            <String, Map<String, int>>{};
        final Map<String, Set<String>> replyRxMine = <String, Set<String>>{};
        if (replyIds.isNotEmpty) {
          try {
            final rxRows = await client
                .from('community_discussion_reactions')
                .select('reply_id, emoji, user_id')
                .inFilter('reply_id', replyIds)
                .limit(400);
            for (final r in (rxRows as List).whereType<Map>()) {
              final rid = r['reply_id']?.toString() ?? '';
              final emoji = r['emoji']?.toString() ?? '';
              if (rid.isEmpty || emoji.isEmpty) continue;
              final counts =
                  replyRxCounts.putIfAbsent(rid, () => <String, int>{});
              counts[emoji] = (counts[emoji] ?? 0) + 1;
              if (viewer != null && r['user_id']?.toString() == viewer) {
                replyRxMine.putIfAbsent(rid, () => <String>{}).add(emoji);
              }
            }
          } catch (_) {}
        }

        // Hydrate author public profiles in one bounded query
        final Map<String, CommunityAuthor> authorsById =
            <String, CommunityAuthor>{};
        final authorIds = rawList
            .map((r) => r['author_id']?.toString() ?? '')
            .where((id) => id.isNotEmpty)
            .toSet()
            .toList();
        if (authorIds.isNotEmpty) {
          try {
            final profiles = await client
                .from('profiles')
                .select(
                  'id, handle, display_name, avatar_url, role, subscription_tier',
                )
                .inFilter('id', authorIds);
            for (final p in (profiles as List)) {
              if (p is Map) {
                final pid = p['id']?.toString() ?? '';
                if (pid.isNotEmpty) {
                  authorsById[pid] = _authorFromProfileMap(
                    Map<String, dynamic>.from(p),
                  );
                }
              }
            }
          } catch (_) {}
        }

        final Map<String, CommunityDiscussionReply> flatMap = safeOffset == 0
            ? <String, CommunityDiscussionReply>{}
            : Map<String, CommunityDiscussionReply>.of(
                _flatRepliesByDiscussion[discussionId] ??
                    const <String, CommunityDiscussionReply>{},
              );

        for (final r in rawList) {
          final rid = r['id']?.toString() ?? '';
          if (rid.isEmpty) continue;
          final aid = r['author_id']?.toString() ?? '';
          final parentId = r['parent_reply_id']?.toString();
          flatMap[rid] = CommunityDiscussionReply(
            id: rid,
            discussionId: discussionId,
            parentReplyId: parentId,
            author: authorsById[aid] ?? _fallbackAuthor(aid),
            body: r['body']?.toString() ?? '',
            createdAt:
                DateTime.tryParse(r['created_at']?.toString() ?? '') ??
                DateTime.now(),
            stance: CommunityDiscussionStance.tryParse(r['stance']?.toString()),
            isAccepted: r['is_accepted'] as bool? ?? false,
            isPinned: r['is_pinned'] as bool? ?? false,
            upvotesCount: (r['upvotes_count'] as num?)?.toInt() ?? 0,
            hasUpvoted: votedIds.contains(rid),
            reactions: replyRxCounts[rid] ?? const <String, int>{},
            viewerReactions: replyRxMine[rid] ?? const <String>{},
            moderationStatus: CommunityDiscussionModerationStatus.fromSlug(
              r['moderation_status']?.toString(),
            ),
            isEdited: r['edited_at'] != null,
            editedAt: DateTime.tryParse(r['edited_at']?.toString() ?? ''),
          );
        }

        final Map<String, List<CommunityDiscussionReply>> childrenByParent =
            <String, List<CommunityDiscussionReply>>{};
        final List<CommunityDiscussionReply> roots =
            <CommunityDiscussionReply>[];
        for (final reply in flatMap.values) {
          final parentId = reply.parentReplyId;
          if (parentId == null ||
              parentId.isEmpty ||
              !flatMap.containsKey(parentId)) {
            roots.add(reply);
          } else {
            childrenByParent
                .putIfAbsent(parentId, () => <CommunityDiscussionReply>[])
                .add(reply);
          }
        }

        final nested = roots
            .map(
              (root) => root.copyWith(
                replies:
                    childrenByParent[root.id] ??
                    const <CommunityDiscussionReply>[],
              ),
            )
            .toList(growable: false);

        _flatRepliesByDiscussion[discussionId] = flatMap;
        _repliesByDiscussion[discussionId] = nested;
        _repliesHasMore[discussionId] = hasMore;
        _repliesFetchedAt[discussionId] = DateTime.now();
        _safeNotify();
        return nested;
      } catch (e) {
        debugPrint('[CommunityDiscussionsRepository] loadReplies error: $e');
        return repliesFor(discussionId);
      }
    }();
    _inFlightReplies[flightKey] = future;
    try {
      return await future;
    } finally {
      _inFlightReplies.remove(flightKey);
    }
  }

  /// Adds a top-level answer or nested reply (enforces locked/closed guard).
  Future<CommunityDiscussionReply> addReply({
    required String discussionId,
    required String body,
    required CommunityAuthor author,
    String? parentReplyId,
    CommunityDiscussionStance? stance,
  }) async {
    final disc = _byId[discussionId];
    if (disc != null && !disc.canReply) {
      throw StateError('This discussion is ${disc.status.label.toLowerCase()} and no longer accepts replies.');
    }
    final clean = body.trim();
    if (clean.isEmpty) {
      throw ArgumentError('Reply cannot be empty.');
    }
    final now = DateTime.now();
    final id = SupabaseConfig.isConfigured
        ? const Uuid().v4()
        : 'drep_${now.millisecondsSinceEpoch}';

    if (SupabaseConfig.isConfigured) {
      final client = SupabaseConfig.client!;
      final actor = client.auth.currentUser?.id;
      if (actor == null) throw StateError('Please sign in to reply.');
      await client.from('community_discussion_replies').insert(<String, dynamic>{
        'id': id,
        'discussion_id': discussionId,
        'parent_reply_id': parentReplyId,
        'author_id': actor,
        'body': clean,
        if (stance != null) 'stance': stance.slug,
      });
    }

    final reply = CommunityDiscussionReply(
      id: id,
      discussionId: discussionId,
      parentReplyId: parentReplyId,
      author: author,
      body: clean,
      createdAt: now,
      stance: stance,
    );

    final current = List<CommunityDiscussionReply>.of(
      _repliesByDiscussion[discussionId] ?? const <CommunityDiscussionReply>[],
    );
    if (parentReplyId == null) {
      current.add(reply);
    } else {
      final idx = current.indexWhere((r) => r.id == parentReplyId);
      if (idx >= 0) {
        current[idx] = current[idx].copyWith(
          replies: <CommunityDiscussionReply>[...current[idx].replies, reply],
        );
      } else {
        current.add(reply);
      }
    }
    _repliesByDiscussion[discussionId] = current;
    if (disc != null) {
      _byId[discussionId] = disc.copyWith(
        repliesCount: disc.repliesCount + 1,
        lastActivityAt: now,
        isSubscribed: true,
      );
    }
    _safeNotify();
    return reply;
  }

  /// Optimistically toggles an upvote on a discussion with rollback on failure.
  Future<void> toggleDiscussionUpvote(String discussionId) async {
    final prev = _byId[discussionId];
    if (prev == null) return;
    final nextUpvoted = !prev.hasUpvoted;
    final nextCount =
        (prev.upvotesCount + (nextUpvoted ? 1 : -1)).clamp(0, 1 << 30);
    _byId[discussionId] = prev.copyWith(
      hasUpvoted: nextUpvoted,
      upvotesCount: nextCount,
    );
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      final res = await SupabaseConfig.client!.rpc(
        'toggle_discussion_vote',
        params: <String, dynamic>{'p_discussion_id': discussionId},
      );
      if (res is Map) {
        final serverUpvoted = res['upvoted'] as bool? ?? nextUpvoted;
        final serverCount =
            (res['upvotes_count'] as num?)?.toInt() ?? nextCount;
        final latest = _byId[discussionId];
        if (latest != null) {
          _byId[discussionId] = latest.copyWith(
            hasUpvoted: serverUpvoted,
            upvotesCount: serverCount,
          );
          _safeNotify();
        }
      }
    } catch (e) {
      _byId[discussionId] = prev;
      _safeNotify();
      rethrow;
    }
  }

  /// Optimistically toggles an upvote on a reply with rollback on failure.
  Future<void> toggleReplyUpvote(String discussionId, String replyId) async {
    final prevList = _repliesByDiscussion[discussionId];
    if (prevList == null) return;
    final snapshot = List<CommunityDiscussionReply>.of(prevList);

    _repliesByDiscussion[discussionId] = _mapReplies(prevList, (r) {
      if (r.id != replyId) return r;
      final next = !r.hasUpvoted;
      return r.copyWith(
        hasUpvoted: next,
        upvotesCount: (r.upvotesCount + (next ? 1 : -1)).clamp(0, 1 << 30),
      );
    });
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!.rpc(
        'toggle_discussion_vote',
        params: <String, dynamic>{'p_reply_id': replyId},
      );
    } catch (e) {
      _repliesByDiscussion[discussionId] = snapshot;
      _safeNotify();
      rethrow;
    }
  }

  /// Marks or clears the Accepted Answer on a discussion (author/admin only).
  Future<void> markAcceptedAnswer({
    required String discussionId,
    required String? replyId,
    required String actorUserId,
    bool isAdmin = false,
  }) async {
    final prev = _byId[discussionId];
    if (prev == null) return;
    if (prev.author.id != actorUserId && !isAdmin) {
      throw StateError('Only the discussion author can mark an accepted answer.');
    }

    final prevReplies = List<CommunityDiscussionReply>.of(
      _repliesByDiscussion[discussionId] ?? const <CommunityDiscussionReply>[],
    );
    final updatedReplies = prevReplies
        .map((r) => r.copyWith(isAccepted: replyId != null && r.id == replyId))
        .toList();
    updatedReplies.sort((a, b) {
      if (a.isAccepted != b.isAccepted) return a.isAccepted ? -1 : 1;
      if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
      return b.upvotesCount.compareTo(a.upvotesCount);
    });

    _repliesByDiscussion[discussionId] = updatedReplies;
    _byId[discussionId] = prev.copyWith(
      acceptedReplyId: replyId,
      status: prev.isLocked
          ? CommunityDiscussionStatus.locked
          : (replyId != null
                ? CommunityDiscussionStatus.answered
                : CommunityDiscussionStatus.open),
    );
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!.rpc(
        'mark_discussion_accepted_answer',
        params: <String, dynamic>{
          'p_discussion_id': discussionId,
          'p_reply_id': replyId,
        },
      );
    } catch (e) {
      _byId[discussionId] = prev;
      _repliesByDiscussion[discussionId] = prevReplies;
      _safeNotify();
      rethrow;
    }
  }

  /// Toggles Watch / Subscribe notifications for a discussion.
  Future<void> toggleWatch(String discussionId) async {
    final prev = _byId[discussionId];
    if (prev == null) return;
    final nextWatched = !prev.isSubscribed;
    _byId[discussionId] = prev.copyWith(isSubscribed: nextWatched);
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      final client = SupabaseConfig.client!;
      final uid = client.auth.currentUser?.id;
      if (uid == null) throw StateError('Please sign in to watch discussions.');
      await client.from('community_discussion_subscriptions').upsert(
        <String, dynamic>{
          'discussion_id': discussionId,
          'user_id': uid,
          'muted': !nextWatched,
        },
        onConflict: 'discussion_id,user_id',
      );
    } catch (e) {
      _byId[discussionId] = prev;
      _safeNotify();
      rethrow;
    }
  }

  /// Records or clears a Bull / Neutral / Bear consensus stance vote.
  Future<void> setConsensusStance(
    String discussionId,
    CommunityDiscussionStance stance,
  ) async {
    if (stance == CommunityDiscussionStance.counterpoint) return;
    final prev = _byId[discussionId];
    if (prev == null) return;
    final oldStance = prev.viewerStance;
    final CommunityDiscussionStance? nextStance =
        oldStance == stance ? null : stance;

    int bull = prev.bullVotesCount;
    int neutral = prev.neutralVotesCount;
    int bear = prev.bearVotesCount;
    if (oldStance == CommunityDiscussionStance.bull) bull = (bull - 1).clamp(0, 1 << 30);
    if (oldStance == CommunityDiscussionStance.neutral) neutral = (neutral - 1).clamp(0, 1 << 30);
    if (oldStance == CommunityDiscussionStance.bear) bear = (bear - 1).clamp(0, 1 << 30);
    if (nextStance == CommunityDiscussionStance.bull) bull++;
    if (nextStance == CommunityDiscussionStance.neutral) neutral++;
    if (nextStance == CommunityDiscussionStance.bear) bear++;

    _byId[discussionId] = prev.copyWith(
      viewerStance: nextStance,
      bullVotesCount: bull,
      neutralVotesCount: neutral,
      bearVotesCount: bear,
    );
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      final client = SupabaseConfig.client!;
      final uid = client.auth.currentUser?.id;
      if (uid == null) throw StateError('Please sign in to vote on consensus.');
      if (nextStance == null) {
        await client
            .from('community_discussion_stances')
            .delete()
            .eq('discussion_id', discussionId)
            .eq('user_id', uid);
      } else {
        await client.from('community_discussion_stances').upsert(
          <String, dynamic>{
            'discussion_id': discussionId,
            'user_id': uid,
            'stance': nextStance.slug,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
          onConflict: 'discussion_id,user_id',
        );
      }
    } catch (e) {
      _byId[discussionId] = prev;
      _safeNotify();
      rethrow;
    }
  }

  /// Updates discussion status (`open`, `closed`, `answered`, or admin-only
  /// `locked`). Authors can freely open/close their own unlocked threads; only
  /// admins can lock or unlock a moderator-locked thread.
  Future<void> setDiscussionStatus({
    required String discussionId,
    required CommunityDiscussionStatus status,
    String? lockReason,
    String? actorUserId,
    bool isAdmin = false,
  }) async {
    final prev = _byId[discussionId];
    if (prev == null) return;
    final bool effectiveAdmin =
        isAdmin || actorUserId == null || actorUserId.isEmpty;
    if (actorUserId != null &&
        actorUserId.isNotEmpty &&
        prev.author.id != actorUserId &&
        !effectiveAdmin) {
      throw StateError(
        'Only the discussion author or an admin can change the discussion status.',
      );
    }
    if (status == CommunityDiscussionStatus.locked && !effectiveAdmin) {
      throw StateError('Only moderators can lock a discussion.');
    }
    if (prev.isLocked && !effectiveAdmin) {
      throw StateError(
        'This discussion was locked by a moderator and cannot be reopened by the author.',
      );
    }

    final CommunityDiscussionStatus effectiveStatus =
        status == CommunityDiscussionStatus.open &&
            prev.acceptedReplyId != null &&
            prev.acceptedReplyId!.isNotEmpty
        ? CommunityDiscussionStatus.answered
        : status;

    _byId[discussionId] = prev.copyWith(
      status: effectiveStatus,
      lockReason: effectiveStatus == CommunityDiscussionStatus.locked
          ? lockReason
          : null,
    );
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!.rpc(
        'set_discussion_status',
        params: <String, dynamic>{
          'p_discussion_id': discussionId,
          'p_status': effectiveStatus.slug,
          'p_lock_reason': lockReason,
        },
      );
    } catch (e) {
      _byId[discussionId] = prev;
      _safeNotify();
      rethrow;
    }
  }

  /// Increments local share count after a discussion is shared onto a feed post.
  void recordLocalShare(String discussionId) {
    final prev = _byId[discussionId];
    if (prev == null) return;
    _byId[discussionId] = prev.copyWith(sharesCount: prev.sharesCount + 1);
    _safeNotify();
  }

  /// Edits a discussion's title, body, topic, category, status, tags, tickers,
  /// setup, attachment, or images (author or admin).
  Future<void> editDiscussion({
    required String discussionId,
    required String title,
    required String body,
    required String actorUserId,
    bool isAdmin = false,
    String? topicSlug,
    String? topicName,
    String? topicEmoji,
    CommunityDiscussionCategory? category,
    CommunityDiscussionStatus? status,
    List<String>? tickers,
    List<String>? tags,
    CommunityTradeSetup? tradeSetup,
    bool clearTradeSetup = false,
    AppWritingPostAttachment? attachment,
    bool clearAttachment = false,
    List<String>? imageUrls,
  }) async {
    final prev = _byId[discussionId];
    if (prev == null) return;
    if (prev.author.id != actorUserId && !isAdmin) {
      throw StateError('Only the discussion author or an admin can edit this discussion.');
    }
    final cleanTitle = title.trim();
    final cleanBody = body.trim();
    if (cleanTitle.length < 6) {
      throw ArgumentError('Title must be at least 6 characters.');
    }
    if (cleanBody.length < 10) {
      throw ArgumentError('Description must be at least 10 characters.');
    }
    if (status != null && status != prev.status) {
      if (status == CommunityDiscussionStatus.locked && !isAdmin) {
        throw StateError('Only moderators can lock a discussion.');
      }
      if (prev.isLocked && !isAdmin) {
        throw StateError('Moderator-locked discussions cannot be reopened by the author.');
      }
    }
    final nextTickers = tickers ?? prev.tickers;
    final nextTags = tags ?? prev.tags;
    final nextImages = imageUrls ?? prev.imageUrls;
    final nextCategory = category ?? prev.category;
    final nextTopicSlug =
        topicSlug != null && topicSlug.trim().isNotEmpty
            ? topicSlug.trim()
            : prev.topicSlug;
    final nextTopicName =
        topicName != null && topicName.trim().isNotEmpty
            ? topicName.trim()
            : prev.topicName;
    final nextTopicEmoji =
        topicEmoji != null && topicEmoji.trim().isNotEmpty
            ? topicEmoji.trim()
            : prev.topicEmoji;
    final nextStatus = status ?? prev.status;

    _byId[discussionId] = prev.copyWith(
      topicSlug: nextTopicSlug,
      topicName: nextTopicName,
      topicEmoji: nextTopicEmoji,
      category: nextCategory,
      status: nextStatus,
      title: cleanTitle,
      body: cleanBody,
      tickers: nextTickers,
      tags: nextTags,
      tradeSetup: clearTradeSetup ? null : (tradeSetup ?? prev.tradeSetup),
      attachment: clearAttachment ? null : (attachment ?? prev.attachment),
      imageUrls: nextImages,
      editedAt: DateTime.now(),
    );
    _invalidateListCaches();
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      final payload = <String, dynamic>{
        'topic_slug': nextTopicSlug,
        'topic_name': nextTopicName,
        'topic_emoji': nextTopicEmoji,
        'category': nextCategory.slug,
        'title': cleanTitle,
        'body': cleanBody,
        'tickers': nextTickers,
        'tags': nextTags,
        'image_urls': nextImages,
        if (clearTradeSetup)
          'trade_setup': null
        else if (tradeSetup != null)
          'trade_setup': <String, dynamic>{
            'ticker': tradeSetup.ticker,
            'side': tradeSetup.side,
            'entry': tradeSetup.entry,
            'stop_loss': tradeSetup.stopLoss,
            'target': tradeSetup.target,
            'timeframe': tradeSetup.timeframe,
          },
        if (clearAttachment)
          'writing_ref': null
        else if (attachment != null)
          'writing_ref': <String, dynamic>{
            'kind': attachment.source.kind.host,
            'id': attachment.source.id,
            'title': attachment.source.title,
            'excerpt': attachment.excerpt,
          },
      };
      await SupabaseConfig.client!
          .from('community_discussions')
          .update(payload)
          .eq('id', discussionId);

      if (status != null && status != prev.status) {
        await SupabaseConfig.client!.rpc(
          'set_discussion_status',
          params: <String, dynamic>{
            'p_discussion_id': discussionId,
            'p_status': nextStatus.slug,
            'p_lock_reason': null,
          },
        );
      }
    } catch (e) {
      _byId[discussionId] = prev;
      _safeNotify();
      rethrow;
    }
  }

  /// Deletes a discussion (owner or admin only).
  Future<void> deleteDiscussion({
    required String discussionId,
    required String actorUserId,
    bool isAdmin = false,
  }) async {
    final prev = _byId[discussionId];
    if (prev == null) return;
    if (prev.author.id != actorUserId && !isAdmin) {
      throw StateError('Only the discussion author or an admin can delete this discussion.');
    }
    _byId.remove(discussionId);
    final prevReplies = _repliesByDiscussion.remove(discussionId);
    _invalidateListCaches();
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!
          .from('community_discussions')
          .delete()
          .eq('id', discussionId);
    } catch (e) {
      _byId[discussionId] = prev;
      if (prevReplies != null) _repliesByDiscussion[discussionId] = prevReplies;
      _safeNotify();
      rethrow;
    }
  }

  /// Toggles an emoji reaction (`👍`, `🚀`, `🔥`, `🎯`, `💡`, `👀`) on a discussion.
  Future<void> toggleDiscussionReaction(String discussionId, String emoji) async {
    if (!kDiscussionReactionEmojis.contains(emoji)) return;
    final prev = _byId[discussionId];
    if (prev == null) return;
    final nextCounts = Map<String, int>.of(prev.reactions);
    final nextMine = Set<String>.of(prev.viewerReactions);
    if (nextMine.contains(emoji)) {
      nextMine.remove(emoji);
      final updated = (nextCounts[emoji] ?? 1) - 1;
      if (updated <= 0) {
        nextCounts.remove(emoji);
      } else {
        nextCounts[emoji] = updated;
      }
    } else {
      nextMine.add(emoji);
      nextCounts[emoji] = (nextCounts[emoji] ?? 0) + 1;
    }
    _byId[discussionId] = prev.copyWith(
      reactions: nextCounts,
      viewerReactions: nextMine,
    );
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!.rpc(
        'toggle_discussion_reaction',
        params: <String, dynamic>{
          'p_emoji': emoji,
          'p_discussion_id': discussionId,
        },
      );
    } catch (e) {
      _byId[discussionId] = prev;
      _safeNotify();
      rethrow;
    }
  }

  /// Toggles an emoji reaction on a discussion reply.
  Future<void> toggleReplyReaction(
    String discussionId,
    String replyId,
    String emoji,
  ) async {
    if (!kDiscussionReactionEmojis.contains(emoji)) return;
    final prevList = _repliesByDiscussion[discussionId];
    if (prevList == null) return;
    final snapshot = List<CommunityDiscussionReply>.of(prevList);

    _repliesByDiscussion[discussionId] = _mapReplies(prevList, (r) {
      if (r.id != replyId) return r;
      final nextCounts = Map<String, int>.of(r.reactions);
      final nextMine = Set<String>.of(r.viewerReactions);
      if (nextMine.contains(emoji)) {
        nextMine.remove(emoji);
        final updated = (nextCounts[emoji] ?? 1) - 1;
        if (updated <= 0) {
          nextCounts.remove(emoji);
        } else {
          nextCounts[emoji] = updated;
        }
      } else {
        nextMine.add(emoji);
        nextCounts[emoji] = (nextCounts[emoji] ?? 0) + 1;
      }
      return r.copyWith(reactions: nextCounts, viewerReactions: nextMine);
    });
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!.rpc(
        'toggle_discussion_reaction',
        params: <String, dynamic>{
          'p_emoji': emoji,
          'p_reply_id': replyId,
        },
      );
    } catch (e) {
      _repliesByDiscussion[discussionId] = snapshot;
      _safeNotify();
      rethrow;
    }
  }

  /// Toggles Save / Bookmark on a discussion.
  Future<void> toggleBookmark(String discussionId) async {
    final prev = _byId[discussionId];
    if (prev == null) return;
    final nextSaved = !prev.isBookmarked;
    _byId[discussionId] = prev.copyWith(
      isBookmarked: nextSaved,
      bookmarksCount:
          (prev.bookmarksCount + (nextSaved ? 1 : -1)).clamp(0, 1 << 30),
    );
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      final res = await SupabaseConfig.client!.rpc(
        'toggle_discussion_bookmark',
        params: <String, dynamic>{'p_discussion_id': discussionId},
      );
      if (res is Map) {
        final latest = _byId[discussionId];
        if (latest != null) {
          _byId[discussionId] = latest.copyWith(
            isBookmarked: res['bookmarked'] as bool? ?? nextSaved,
            bookmarksCount:
                (res['bookmarks_count'] as num?)?.toInt() ??
                latest.bookmarksCount,
          );
          _safeNotify();
        }
      }
    } catch (e) {
      _byId[discussionId] = prev;
      _safeNotify();
      rethrow;
    }
  }

  /// Casts or switches a vote on an embedded discussion poll.
  Future<void> votePoll(String discussionId, String optionId) async {
    final prev = _byId[discussionId];
    final poll = prev?.poll;
    if (prev == null || poll == null || poll.isClosed) return;
    final oldOpt = poll.viewerOptionId;
    if (oldOpt == optionId) return;

    final updatedOptions = poll.options
        .map((o) {
          int count = o.votesCount;
          if (o.id == oldOpt) count = (count - 1).clamp(0, 1 << 30);
          if (o.id == optionId) count++;
          return o.copyWith(votesCount: count);
        })
        .toList(growable: false);
    _byId[discussionId] = prev.copyWith(
      poll: poll.copyWith(options: updatedOptions, viewerOptionId: optionId),
    );
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!.rpc(
        'vote_discussion_poll',
        params: <String, dynamic>{
          'p_discussion_id': discussionId,
          'p_option_id': optionId,
        },
      );
    } catch (e) {
      _byId[discussionId] = prev;
      _safeNotify();
      rethrow;
    }
  }

  /// Records a unique view once per session per discussion ID.
  Future<void> recordView(String discussionId) async {
    if (_viewedIds.contains(discussionId)) return;
    _viewedIds.add(discussionId);
    final prev = _byId[discussionId];
    if (prev != null) {
      _byId[discussionId] = prev.copyWith(viewsCount: prev.viewsCount + 1);
      _safeNotify();
    }
    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!.rpc(
        'record_discussion_view',
        params: <String, dynamic>{'p_discussion_id': discussionId},
      );
    } catch (_) {}
  }

  /// Submits a moderation report for a discussion or reply.
  Future<CommunityDiscussionReport> reportContent({
    required CommunityDiscussionReportReason reason,
    String? details,
    String? discussionId,
    String? replyId,
    String reporterHandle = 'trader',
  }) async {
    if ((discussionId != null) == (replyId != null)) {
      throw ArgumentError('Specify exactly one of discussionId or replyId.');
    }
    String reportId = 'rep_${DateTime.now().millisecondsSinceEpoch}';
    if (SupabaseConfig.isConfigured) {
      final res = await SupabaseConfig.client!.rpc(
        'report_community_discussion',
        params: <String, dynamic>{
          'p_reason': reason.slug,
          'p_details': details?.trim().isEmpty == true ? null : details?.trim(),
          'p_discussion_id': discussionId,
          'p_reply_id': replyId,
        },
      );
      if (res != null && res.toString().isNotEmpty) {
        reportId = res.toString();
      }
    }
    final discTitle = discussionId != null ? _byId[discussionId]?.title : null;
    final created = CommunityDiscussionReport(
      id: reportId,
      reporterHandle: reporterHandle,
      discussionId: discussionId,
      replyId: replyId,
      discussionTitle: discTitle,
      reason: reason,
      details: details?.trim().isEmpty == true ? null : details?.trim(),
      status: 'open',
      createdAt: DateTime.now(),
    );
    _adminReports.insert(0, created);
    _safeNotify();
    return created;
  }

  /// Admin-only: Pins or unpins a discussion inside its topic (max 3 per topic).
  Future<void> toggleDiscussionPin({
    required String discussionId,
    required bool isAdmin,
    String actorHandle = 'moderator',
  }) async {
    if (!isAdmin) {
      throw StateError('Only moderators can pin or unpin discussions.');
    }
    final prev = _byId[discussionId];
    if (prev == null) return;
    final nextPinned = !prev.isPinned;
    _byId[discussionId] = prev.copyWith(isPinned: nextPinned);
    _recordLocalModLog(
      discussionId: discussionId,
      actorHandle: actorHandle,
      action: nextPinned ? 'pin' : 'unpin',
      summary: nextPinned ? 'Pinned discussion to topic top' : 'Unpinned discussion',
    );
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!.rpc(
        'toggle_discussion_pin',
        params: <String, dynamic>{'p_discussion_id': discussionId},
      );
    } catch (e) {
      _byId[discussionId] = prev;
      _safeNotify();
      rethrow;
    }
  }

  /// Author or admin: Pins or unpins a top-level reply (max 1 per discussion).
  Future<void> toggleReplyPin({
    required String discussionId,
    required String replyId,
    required String actorUserId,
    bool isAdmin = false,
  }) async {
    final disc = _byId[discussionId];
    if (disc == null) return;
    if (disc.author.id != actorUserId && !isAdmin) {
      throw StateError('Only the discussion author or an admin can pin replies.');
    }
    final prevList = _repliesByDiscussion[discussionId];
    if (prevList == null) return;
    final snapshot = List<CommunityDiscussionReply>.of(prevList);
    final target = prevList.where((r) => r.id == replyId).firstOrNull;
    if (target == null) return;
    final nextPinned = !target.isPinned;

    final updated = prevList
        .map((r) => r.copyWith(isPinned: nextPinned && r.id == replyId))
        .toList();
    updated.sort((a, b) {
      if (a.isAccepted != b.isAccepted) return a.isAccepted ? -1 : 1;
      if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
      return b.upvotesCount.compareTo(a.upvotesCount);
    });
    _repliesByDiscussion[discussionId] = updated;
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!.rpc(
        'toggle_discussion_reply_pin',
        params: <String, dynamic>{'p_reply_id': replyId},
      );
    } catch (e) {
      _repliesByDiscussion[discussionId] = snapshot;
      _safeNotify();
      rethrow;
    }
  }

  /// Admin-only: Moves a discussion to another Topic and/or Category.
  Future<void> adminMoveDiscussion({
    required String discussionId,
    required String topicSlug,
    required String topicName,
    String topicEmoji = '💬',
    CommunityDiscussionCategory? category,
    required bool isAdmin,
    String actorHandle = 'moderator',
  }) async {
    if (!isAdmin) {
      throw StateError('Only moderators can move discussions.');
    }
    final prev = _byId[discussionId];
    if (prev == null) return;
    final normalized = _normalizeSlug(topicSlug);
    _byId[discussionId] = prev.copyWith(
      topicSlug: normalized,
      topicName: topicName,
      topicEmoji: topicEmoji,
      category: category ?? prev.category,
    );
    _recordLocalModLog(
      discussionId: discussionId,
      actorHandle: actorHandle,
      action: 'move',
      summary:
          'Moved to $topicName${category != null ? ' · ${category.label}' : ''}',
    );
    _invalidateListCaches();
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!.rpc(
        'admin_move_discussion',
        params: <String, dynamic>{
          'p_discussion_id': discussionId,
          'p_topic_slug': normalized,
          'p_category': category?.slug,
        },
      );
    } catch (e) {
      _byId[discussionId] = prev;
      _safeNotify();
      rethrow;
    }
  }

  /// Admin-only: Approves, hides (removes), or attaches an official mod note.
  Future<void> adminModerateDiscussion({
    required String discussionId,
    required CommunityDiscussionModerationStatus moderationStatus,
    String? moderationNote,
    required bool isAdmin,
    String actorHandle = 'moderator',
  }) async {
    if (!isAdmin) {
      throw StateError('Only moderators can moderate discussions.');
    }
    final prev = _byId[discussionId];
    if (prev == null) return;
    final cleanNote = moderationNote?.trim();
    _byId[discussionId] = prev.copyWith(
      moderationStatus: moderationStatus,
      moderationNote: cleanNote?.isNotEmpty == true
          ? cleanNote
          : prev.moderationNote,
    );
    _recordLocalModLog(
      discussionId: discussionId,
      actorHandle: actorHandle,
      action: moderationStatus == CommunityDiscussionModerationStatus.removed
          ? 'remove'
          : 'restore',
      summary:
          'Set status to ${moderationStatus.label}${cleanNote?.isNotEmpty == true ? ' · $cleanNote' : ''}',
    );
    _invalidateListCaches();
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!.rpc(
        'admin_moderate_discussion',
        params: <String, dynamic>{
          'p_discussion_id': discussionId,
          'p_moderation_status': moderationStatus.slug,
          'p_moderation_note': cleanNote?.isNotEmpty == true ? cleanNote : null,
        },
      );
    } catch (e) {
      _byId[discussionId] = prev;
      _safeNotify();
      rethrow;
    }
  }

  /// Admin-only: Moderates an individual reply (`approved` / `pending` / `removed`).
  Future<void> adminModerateReply({
    required String discussionId,
    required String replyId,
    required CommunityDiscussionModerationStatus moderationStatus,
    required bool isAdmin,
  }) async {
    if (!isAdmin) {
      throw StateError('Only moderators can moderate replies.');
    }
    final prevList = _repliesByDiscussion[discussionId];
    if (prevList == null) return;
    final snapshot = List<CommunityDiscussionReply>.of(prevList);
    _repliesByDiscussion[discussionId] = _mapReplies(
      prevList,
      (r) => r.id == replyId
          ? r.copyWith(moderationStatus: moderationStatus)
          : r,
    );
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!.rpc(
        'admin_moderate_discussion_reply',
        params: <String, dynamic>{
          'p_reply_id': replyId,
          'p_moderation_status': moderationStatus.slug,
        },
      );
    } catch (e) {
      _repliesByDiscussion[discussionId] = snapshot;
      _safeNotify();
      rethrow;
    }
  }

  /// Admin-only: Loads open moderation reports from the server.
  Future<List<CommunityDiscussionReport>> loadAdminReports({
    required bool isAdmin,
    String status = 'open',
  }) async {
    if (!isAdmin) {
      throw StateError('Only moderators can view the discussion report queue.');
    }
    if (!SupabaseConfig.isConfigured) {
      return adminReports;
    }
    try {
      final raw = await SupabaseConfig.client!.rpc(
        'get_discussion_admin_reports',
        params: <String, dynamic>{'p_status': status, 'p_limit': 50},
      );
      if (raw is List) {
        _adminReports
          ..clear()
          ..addAll(
            raw.whereType<Map>().map((m) {
              final map = Map<String, dynamic>.from(m);
              return CommunityDiscussionReport(
                id: map['id']?.toString() ?? '',
                reporterHandle: map['reporter_handle']?.toString() ?? 'trader',
                discussionId: map['discussion_id']?.toString(),
                replyId: map['reply_id']?.toString(),
                discussionTitle: map['discussion_title']?.toString(),
                reason: CommunityDiscussionReportReason.fromSlug(
                  map['reason']?.toString(),
                ),
                details: map['details']?.toString(),
                status: map['status']?.toString() ?? 'open',
                resolutionNote: map['resolution_note']?.toString(),
                createdAt:
                    DateTime.tryParse(map['created_at']?.toString() ?? '') ??
                    DateTime.now(),
              );
            }),
          );
        _safeNotify();
      }
    } catch (e) {
      debugPrint('[CommunityDiscussionsRepository] loadAdminReports error: $e');
    }
    return adminReports;
  }

  /// Admin-only: Resolves or dismisses a user report.
  Future<void> adminResolveReport({
    required String reportId,
    required String status,
    String? resolutionNote,
    required bool isAdmin,
  }) async {
    if (!isAdmin) {
      throw StateError('Only moderators can resolve discussion reports.');
    }
    final idx = _adminReports.indexWhere((r) => r.id == reportId);
    final prev = idx >= 0 ? _adminReports[idx] : null;
    if (idx >= 0) {
      _adminReports[idx] = _adminReports[idx].copyWith(
        status: status,
        resolutionNote: resolutionNote,
      );
      _safeNotify();
    }

    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!.rpc(
        'admin_resolve_discussion_report',
        params: <String, dynamic>{
          'p_report_id': reportId,
          'p_status': status,
          'p_resolution_note': resolutionNote,
        },
      );
    } catch (e) {
      if (idx >= 0 && prev != null) {
        _adminReports[idx] = prev;
        _safeNotify();
      }
      rethrow;
    }
  }

  void _recordLocalModLog({
    required String discussionId,
    String? replyId,
    required String actorHandle,
    required String action,
    String? summary,
  }) {
    final entry = CommunityDiscussionModLogEntry(
      id: 'mod_${DateTime.now().microsecondsSinceEpoch}',
      discussionId: discussionId,
      replyId: replyId,
      actorHandle: actorHandle,
      action: action,
      summary: summary,
      createdAt: DateTime.now(),
    );
    _modLogByDiscussion.putIfAbsent(
      discussionId,
      () => <CommunityDiscussionModLogEntry>[],
    ).insert(0, entry);
  }

  /// Edits a reply body (owner or admin).
  Future<void> editReply({
    required String discussionId,
    required String replyId,
    required String newBody,
  }) async {
    final clean = newBody.trim();
    if (clean.isEmpty) return;
    final prev = _repliesByDiscussion[discussionId];
    if (prev == null) return;
    final snapshot = List<CommunityDiscussionReply>.of(prev);
    _repliesByDiscussion[discussionId] = _mapReplies(
      prev,
      (r) => r.id == replyId
          ? r.copyWith(body: clean, isEdited: true, editedAt: DateTime.now())
          : r,
    );
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!
          .from('community_discussion_replies')
          .update(<String, dynamic>{'body': clean})
          .eq('id', replyId);
    } catch (e) {
      _repliesByDiscussion[discussionId] = snapshot;
      _safeNotify();
      rethrow;
    }
  }

  /// Deletes a reply (reply author, discussion author, or admin).
  Future<void> deleteReply({
    required String discussionId,
    required String replyId,
  }) async {
    final prev = _repliesByDiscussion[discussionId];
    if (prev == null) return;
    final snapshot = List<CommunityDiscussionReply>.of(prev);
    final updated = <CommunityDiscussionReply>[];
    for (final r in prev) {
      if (r.id == replyId) continue;
      updated.add(
        r.copyWith(
          replies: r.replies.where((c) => c.id != replyId).toList(),
        ),
      );
    }
    _repliesByDiscussion[discussionId] = updated;
    final disc = _byId[discussionId];
    if (disc != null) {
      final clearedAccepted = disc.acceptedReplyId == replyId;
      _byId[discussionId] = disc.copyWith(
        repliesCount: (disc.repliesCount - 1).clamp(0, 1 << 30),
        acceptedReplyId: clearedAccepted ? null : disc.acceptedReplyId,
        status: clearedAccepted && disc.status == CommunityDiscussionStatus.answered
            ? CommunityDiscussionStatus.open
            : disc.status,
      );
    }
    _safeNotify();

    if (!SupabaseConfig.isConfigured) return;
    try {
      await SupabaseConfig.client!
          .from('community_discussion_replies')
          .delete()
          .eq('id', replyId);
    } catch (e) {
      _repliesByDiscussion[discussionId] = snapshot;
      if (disc != null) _byId[discussionId] = disc;
      _safeNotify();
      rethrow;
    }
  }

  List<CommunityDiscussionReply> _mapReplies(
    List<CommunityDiscussionReply> list,
    CommunityDiscussionReply Function(CommunityDiscussionReply) transform,
  ) {
    return list
        .map(
          (r) => transform(
            r.copyWith(
              replies: r.replies.map(transform).toList(growable: false),
            ),
          ),
        )
        .toList(growable: false);
  }

  CommunityDiscussion _parseRpcDiscussion(
    Map<String, dynamic> row, {
    CommunityDiscussion? existing,
  }) {
    final authorId = row['author_id']?.toString() ?? '';
    final author = CommunityAuthor(
      id: authorId,
      handle: row['author_handle']?.toString() ??
          existing?.author.handle ??
          'trader',
      displayName: row['author_display_name']?.toString() ??
          existing?.author.displayName ??
          'Trader',
      avatarUrl: row['author_avatar_url']?.toString() ??
          existing?.author.avatarUrl,
      userRole: row['author_role'] != null
          ? _parseRole(row['author_role']?.toString())
          : (existing?.author.userRole ?? UserRole.customer),
      subscriptionTier: row['author_tier']?.toString() ??
          existing?.author.subscriptionTier ??
          'free',
    );
    CommunityTradeSetup? setup;
    final rawSetup = row['trade_setup'];
    if (rawSetup is Map && rawSetup['ticker'] != null) {
      setup = CommunityTradeSetup(
        ticker: rawSetup['ticker'].toString(),
        side: rawSetup['side']?.toString() ?? 'LONG',
        entry: rawSetup['entry']?.toString() ?? '',
        stopLoss: rawSetup['stop_loss']?.toString(),
        target: rawSetup['target']?.toString(),
        timeframe: rawSetup['timeframe']?.toString(),
      );
    }
    AppWritingPostAttachment? attachment = existing?.attachment;
    final rawRef = row['writing_ref'];
    if (rawRef is Map && rawRef['id'] != null) {
      final kindStr = rawRef['kind']?.toString().toLowerCase() ?? 'note';
      final linkKind = switch (kindStr) {
        'journal' || 'trade' => AppLinkKind.journal,
        'strategy' || 'strategies' => AppLinkKind.strategy,
        _ => AppLinkKind.note,
      };
      attachment = AppWritingPostAttachment.manual(
        source: AppLinkRef(
          kind: linkKind,
          id: rawRef['id'].toString(),
          title: rawRef['title']?.toString() ?? 'Workspace record',
          isPublicContext: true,
        ),
        excerpt: rawRef['excerpt']?.toString() ?? '',
      );
    }
    CommunityDiscussionPoll? poll = existing?.poll;
    final rawPollQ = row['poll_question']?.toString();
    final rawPollOpts = row['poll_options'];
    if (rawPollQ != null &&
        rawPollQ.trim().isNotEmpty &&
        rawPollOpts is List &&
        rawPollOpts.length >= 2) {
      final options = <CommunityDiscussionPollOption>[];
      for (int i = 0; i < rawPollOpts.length; i++) {
        final item = rawPollOpts[i];
        if (item is Map) {
          options.add(
            CommunityDiscussionPollOption(
              id: item['id']?.toString() ?? 'opt_${i + 1}',
              label: item['label']?.toString() ?? 'Option ${i + 1}',
            ),
          );
        }
      }
      if (options.length >= 2) {
        poll = CommunityDiscussionPoll(
          question: rawPollQ.trim(),
          options: options,
          closesAt: DateTime.tryParse(row['poll_closes_at']?.toString() ?? ''),
          viewerOptionId: existing?.poll?.viewerOptionId,
        );
      }
    }
    final createdAt =
        DateTime.tryParse(row['created_at']?.toString() ?? '') ??
        DateTime.now();
    return CommunityDiscussion(
      id: row['id']?.toString() ?? '',
      discussionNumber: (row['discussion_number'] as num?)?.toInt() ?? 1,
      topicSlug: row['topic_slug']?.toString() ?? 'price-action',
      topicName:
          row['topic_name']?.toString() ??
          existing?.topicName ??
          row['topic_slug']?.toString() ??
          'Price Action',
      topicEmoji:
          row['topic_emoji']?.toString() ?? existing?.topicEmoji ?? '💬',
      author: author,
      category: CommunityDiscussionCategory.fromSlug(
        row['category']?.toString(),
      ),
      status: CommunityDiscussionStatus.fromSlug(row['status']?.toString()),
      title: row['title']?.toString() ?? '',
      body: row['body']?.toString() ?? '',
      createdAt: createdAt,
      lastActivityAt:
          DateTime.tryParse(row['last_activity_at']?.toString() ?? '') ??
          createdAt,
      editedAt: DateTime.tryParse(row['edited_at']?.toString() ?? ''),
      tickers: (row['tickers'] as List?)?.map((e) => e.toString()).toList() ??
          const <String>[],
      tags: (row['tags'] as List?)?.map((e) => e.toString()).toList() ??
          const <String>[],
      tradeSetup: setup,
      attachment: attachment,
      imageUrls: (row['image_urls'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          existing?.imageUrls ??
          const <String>[],
      poll: poll,
      acceptedReplyId: row['accepted_reply_id']?.toString(),
      isPinned: row['is_pinned'] as bool? ?? false,
      lockReason: row['lock_reason']?.toString(),
      moderationStatus: row['moderation_status'] != null
          ? CommunityDiscussionModerationStatus.fromSlug(
              row['moderation_status']?.toString(),
            )
          : (existing?.moderationStatus ??
                CommunityDiscussionModerationStatus.approved),
      moderationNote:
          row['moderation_note']?.toString() ?? existing?.moderationNote,
      upvotesCount: (row['upvotes_count'] as num?)?.toInt() ?? 0,
      repliesCount: (row['replies_count'] as num?)?.toInt() ?? 0,
      sharesCount: (row['shares_count'] as num?)?.toInt() ?? 0,
      viewsCount:
          (row['views_count'] as num?)?.toInt() ?? existing?.viewsCount ?? 0,
      bookmarksCount: (row['bookmarks_count'] as num?)?.toInt() ??
          existing?.bookmarksCount ??
          0,
      participantsCount: (row['participants_count'] as num?)?.toInt() ??
          existing?.participantsCount ??
          1,
      bullVotesCount: (row['bull_votes_count'] as num?)?.toInt() ?? 0,
      neutralVotesCount: (row['neutral_votes_count'] as num?)?.toInt() ?? 0,
      bearVotesCount: (row['bear_votes_count'] as num?)?.toInt() ?? 0,
      hasUpvoted:
          row['has_upvoted'] as bool? ?? existing?.hasUpvoted ?? false,
      isSubscribed:
          row['is_subscribed'] as bool? ?? existing?.isSubscribed ?? false,
      isBookmarked: existing?.isBookmarked ?? false,
      reactions: existing?.reactions ?? const <String, int>{},
      viewerReactions: existing?.viewerReactions ?? const <String>{},
      viewerStance: CommunityDiscussionStance.tryParse(
            row['viewer_stance']?.toString(),
          ) ??
          existing?.viewerStance,
    );
  }

  CommunityAuthor _authorFromProfileMap(Map<String, dynamic> p) {
    return CommunityAuthor(
      id: p['id']?.toString() ?? '',
      handle: p['handle']?.toString() ?? 'trader',
      displayName: p['display_name']?.toString() ?? p['handle']?.toString() ?? 'Trader',
      avatarUrl: p['avatar_url']?.toString(),
      userRole: _parseRole(p['role']?.toString()),
      subscriptionTier: p['subscription_tier']?.toString() ?? 'free',
    );
  }

  CommunityAuthor _fallbackAuthor(String id) => CommunityAuthor(
    id: id,
    handle: 'trader',
    displayName: 'Trader',
    userRole: UserRole.customer,
  );

  UserRole _parseRole(String? raw) => switch ((raw ?? '').toLowerCase().trim()) {
    'admin' || 'user_admin' || 'superadmin' => UserRole.userAdmin,
    'affiliate' => UserRole.affiliate,
    _ => UserRole.customer,
  };

  static String _normalizeSlug(String raw) => raw
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');

  void _seedDemoDiscussions() {
    final now = DateTime.now();
    const arjun = CommunityAuthor(
      id: 'seed_arjun',
      handle: 'arjun_quant',
      displayName: 'Arjun Mehta',
      userRole: UserRole.customer,
      subscriptionTier: 'pro',
      tier: AppTier.enterprise,
      verified: true,
    );
    const priya = CommunityAuthor(
      id: 'seed_priya',
      handle: 'priya_options',
      displayName: 'Priya Nair',
      userRole: UserRole.customer,
      subscriptionTier: 'basic',
      tier: AppTier.premium,
      verified: true,
    );
    const desk = CommunityAuthor(
      id: 'seed_desk',
      handle: 'alphajournal_desk',
      displayName: 'AlphaJournal Research',
      userRole: UserRole.userAdmin,
      subscriptionTier: 'pro',
      tier: AppTier.enterprise,
      verified: true,
    );

    const d1Id = 'disc_options_gamma_hedge';
    const r1AcceptedId = 'drep_options_gamma_ans';
    _byId[d1Id] = CommunityDiscussion(
      id: d1Id,
      discussionNumber: 101,
      topicSlug: 'options-fno',
      topicName: 'Options & F&O',
      topicEmoji: '⚡',
      author: priya,
      category: CommunityDiscussionCategory.qa,
      status: CommunityDiscussionStatus.answered,
      title:
          r'How do you manage gamma risk on weekly $NIFTY short strangles near expiry?',
      body:
          'When holding short weekly strangles on \$NIFTY with IV rank below 25, intraday 1% spikes can hurt fast on expiry day.\n\n'
          'Do you dynamically delta-hedge with futures, roll the untested wing, or convert into an iron fly once short delta crosses 0.35? #OptionsSelling #RiskManagement',
      createdAt: now.subtract(const Duration(hours: 18)),
      lastActivityAt: now.subtract(const Duration(hours: 2)),
      tickers: const <String>['NIFTY'],
      tags: const <String>['optionsselling', 'riskmanagement'],
      acceptedReplyId: r1AcceptedId,
      isPinned: true,
      upvotesCount: 38,
      repliesCount: 2,
      sharesCount: 6,
      viewsCount: 412,
      bookmarksCount: 19,
      participantsCount: 14,
      reactions: const <String, int>{'👍': 14, '🎯': 9, '💡': 6},
    );
    _repliesByDiscussion[d1Id] = <CommunityDiscussionReply>[
      CommunityDiscussionReply(
        id: r1AcceptedId,
        discussionId: d1Id,
        author: arjun,
        body:
            'In low-IV regimes (< 25 IVR), **rolling the untested wing** quickly traps you in whipsaws. '
            'Our desk rule: convert to a defined-risk iron fly at 0.32 delta and cap max loss at `1.2x` collected credit. '
            'That caps tail gamma without burning brokerage on repeated adjustments.',
        createdAt: now.subtract(const Duration(hours: 14)),
        isAccepted: true,
        upvotesCount: 29,
        replies: <CommunityDiscussionReply>[
          CommunityDiscussionReply(
            id: 'drep_options_gamma_child',
            discussionId: d1Id,
            parentReplyId: r1AcceptedId,
            author: priya,
            body: 'Tested the 0.32 delta iron-fly trigger on last 6 expiries — cut worst drawdown by 42%. Marking as accepted!',
            createdAt: now.subtract(const Duration(hours: 2)),
            upvotesCount: 7,
          ),
        ],
      ),
    ];

    const d2Id = 'disc_price_action_nvda_breakout';
    _byId[d2Id] = CommunityDiscussion(
      id: d2Id,
      discussionNumber: 102,
      topicSlug: 'price-action',
      topicName: 'Price Action',
      topicEmoji: '📈',
      author: arjun,
      category: CommunityDiscussionCategory.thesis,
      status: CommunityDiscussionStatus.open,
      title: r'$NVDA multi-week base breakout — institutional accumulation or bull trap?',
      body:
          'Volume shelf on the daily chart shows repeated absorption above prior swing highs on \$NVDA while \$QQQ holds 20 EMA.\n\n'
          'Key invalidation sits below the weekly pivot. Looking for counter-theses before scaling size. #Breakout #PriceAction',
      createdAt: now.subtract(const Duration(hours: 9)),
      lastActivityAt: now.subtract(const Duration(hours: 1)),
      tickers: const <String>['NVDA', 'QQQ'],
      tags: const <String>['breakout', 'priceaction'],
      tradeSetup: const CommunityTradeSetup(
        ticker: 'NVDA',
        side: 'LONG',
        entry: '138.50',
        stopLoss: '131.20',
        target: '156.00',
        timeframe: 'Daily',
      ),
      upvotesCount: 24,
      repliesCount: 1,
      sharesCount: 4,
      bullVotesCount: 19,
      neutralVotesCount: 5,
      bearVotesCount: 4,
    );
    _repliesByDiscussion[d2Id] = <CommunityDiscussionReply>[
      CommunityDiscussionReply(
        id: 'drep_nvda_bear_1',
        discussionId: d2Id,
        author: desk,
        body:
            'Watch the upcoming semis earnings cluster — if gross margin guidance compresses even 50 bps, breakout buyers above 138 could get trapped fast.',
        createdAt: now.subtract(const Duration(hours: 1)),
        stance: CommunityDiscussionStance.counterpoint,
        upvotesCount: 11,
      ),
    ];

    const d3Id = 'disc_macro_rbi_fed_debate';
    _byId[d3Id] = CommunityDiscussion(
      id: d3Id,
      discussionNumber: 103,
      topicSlug: 'macro-fx',
      topicName: 'Macro & FX',
      topicEmoji: '🌍',
      author: desk,
      category: CommunityDiscussionCategory.macroDebate,
      status: CommunityDiscussionStatus.open,
      title:
          r'Rate-cut path debate: Financials & $BANKNIFTY leadership vs defensive rotation',
      body:
          'With global yields stabilizing and domestic liquidity improving, does \$BANKNIFTY lead the next quarterly leg, or should portfolios stay hedged in Gold (\$GOLD) and Pharma? #Macro #BankNifty',
      createdAt: now.subtract(const Duration(days: 1)),
      lastActivityAt: now.subtract(const Duration(hours: 5)),
      tickers: const <String>['BANKNIFTY', 'GOLD'],
      tags: const <String>['macro', 'banknifty'],
      upvotesCount: 45,
      repliesCount: 0,
      sharesCount: 9,
      viewsCount: 628,
      bookmarksCount: 27,
      participantsCount: 22,
      bullVotesCount: 31,
      neutralVotesCount: 9,
      bearVotesCount: 12,
      reactions: const <String, int>{'🔥': 18, '🚀': 11, '👀': 8},
      poll: CommunityDiscussionPoll(
        question: 'Which sector leads the next 90 days after the rate decision?',
        closesAt: now.add(const Duration(days: 5)),
        options: const <CommunityDiscussionPollOption>[
          CommunityDiscussionPollOption(
            id: 'opt_1',
            label: r'Private Banks & $BANKNIFTY',
            votesCount: 34,
          ),
          CommunityDiscussionPollOption(
            id: 'opt_2',
            label: r'Gold ($GOLD) & Defensive Pharma',
            votesCount: 21,
          ),
          CommunityDiscussionPollOption(
            id: 'opt_3',
            label: 'IT & Midcap Industrials',
            votesCount: 15,
          ),
        ],
      ),
    );

    const d4Id = 'disc_quant_expectancy_lab';
    _byId[d4Id] = CommunityDiscussion(
      id: d4Id,
      discussionNumber: 104,
      topicSlug: 'quant-algo',
      topicName: 'Quant & Algo',
      topicEmoji: '🤖',
      author: arjun,
      category: CommunityDiscussionCategory.strategyLab,
      status: CommunityDiscussionStatus.open,
      title: 'Peer Review: Opening Range Breakout (ORB) filter using ATR compression',
      body:
          'Adding a prior-day NR7 / ATR-percentile < 30 filter reduced total trades by 46% but lifted Profit Factor from `1.28` to `1.84` over 3 years of intraday data.\n\n'
          'Has anyone validated slippage impact during the first 5 minutes on midcap futures? #SwingTrading #Journaling',
      createdAt: now.subtract(const Duration(days: 2)),
      lastActivityAt: now.subtract(const Duration(hours: 12)),
      tickers: const <String>['NIFTY'],
      tags: const <String>['swingtrading', 'journaling'],
      upvotesCount: 19,
      repliesCount: 0,
      sharesCount: 3,
    );
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    CommunityDiscussionsRepositoryScope.unregister(this);
    super.dispose();
  }
}
