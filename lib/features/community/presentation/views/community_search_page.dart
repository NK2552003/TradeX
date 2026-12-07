import 'dart:async';
import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart' hide CommunityPostCard;
// Both unified libraries are required by the project UI contract.
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/views/community_post_detail_view.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_feed_list.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_design.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_post_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_trader_card.dart';

/// Full-page search experience for posts, traders, and cashtags.
class CommunitySearchPage extends StatefulWidget {
  const CommunitySearchPage({
    super.key,
    required this.repository,
    this.initialQuery = '',
    this.currentUser,
    this.onPostTap,
    this.onAuthorTap,
    this.onHashtagTap,
    this.onBack,
    this.onOpenRef,
  });

  final CommunityRepository repository;
  final String initialQuery;
  final CommunityAuthor? currentUser;
  final ValueChanged<CommunityPost>? onPostTap;
  final ValueChanged<CommunityAuthor>? onAuthorTap;
  final ValueChanged<String>? onHashtagTap;
  final VoidCallback? onBack;
  final ValueChanged<AppLinkRef>? onOpenRef;

  @override
  State<CommunitySearchPage> createState() => _CommunitySearchPageState();
}

class _CommunitySearchPageState extends State<CommunitySearchPage> {
  String _query = '';
  int _selectedCategory = 0; // All, Posts, Traders
  final List<String> _recentSearches = [];
  Timer? _searchDebounce;
  int _searchReqId = 0;
  bool _searchingRemote = false;
  String? _searchError;
  List<CommunityPost> _remotePosts = const <CommunityPost>[];
  List<CommunityAuthor> _remoteUsers = const <CommunityAuthor>[];

  @override
  void initState() {
    super.initState();
    _query = widget.initialQuery;
    widget.repository.addListener(_onRepositoryChanged);
    if (_query.trim().isNotEmpty) {
      _triggerRemoteSearch(_query);
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    widget.repository.removeListener(_onRepositoryChanged);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CommunitySearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      oldWidget.repository.removeListener(_onRepositoryChanged);
      widget.repository.addListener(_onRepositoryChanged);
    }
  }

  void _onRepositoryChanged() {
    if (mounted) setState(() {});
  }

  void _onSearch(String value) {
    setState(() {
      _query = value;
      _searchError = null;
      if (value.trim().isEmpty) {
        _remotePosts = const <CommunityPost>[];
        _remoteUsers = const <CommunityAuthor>[];
        _searchingRemote = false;
      }
    });
    _triggerRemoteSearch(value);
  }

  void _triggerRemoteSearch(String raw) {
    _searchDebounce?.cancel();
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;
    final int req = ++_searchReqId;
    _searchDebounce = Timer(const Duration(milliseconds: 250), () async {
      if (!mounted || req != _searchReqId) return;
      setState(() {
        _searchingRemote = true;
        _searchError = null;
      });
      try {
        final bool isTag = trimmed.startsWith('#');
        final bool isTicker = trimmed.startsWith(r'$');
        final results = await Future.wait<dynamic>(<Future<dynamic>>[
          widget.repository.searchPostsRemote(
            query: (!isTag && !isTicker) ? trimmed : null,
            tag: isTag ? trimmed.substring(1) : null,
            ticker: isTicker ? trimmed.substring(1) : null,
            limit: 30,
          ),
          widget.repository.searchProfilesRemote(trimmed, limit: 15),
        ]);
        if (!mounted || req != _searchReqId) return;
        setState(() {
          _remotePosts = results[0] as List<CommunityPost>;
          _remoteUsers = results[1] as List<CommunityAuthor>;
          _searchingRemote = false;
        });
      } catch (_) {
        if (!mounted || req != _searchReqId) return;
        setState(() {
          _searchingRemote = false;
          _searchError = 'Remote search unavailable — showing cached results.';
        });
      }
    });
  }

  void _rememberSearch(String value) {
    final term = value.trim();
    if (term.isEmpty) return;
    setState(() {
      _recentSearches.removeWhere(
        (item) => item.toLowerCase() == term.toLowerCase(),
      );
      _recentSearches.insert(0, term);
      if (_recentSearches.length > 6) _recentSearches.removeLast();
    });
  }

  void _openPost(CommunityPost post) {
    _rememberSearch(_query);
    if (widget.onPostTap != null) {
      widget.onPostTap!(post);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CommunityPostDetailView(
          post: post,
          repository: widget.repository,
          currentUser: widget.currentUser ?? widget.repository.currentAuthor,
          onAuthorTap: widget.onAuthorTap,
          onOpenRef: widget.onOpenRef,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;

    final List<CommunityPost> matchedPosts;
    final List<CommunityAuthor> matchedUsers;
    if (_query.trim().isEmpty) {
      matchedPosts = const <CommunityPost>[];
      matchedUsers = const <CommunityAuthor>[];
    } else {
      final postMap = <String, CommunityPost>{
        for (final p in widget.repository.searchPosts(_query)) p.id: p,
        for (final p in _remotePosts) p.id: p,
      };
      matchedPosts = postMap.values.toList(growable: false);
      final userMap = <String, CommunityAuthor>{
        for (final u in widget.repository.searchUsers(_query)) u.id: u,
        for (final u in _remoteUsers) u.id: u,
      };
      matchedUsers = userMap.values.toList(growable: false);
    }

    return Scaffold(
      backgroundColor: colors.background,
      appBar: AppBar(
        backgroundColor: colors.surface,
        elevation: 0,
        leading: UiIconButton(
          icon: Icons.arrow_back,
          variant: UiVariant.ghost,
          tooltip: 'Back',
          onPressed: () => widget.onBack != null
              ? widget.onBack!()
              : Navigator.of(context).pop(),
        ),
        title: UiInput.search(
          value: _query,
          hintText: 'Search community, tickers, traders...',
          onChanged: _onSearch,
          onSubmitted: _rememberSearch,
          onClear: () => _onSearch(''),
        ),
      ),
      body: widget.repository.isLoading && widget.repository.forYouPosts.isEmpty
          ? UiSkeleton.search()
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: kCommunityMaxWidth),
                child: Column(
                  children: [
                    if (_query.isNotEmpty) ...[
                      Container(
                        color: colors.surface,
                        padding: EdgeInsets.symmetric(
                          horizontal: context.sp(12),
                          vertical: context.sp(8),
                        ),
                        child: UiTabs(
                          tabs: const ['All', 'Posts', 'Traders'],
                          selectedIndex: _selectedCategory,
                          onChanged: (idx) =>
                              setState(() => _selectedCategory = idx),
                        ),
                      ),
                      const UiDivider(),
                      if (_searchingRemote)
                        const LinearProgressIndicator(minHeight: 2),
                      if (_searchError != null)
                        Padding(
                          padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
                          child: UiCallout(
                            message: _searchError!,
                            intent: UiIntent.warning,
                            action: UiButton(
                              label: 'Retry',
                              size: UiSize.xs,
                              variant: UiVariant.outline,
                              onPressed: () => _triggerRemoteSearch(_query),
                            ),
                          ),
                        ),
                    ],

                    Expanded(
                      child: _query.isEmpty
                          ? _buildRecentSearches()
                          : _buildSearchResults(matchedPosts, matchedUsers),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildRecentSearches() {
    final theme = context.ui;
    return ListView(
      padding: EdgeInsets.all(context.sp(theme.spacing.md)),
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: context.sp(theme.spacing.sm),
          children: [
            Text('Recent Searches', style: context.uiText.subheading),
            if (_recentSearches.isNotEmpty)
              UiButton(
                label: 'Clear all',
                variant: UiVariant.ghost,
                size: UiSize.sm,
                onPressed: () => setState(() => _recentSearches.clear()),
              ),
          ],
        ),
        UiGap.v(theme.spacing.sm),
        if (_recentSearches.isEmpty)
          const UiEmptyState(
            icon: Icons.search,
            title: 'Search your community',
            message:
                'Find posts by keyword, ticker, or trader. Submitted searches appear here during this visit.',
          )
        else
          Wrap(
            spacing: context.sp(theme.spacing.sm),
            runSpacing: context.sp(theme.spacing.sm),
            children: [
              for (final term in _recentSearches)
                UiButton(
                  label: term,
                  icon: Icons.history,
                  variant: UiVariant.outline,
                  onPressed: () {
                    _onSearch(term);
                    _rememberSearch(term);
                  },
                ),
            ],
          ),
        if (widget.repository.trendingTags.isNotEmpty) ...[
          UiGap.v(theme.spacing.lg),
          Text('Trending #Tags', style: context.uiText.subheading),
          UiGap.v(theme.spacing.sm),
          Wrap(
            spacing: context.sp(theme.spacing.xs),
            runSpacing: context.sp(theme.spacing.xs),
            children: [
              for (final tag in widget.repository.trendingTags.take(12))
                UiButton(
                  label: '#${tag.displayName}',
                  variant: UiVariant.soft,
                  size: UiSize.sm,
                  onPressed: () {
                    if (widget.onHashtagTap != null) {
                      widget.onHashtagTap!('#${tag.displayName}');
                    } else {
                      _onSearch('#${tag.displayName}');
                      _rememberSearch('#${tag.displayName}');
                    }
                  },
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildSearchResults(
    List<CommunityPost> posts,
    List<CommunityAuthor> traders,
  ) {
    final isEmpty = switch (_selectedCategory) {
      1 => posts.isEmpty,
      2 => traders.isEmpty,
      _ => posts.isEmpty && traders.isEmpty,
    };
    if (isEmpty) {
      return Center(
        child: UiEmptyState(
          icon: Icons.search_off,
          title: switch (_selectedCategory) {
            1 => 'No matching posts',
            2 => 'No matching traders',
            _ => 'No results found for "$_query"',
          },
          message:
              'Try checking your spelling or searching for a different keyword or symbol.',
        ),
      );
    }

    if (_selectedCategory == 1) {
      return CommunityFeedList(
        posts: posts,
        framed: true,
        showAdvertisements: false,
        onPostTap: _openPost,
        repository: widget.repository,
        currentUser: widget.currentUser ?? widget.repository.currentAuthor,
        onAuthorTap: widget.onAuthorTap,
        onOpenRef: widget.onOpenRef,
        onTagTap: widget.onHashtagTap,
      );
    }

    if (_selectedCategory == 2) {
      return ListView.separated(
        padding: EdgeInsets.all(context.sp(16)),
        itemCount: traders.length,
        separatorBuilder: (_, _) => SizedBox(height: context.sp(12)),
        itemBuilder: (ctx, idx) {
          final author = traders[idx];
          return CommunityTraderCard(
            trader: author,
            onTap: () => widget.onAuthorTap?.call(author),
            onFollow: author.id == widget.repository.currentAuthor.id
                ? null
                : () => widget.repository.toggleFollow(author.id),
          );
        },
      );
    }

    // Category 0: All
    final colors = context.ui.colors;
    return ListView(
      children: [
        if (traders.isNotEmpty) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(
              context.sp(16),
              context.sp(16),
              context.sp(16),
              context.sp(8),
            ),
            child: Text(
              'Traders',
              style: context.uiText.subheading.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.foreground,
              ),
            ),
          ),
          ...traders
              .take(2)
              .map(
                (author) => Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: context.sp(16),
                    vertical: context.sp(4),
                  ),
                  child: CommunityTraderCard(
                    trader: author,
                    onTap: () => widget.onAuthorTap?.call(author),
                    onFollow: author.id == widget.repository.currentAuthor.id
                        ? null
                        : () => widget.repository.toggleFollow(author.id),
                  ),
                ),
              ),
          SizedBox(height: context.sp(12)),
          const UiDivider(),
        ],
        if (posts.isNotEmpty) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(
              context.sp(16),
              context.sp(16),
              context.sp(16),
              context.sp(8),
            ),
            child: Text(
              'Posts',
              style: context.uiText.subheading.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.foreground,
              ),
            ),
          ),
          if (context.uiRes.isMobile)
            for (final post in posts) ...<Widget>[
              const UiDivider(spacing: 0),
              CommunityPostCard(
                key: ValueKey<String>('search-post-${post.id}'),
                post: post,
                variant: CommunityPostCardVariant.feed,
                repository: widget.repository,
                currentUser:
                    widget.currentUser ?? widget.repository.currentAuthor,
                onTap: () => _openPost(post),
                onLike: () => widget.repository.toggleLike(post.id),
                onRepost: () => widget.repository.toggleRepost(post.id),
                onBookmark: () => widget.repository.toggleBookmark(post.id),
                onAuthorTap: widget.onAuthorTap,
                onOpenRef: widget.onOpenRef,
                onTagTap: widget.onHashtagTap,
              ),
            ]
          else
            Padding(
              padding: EdgeInsets.fromLTRB(
                context.sp(16),
                0,
                context.sp(16),
                context.sp(20),
              ),
              child: Container(
                key: const ValueKey<String>('search-posts-feed-frame'),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(context.sz(20)),
                  border: Border.all(
                    color: colors.border,
                    width: context.ui.borders.hairline,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(context.sz(20)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      for (int i = 0; i < posts.length; i++) ...<Widget>[
                        if (i > 0) const UiDivider(spacing: 0),
                        CommunityPostCard(
                          key: ValueKey<String>('search-post-${posts[i].id}'),
                          post: posts[i],
                          variant: CommunityPostCardVariant.feed,
                          repository: widget.repository,
                          currentUser:
                              widget.currentUser ??
                              widget.repository.currentAuthor,
                          onTap: () => _openPost(posts[i]),
                          onLike: () =>
                              widget.repository.toggleLike(posts[i].id),
                          onRepost: () =>
                              widget.repository.toggleRepost(posts[i].id),
                          onBookmark: () =>
                              widget.repository.toggleBookmark(posts[i].id),
                          onAuthorTap: widget.onAuthorTap,
                          onOpenRef: widget.onOpenRef,
                          onTagTap: widget.onHashtagTap,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }
}
