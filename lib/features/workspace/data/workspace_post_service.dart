import 'package:alphajournal/core/config/customer_data_policy.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/app-ui/models/app_models.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/utils/app_visibility.dart';

/// Metadata for a community/social post linked to a Writing Desk record.
@immutable
class AppPostLinkInfo {
  const AppPostLinkInfo({
    required this.postId,
    required this.postTitle,
    required this.authorName,
    required this.authorHandle,
    required this.recordKind,
    required this.recordId,
    required this.publishedAt,
    this.likesCount = 0,
    this.commentsCount = 0,
    this.sharesCount = 0,
    this.status = 'published',
  });

  final String postId;
  final String postTitle;
  final String authorName;
  final String authorHandle;
  final AppLinkKind recordKind;
  final String recordId;
  final DateTime publishedAt;
  final int likesCount;
  final int commentsCount;
  final int sharesCount;
  final String status;

  AppPostLinkInfo copyWith({
    String? postId,
    String? postTitle,
    String? authorName,
    String? authorHandle,
    AppLinkKind? recordKind,
    String? recordId,
    DateTime? publishedAt,
    int? likesCount,
    int? commentsCount,
    int? sharesCount,
    String? status,
  }) {
    return AppPostLinkInfo(
      postId: postId ?? this.postId,
      postTitle: postTitle ?? this.postTitle,
      authorName: authorName ?? this.authorName,
      authorHandle: authorHandle ?? this.authorHandle,
      recordKind: recordKind ?? this.recordKind,
      recordId: recordId ?? this.recordId,
      publishedAt: publishedAt ?? this.publishedAt,
      likesCount: likesCount ?? this.likesCount,
      commentsCount: commentsCount ?? this.commentsCount,
      sharesCount: sharesCount ?? this.sharesCount,
      status: status ?? this.status,
    );
  }
}

/// Dynamic, un-hardcoded service providing social post linking and engagement
/// analytics for notes, attached journal entries, and strategies.
class WorkspacePostService {
  WorkspacePostService._() {
    AppVisibility.instance.addListener(_onVisibilityChanged);
    if (SupabaseConfig.isConfigured) {
      unawaited(_initSupabase());
    } else {
      _seedDefaultMockData();
    }
  }

  static final WorkspacePostService instance = WorkspacePostService._();

  final List<AppPostLinkInfo> _links = <AppPostLinkInfo>[];
  final StreamController<List<AppPostLinkInfo>> _controller =
      StreamController<List<AppPostLinkInfo>>.broadcast();

  static const Duration _freshTtl = Duration(minutes: 5);

  RealtimeChannel? _realtimeChannel;
  Timer? _realtimeDebounceTimer;
  Future<void>? _inFlightFetch;
  String? _boundUserId;
  DateTime? _lastSyncedAt;

  void _onVisibilityChanged(bool isVisible) {
    if (!isVisible || !SupabaseConfig.isConfigured) return;
    final uid = _resolveUserId();
    if (uid.isEmpty) return;
    final bool userChanged = _boundUserId != uid;
    final bool needsRealtime = userChanged || _realtimeChannel == null;
    final bool isStale =
        userChanged ||
        _lastSyncedAt == null ||
        DateTime.now().toUtc().difference(_lastSyncedAt!) > _freshTtl;
    if (!needsRealtime && !isStale) return;
    if (userChanged) {
      _teardownRealtime();
      _links.clear();
      _lastSyncedAt = null;
      _boundUserId = uid;
      unawaited(_initSupabase());
      return;
    }
    if (isStale) {
      unawaited(fetchFromSupabase());
    }
    if (needsRealtime) {
      _subscribeRealtime();
    }
  }

  void _teardownRealtime() {
    _realtimeDebounceTimer?.cancel();
    _realtimeDebounceTimer = null;
    final ch = _realtimeChannel;
    _realtimeChannel = null;
    if (ch != null && SupabaseConfig.isConfigured) {
      try {
        SupabaseConfig.client?.removeChannel(ch);
      } catch (_) {}
    }
  }

  /// Clears User A's linked workspace posts and Realtime subscription on sign-out.
  void resetForSignOut() {
    _teardownRealtime();
    _boundUserId = null;
    _inFlightFetch = null;
    _lastSyncedAt = null;
    _links.clear();
    if (!_controller.isClosed) {
      _controller.add(const <AppPostLinkInfo>[]);
    }
  }

  /// Re-binds the service when a new user signs in after sign-out.
  void rebindForCurrentUser() {
    if (!SupabaseConfig.isConfigured) return;
    final uid = _resolveUserId();
    if (uid.isEmpty) {
      resetForSignOut();
      return;
    }
    if (_boundUserId == uid && _realtimeChannel != null) return;
    _teardownRealtime();
    _links.clear();
    _lastSyncedAt = null;
    _boundUserId = uid;
    unawaited(_initSupabase());
  }

  Stream<List<AppPostLinkInfo>> watchLinks() => _controller.stream;

  List<AppPostLinkInfo> get allLinks =>
      List<AppPostLinkInfo>.unmodifiable(_links);

  String _resolveUserId() {
    if (SupabaseConfig.isConfigured) {
      final uid = SupabaseConfig.client?.auth.currentUser?.id;
      if (uid != null && uid.isNotEmpty) return uid;
    }
    return '';
  }

  Future<void> _initSupabase() async {
    final uid = _resolveUserId();
    if (uid.isEmpty) return;
    _boundUserId = uid;
    await fetchFromSupabase();
    _subscribeRealtime();
  }

  Future<void> fetchFromSupabase() {
    if (_inFlightFetch != null) return _inFlightFetch!;
    final future = _fetchFromSupabaseImpl();
    _inFlightFetch = future;
    return future.whenComplete(() {
      if (identical(_inFlightFetch, future)) {
        _inFlightFetch = null;
      }
    });
  }

  Future<void> _fetchFromSupabaseImpl() async {
    if (!SupabaseConfig.isConfigured) return;
    final client = SupabaseConfig.client;
    if (client == null) return;
    final uid = _resolveUserId();
    if (uid.isEmpty) return;

    try {
      final edges = await client
          .from('universal_link_edges')
          .select(
            'id, source_kind, source_id, target_kind, target_id, label, metadata',
          )
          .eq('user_id', uid)
          .or('source_kind.eq.communityPost,target_kind.eq.communityPost')
          .limit(100);

      final parsedEdges =
          <({String postId, AppLinkKind recordKind, String recordId})>[];
      final uniquePostIds = <String>{};

      for (final row in edges as List<dynamic>) {
        final map = row as Map<String, dynamic>;
        final srcKind = map['source_kind'] as String? ?? '';
        final isSrcPost = srcKind == 'communityPost';
        final postId =
            (isSrcPost ? map['source_id'] : map['target_id'])?.toString() ?? '';
        final recordKindStr =
            (isSrcPost ? map['target_kind'] : map['source_kind'])?.toString() ??
            '';
        final recordId =
            (isSrcPost ? map['target_id'] : map['source_id'])?.toString() ?? '';
        if (postId.isEmpty || recordId.isEmpty) continue;

        final AppLinkKind recordKind = AppLinkKind.values.firstWhere(
          (k) => k.name.toLowerCase() == recordKindStr.toLowerCase(),
          orElse: () => AppLinkKind.note,
        );
        parsedEdges.add((
          postId: postId,
          recordKind: recordKind,
          recordId: recordId,
        ));
        uniquePostIds.add(postId);
      }

      // Batch-fetch all referenced community_posts in a single query instead of N+1
      final postsById = <String, Map<String, dynamic>>{};
      if (uniquePostIds.isNotEmpty) {
        final postRows = await client
            .from('community_posts')
            .select(
              'id, title, body, likes_count, comments_count, reposts_count, created_at, profiles!community_posts_author_id_fkey(display_name, handle)',
            )
            .inFilter('id', uniquePostIds.toList());
        for (final raw in (postRows as List<dynamic>).whereType<Map>()) {
          final map = Map<String, dynamic>.from(raw);
          final id = map['id']?.toString() ?? '';
          if (id.isNotEmpty) postsById[id] = map;
        }
      }

      final List<AppPostLinkInfo> loaded = [];
      for (final edge in parsedEdges) {
        final postRow = postsById[edge.postId];
        final prof = postRow?['profiles'] as Map<String, dynamic>? ?? {};
        final postTitle =
            postRow?['title'] as String? ??
            (postRow?['body'] as String? ?? 'Post');
        final authorName = prof['display_name'] as String? ?? 'Trader';
        final authorHandle = prof['handle'] != null
            ? '@${prof['handle']}'
            : '@trader';
        final likes = (postRow?['likes_count'] as num?)?.toInt() ?? 0;
        final comments = (postRow?['comments_count'] as num?)?.toInt() ?? 0;
        final shares = (postRow?['reposts_count'] as num?)?.toInt() ?? 0;
        final pubAt =
            DateTime.tryParse(postRow?['created_at']?.toString() ?? '') ??
            DateTime.now();

        loaded.add(
          AppPostLinkInfo(
            postId: edge.postId,
            postTitle: postTitle,
            authorName: authorName,
            authorHandle: authorHandle,
            recordKind: edge.recordKind,
            recordId: edge.recordId,
            publishedAt: pubAt,
            likesCount: likes,
            commentsCount: comments,
            sharesCount: shares,
          ),
        );
      }

      if (loaded.isNotEmpty || !CustomerDataPolicy.allowDemo) {
        _links.clear();
        _links.addAll(loaded);
        _controller.add(allLinks);
      } else if (_links.isEmpty) {
        _seedDefaultMockData();
      }
      _lastSyncedAt = DateTime.now().toUtc();
    } catch (e) {
      debugPrint('[WorkspacePostService] fetchFromSupabase error: $e');
      if (_links.isEmpty) {
        _seedDefaultMockData();
      }
    }
  }

  void _subscribeRealtime() {
    if (!SupabaseConfig.isConfigured) return;
    final client = SupabaseConfig.client;
    if (client == null) return;
    final uid = _resolveUserId();
    if (uid.isEmpty) return;

    try {
      if (_realtimeChannel != null) {
        unawaited(client.removeChannel(_realtimeChannel!));
        _realtimeChannel = null;
      }
      _realtimeChannel = client.channel('public:workspace_links:$uid')
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'universal_link_edges',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: uid,
          ),
          callback: (_) {
            _realtimeDebounceTimer?.cancel();
            _realtimeDebounceTimer = Timer(
              const Duration(milliseconds: 600),
              () => unawaited(fetchFromSupabase()),
            );
          },
        )
        ..subscribe();
    } catch (e) {
      debugPrint('[WorkspacePostService] subscribeRealtime error: $e');
    }
  }

  void _seedDefaultMockData() {
    if (!CustomerDataPolicy.allowDemo) return;
    final DateTime now = DateTime.now();
    _links.addAll(<AppPostLinkInfo>[
      AppPostLinkInfo(
        postId: 'post_q1',
        postTitle: 'Momentum Strategy Backtest & Methodology Write-Up',
        authorName: 'Dr. Aris Thorne',
        authorHandle: '@aris_quant',
        recordKind: AppLinkKind.strategy,
        recordId: 'stg_2',
        publishedAt: now.subtract(const Duration(days: 1)),
        likesCount: 834,
        commentsCount: 91,
        sharesCount: 207,
      ),
      AppPostLinkInfo(
        postId: 'post_a2',
        postTitle: 'Weekly Review: Process Over Outcome & 2-Strike Rule',
        authorName: 'Alex Vance',
        authorHandle: '@alex_vance',
        recordKind: AppLinkKind.note,
        recordId: 'note_001',
        publishedAt: now.subtract(const Duration(hours: 6)),
        likesCount: 94,
        commentsCount: 11,
        sharesCount: 16,
      ),
      AppPostLinkInfo(
        postId: 'post_a1',
        postTitle: 'NIFTY Opening Range Breakout Execution (+2.4R)',
        authorName: 'Alex Vance',
        authorHandle: '@alex_vance',
        recordKind: AppLinkKind.journal,
        recordId: 'trd_nifty50_0',
        publishedAt: now.subtract(const Duration(days: 2)),
        likesCount: 148,
        commentsCount: 19,
        sharesCount: 32,
      ),
      AppPostLinkInfo(
        postId: 'post_nitish_1',
        postTitle: 'BANKNIFTY 15-Min Consolidation Range Breakout Plan',
        authorName: 'Nitish Kumar',
        authorHandle: '@nitish_trader',
        recordKind: AppLinkKind.note,
        recordId: 'note_006',
        publishedAt: now.subtract(const Duration(days: 3)),
        likesCount: 56,
        commentsCount: 12,
        sharesCount: 8,
      ),
      AppPostLinkInfo(
        postId: 'post_a3',
        postTitle: 'RELIANCE 3-Week Consolidation Base Breakout Setup',
        authorName: 'Alex Vance',
        authorHandle: '@alex_vance',
        recordKind: AppLinkKind.strategy,
        recordId: 'stg_3',
        publishedAt: now.subtract(const Duration(days: 4)),
        likesCount: 215,
        commentsCount: 27,
        sharesCount: 48,
      ),
    ]);
  }

  /// Checks whether a specific record (note, trade, or strategy) is linked to a post.
  bool isLinked(AppLinkKind kind, String recordId) {
    if (recordId.isEmpty) return false;
    return _links.any(
      (AppPostLinkInfo p) =>
          p.recordKind == kind &&
          (p.recordId == recordId || recordId.contains(p.recordId)),
    );
  }

  /// Returns all posts linked to the specified record.
  List<AppPostLinkInfo> getLinksForRecord(AppLinkKind kind, String recordId) {
    if (recordId.isEmpty) return const <AppPostLinkInfo>[];
    return _links
        .where(
          (AppPostLinkInfo p) =>
              p.recordKind == kind &&
              (p.recordId == recordId || recordId.contains(p.recordId)),
        )
        .toList(growable: false);
  }

  /// Returns the first post linked to this record, if any.
  AppPostLinkInfo? getPrimaryLink(AppLinkKind kind, String recordId) {
    final List<AppPostLinkInfo> matches = getLinksForRecord(kind, recordId);
    return matches.isNotEmpty ? matches.first : null;
  }

  /// Total count of records linked to posts, optionally filtered by record kind.
  int totalLinkedPosts({AppLinkKind? kind}) {
    if (kind == null) return _links.length;
    return _links.where((AppPostLinkInfo p) => p.recordKind == kind).length;
  }

  /// Total social likes across linked posts.
  int totalLikes({AppLinkKind? kind}) {
    final Iterable<AppPostLinkInfo> filtered = kind == null
        ? _links
        : _links.where((p) => p.recordKind == kind);
    return filtered.fold<int>(0, (sum, p) => sum + p.likesCount);
  }

  /// Total comments across linked posts.
  int totalComments({AppLinkKind? kind}) {
    final Iterable<AppPostLinkInfo> filtered = kind == null
        ? _links
        : _links.where((p) => p.recordKind == kind);
    return filtered.fold<int>(0, (sum, p) => sum + p.commentsCount);
  }

  /// Total shares across linked posts.
  int totalShares({AppLinkKind? kind}) {
    final Iterable<AppPostLinkInfo> filtered = kind == null
        ? _links
        : _links.where((p) => p.recordKind == kind);
    return filtered.fold<int>(0, (sum, p) => sum + p.sharesCount);
  }

  /// Increments the share count on any linked workspace records for [postId].
  void recordShare(String postId) {
    if (postId.isEmpty) return;
    bool changed = false;
    for (int i = 0; i < _links.length; i++) {
      if (_links[i].postId == postId) {
        _links[i] = _links[i].copyWith(sharesCount: _links[i].sharesCount + 1);
        changed = true;
      }
    }
    if (changed) {
      _controller.add(allLinks);
    }
  }

  /// Links a record to a new community post.
  void linkRecord({
    required AppLinkKind kind,
    required String recordId,
    required String postTitle,
    String? postId,
    String authorName = 'Trader',
    String authorHandle = '@trader',
  }) {
    final String resolvedPostId =
        postId ?? 'post-${DateTime.now().millisecondsSinceEpoch}';
    final AppPostLinkInfo post = AppPostLinkInfo(
      postId: resolvedPostId,
      postTitle: postTitle,
      authorName: authorName,
      authorHandle: authorHandle,
      recordKind: kind,
      recordId: recordId,
      publishedAt: DateTime.now(),
    );
    _links.removeWhere(
      (AppPostLinkInfo p) =>
          p.postId == resolvedPostId && p.recordId == recordId,
    );
    _links.add(post);
    _controller.add(allLinks);

    if (SupabaseConfig.isConfigured) {
      unawaited(() async {
        try {
          final client = SupabaseConfig.client!;
          final userId = _resolveUserId();
          await client.from('universal_link_edges').insert({
            'user_id': userId,
            'source_kind': 'communityPost',
            'source_id': resolvedPostId,
            'target_kind': kind.name,
            'target_id': recordId,
          });
        } catch (e) {
          debugPrint('[WorkspacePostService] linkRecord error: $e');
        }
      }());
    }
  }

  /// Removes a link owned by the signed-in user.
  void unlinkRecord(String postId) {
    final cleanId = postId.trim();
    if (cleanId.isEmpty) return;
    _links.removeWhere((AppPostLinkInfo p) => p.postId == cleanId);
    _controller.add(allLinks);

    if (SupabaseConfig.isConfigured) {
      unawaited(() async {
        try {
          final client = SupabaseConfig.client!;
          final uid = _resolveUserId();
          if (uid.isEmpty) return;
          // Run two parameterized deletes scoped by user_id (no .or() interpolation).
          await client
              .from('universal_link_edges')
              .delete()
              .eq('user_id', uid)
              .eq('source_id', cleanId);
          await client
              .from('universal_link_edges')
              .delete()
              .eq('user_id', uid)
              .eq('target_id', cleanId);
        } catch (e) {
          debugPrint('[WorkspacePostService] unlinkRecord error: $e');
        }
      }());
    }
  }

  void dispose() {
    AppVisibility.instance.removeListener(_onVisibilityChanged);
    _teardownRealtime();
    _controller.close();
  }
}
