import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/community/data/community_discussions_repository.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/views/community_discussion_detail_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_discussions_board_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_post_detail_view.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_composer_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_design.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_feed_list.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_trader_card.dart';

/// Threads-grade Topic & Sub-Community Hub for topics (`topic:Price Action`),
/// `#hashtags`, and `$TICKER` discussions.
class CommunityHashtagPage extends StatefulWidget {
  const CommunityHashtagPage({
    super.key,
    required this.tag,
    required this.repository,
    this.discussionsRepo,
    this.currentUser,
    this.onPostTap,
    this.onOpenDiscussion,
    this.onShareDiscussionToFeed,
    this.onAuthorTap,
    this.onBack,
    this.onOpenRef,
    this.onTagTap,
  });

  final String tag;
  final CommunityRepository repository;
  final CommunityDiscussionsRepository? discussionsRepo;
  final CommunityAuthor? currentUser;
  final ValueChanged<CommunityPost>? onPostTap;
  final ValueChanged<CommunityDiscussion>? onOpenDiscussion;
  final ValueChanged<CommunityDiscussionSummary>? onShareDiscussionToFeed;
  final ValueChanged<CommunityAuthor>? onAuthorTap;
  final VoidCallback? onBack;
  final ValueChanged<AppLinkRef>? onOpenRef;
  final ValueChanged<String>? onTagTap;

  @override
  State<CommunityHashtagPage> createState() => _CommunityHashtagPageState();
}

class _CommunityHashtagPageState extends State<CommunityHashtagPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  bool _joining = false;
  late List<CommunityPost> _posts;
  List<CommunityPost> _remotePosts = const <CommunityPost>[];
  bool _loadingRemote = false;
  String? _remoteError;
  int _remoteRequestId = 0;

  static const List<String> _tabs = <String>[
    'Top',
    'Recent',
    'Discussions',
    'Traders',
  ];

  CommunityDiscussionsRepository? _localDiscussionsRepo;

  CommunityDiscussionsRepository get _effectiveDiscussionsRepo {
    final explicit = widget.discussionsRepo;
    final provided =
        (explicit != null && !explicit.isDisposed)
            ? explicit
            : CommunityDiscussionsRepositoryScope.active;
    if (provided != null) return provided;
    return _localDiscussionsRepo ??= CommunityDiscussionsRepository(
      autoFetch: false,
    );
  }

  bool get _isExplicitTopic =>
      widget.tag.trim().toLowerCase().startsWith('topic:');
  bool get _isTicker => widget.tag.trim().startsWith(r'$');

  String get _cleanTopicName {
    final raw = widget.tag.trim();
    if (_isExplicitTopic) {
      return raw.substring(6).trim();
    }
    return raw.replaceFirst(RegExp(r'^[#$]+'), '').trim();
  }

  CommunityTopic get _resolvedTopic =>
      widget.repository.resolveTopic(_cleanTopicName);

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _tabs.length, vsync: this)
      ..addListener(() {
        if (mounted && !_tabController.indexIsChanging) {
          setState(() {});
        }
      });
    _loadData();
    _fetchRemoteTagPosts();
    widget.repository.addListener(_onRepoChanged);
  }

  @override
  void didUpdateWidget(covariant CommunityHashtagPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tag != widget.tag ||
        oldWidget.repository != widget.repository) {
      if (oldWidget.repository != widget.repository) {
        oldWidget.repository.removeListener(_onRepoChanged);
        widget.repository.addListener(_onRepoChanged);
      }
      _remotePosts = const <CommunityPost>[];
      _loadData();
      _fetchRemoteTagPosts();
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _localDiscussionsRepo?.dispose();
    widget.repository.removeListener(_onRepoChanged);
    super.dispose();
  }

  void _onRepoChanged() {
    if (mounted) {
      setState(() => _loadData());
    }
  }

  void _loadData() {
    final clean = _cleanTopicName;
    if (clean.isEmpty) {
      _posts = const <CommunityPost>[];
      return;
    }
    final Map<String, CommunityPost> byId = <String, CommunityPost>{};
    for (final p in widget.repository.fetchTopicPosts(clean)) {
      byId[p.id] = p;
    }
    for (final p in _remotePosts) {
      byId.putIfAbsent(p.id, () => p);
    }
    _posts = byId.values.toList(growable: false);
  }

  Future<void> _fetchRemoteTagPosts() async {
    final clean = _cleanTopicName;
    if (clean.isEmpty) return;
    final int req = ++_remoteRequestId;
    if (mounted) {
      setState(() {
        _loadingRemote = true;
        _remoteError = null;
      });
    }
    try {
      final results = await widget.repository.searchPostsRemote(
        tag: (!_isExplicitTopic && !_isTicker) ? clean : null,
        topic: _isExplicitTopic ? clean : null,
        ticker: _isTicker ? clean : null,
        limit: 40,
      );
      if (!mounted || req != _remoteRequestId) return;
      setState(() {
        _remotePosts = results;
        _loadingRemote = false;
        _loadData();
      });
    } catch (e) {
      if (!mounted || req != _remoteRequestId) return;
      setState(() {
        _loadingRemote = false;
        _remoteError = 'Could not sync older posts right now.';
      });
    }
  }

  Future<void> _toggleJoin() async {
    if (_joining) return;
    final topic = _resolvedTopic;
    final bool wasJoined = widget.repository.isTopicJoined(topic.slug);
    setState(() => _joining = true);
    try {
      final ok = await widget.repository.toggleJoinTopic(topic);
      if (!mounted) return;
      if (ok) {
        UiToast.show(
          context,
          title: wasJoined ? 'Left topic' : 'Joined ${topic.name}',
          message: wasJoined
              ? 'Removed ${topic.name} from your joined topics.'
              : 'You are now a member of ${topic.name}.',
          intent: wasJoined ? UiIntent.neutral : UiIntent.success,
        );
      }
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  Future<void> _openTopicComposer(CommunityTopic topic) async {
    final author = widget.currentUser ?? widget.repository.currentAuthor;
    await UiDialog.show<void>(
      context,
      maxWidth: 620,
      child: SingleChildScrollView(
        child: CommunityComposerCard(
          author: author,
          repository: widget.repository,
          initialTopic: topic.name,
          hintText: 'Post about ${topic.name}…',
          onPostCreated: () {
            if (mounted) {
              Navigator.of(context).maybePop();
              setState(_loadData);
            }
          },
          onClose: () => Navigator.of(context).maybePop(),
        ),
      ),
    );
  }

  List<CommunityPost> _postsForTab(int index) {
    final posts = List<CommunityPost>.of(_posts);
    if (index == 1) {
      posts.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    } else {
      posts.sort(
        (a, b) => (b.likes + b.comments + b.reposts).compareTo(
          a.likes + a.comments + a.reposts,
        ),
      );
    }
    return posts;
  }

  List<CommunityAuthor> get _uniqueTraders {
    final seen = <String>{};
    final result = <CommunityAuthor>[];
    for (final post in _posts) {
      if (seen.add(post.author.id)) {
        result.add(post.author);
      }
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final colors = theme.colors;
    final topic = _resolvedTopic;
    final bool isJoined = widget.repository.isTopicJoined(topic.slug);
    final int postCount = _posts.length;
    final int traderCount = _uniqueTraders.length;
    final String displayTitle = _isTicker
        ? '\$${_cleanTopicName.toUpperCase()}'
        : topic.name;
    final String statsLine = topic.membersCount > 0
        ? '${uiCompactNumber(topic.membersCount)} ${topic.membersCount == 1 ? 'member' : 'members'} · $postCount ${postCount == 1 ? 'post' : 'posts'}'
        : '$postCount ${postCount == 1 ? 'discussion' : 'discussions'} · $traderCount ${traderCount == 1 ? 'trader' : 'traders'}';

    final bool isMobile = context.uiRes.isMobile;
    final EdgeInsets mediaPad = MediaQuery.paddingOf(context);
    final double topSafePad = isMobile
        ? mediaPad.top + context.sp(theme.spacing.xs)
        : 0.0;

    if (widget.repository.isLoading && widget.repository.forYouPosts.isEmpty) {
      return Material(
        color: Colors.transparent,
        child: Padding(
          padding: EdgeInsets.only(top: topSafePad),
          child: UiSkeleton.community(tab: 1),
        ),
      );
    }

    return Material(
      color: Colors.transparent,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kCommunityMaxWidth),
          child: Padding(
            key: const ValueKey<String>('community-hashtag-safe-body'),
            padding: EdgeInsets.only(top: topSafePad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
              // Threads-style Topic Hub Header (Screenshot 3)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  context.sp(theme.spacing.md),
                  context.sp(theme.spacing.sm),
                  context.sp(theme.spacing.md),
                  context.sp(theme.spacing.sm),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Container(
                      width: context.sz(42),
                      height: context.sz(42),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: colors.surfaceMuted,
                        borderRadius: context.radius(theme.radii.md),
                        border: Border.all(
                          color: colors.border.withValues(alpha: 0.7),
                          width: theme.borders.hairline,
                        ),
                      ),
                      child: Text(
                        _isTicker ? r'$' : topic.emoji,
                        style: TextStyle(
                          fontSize: context.fs(_isTicker ? 18 : 20),
                          fontWeight: FontWeight.w800,
                          color: colors.primary,
                        ),
                      ),
                    ),
                    SizedBox(width: context.sp(theme.spacing.sm)),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.uiText.heading.copyWith(
                              fontWeight: FontWeight.w800,
                              color: colors.foreground,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            statsLine,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.uiText.caption.copyWith(
                              color: colors.foregroundMuted,
                              fontSize: context.fs(12.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: context.sp(theme.spacing.sm)),
                    UiButton(
                      key: const ValueKey<String>('topic-hub-join-btn'),
                      label: isJoined ? 'Joined' : 'Join',
                      leadingIcon: isJoined ? Icons.check_rounded : null,
                      variant: isJoined ? UiVariant.outline : UiVariant.primary,
                      size: UiSize.sm,
                      rounded: true,
                      loading: _joining,
                      onPressed: _toggleJoin,
                    ),
                  ],
                ),
              ),

              // Unified pill tab bar (Top / Recent / Traders)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  context.sp(theme.spacing.md),
                  0,
                  context.sp(theme.spacing.md),
                  context.sp(theme.spacing.sm),
                ),
                child: CommunityPillTabBar(
                  tabs: _tabs,
                  selectedIndex: _tabController.index,
                  expandTabs: true,
                  onChanged: (int i) {
                    _tabController.index = i;
                    setState(() {});
                  },
                ),
              ),

              // Inline "Post about <Topic>..." composer bar (Screenshot 3)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  context.sp(theme.spacing.sm),
                  0,
                  context.sp(theme.spacing.sm),
                  context.sp(theme.spacing.xs),
                ),
                child: Semantics(
                  button: true,
                  label: 'Post about $displayTitle',
                  child: InkWell(
                    key: const ValueKey<String>('topic-hub-composer-trigger'),
                    borderRadius: context.radius(theme.radii.lg),
                    hoverColor: Colors.transparent,
                    splashColor: Colors.transparent,
                    highlightColor: Colors.transparent,
                    onTap: () => _openTopicComposer(topic),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 52),
                      padding: EdgeInsets.symmetric(
                        horizontal: context.sp(theme.spacing.md),
                        vertical: context.sp(theme.spacing.xs) + 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.transparent,
                        borderRadius: context.radius(theme.radii.lg),
                        border: Border.all(
                          color: colors.border.withValues(alpha: 0.72),
                          width: theme.borders.hairline,
                        ),
                      ),
                      child: Row(
                        children: <Widget>[
                          UiAvatar(
                            name:
                                (widget.currentUser ??
                                        widget.repository.currentAuthor)
                                    .displayName,
                            imageUrl:
                                (widget.currentUser ??
                                        widget.repository.currentAuthor)
                                    .avatarUrl,
                            size: UiSize.sm,
                          ),
                          SizedBox(width: context.sp(theme.spacing.sm)),
                          Expanded(
                            child: Text(
                              'Post about $displayTitle...',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.uiText.body.copyWith(
                                color: colors.foregroundMuted,
                              ),
                            ),
                          ),
                          UiButton(
                            label: 'Post',
                            variant: UiVariant.outline,
                            size: UiSize.xs,
                            rounded: true,
                            onPressed: () => _openTopicComposer(topic),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              if (_loadingRemote && _posts.isEmpty)
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: context.sp(theme.spacing.md),
                    vertical: context.sp(theme.spacing.xs),
                  ),
                  child: const LinearProgressIndicator(minHeight: 2),
                ),
              if (_remoteError != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    context.sp(theme.spacing.md),
                    0,
                    context.sp(theme.spacing.md),
                    context.sp(theme.spacing.xs),
                  ),
                  child: UiCallout(
                    message: _remoteError!,
                    intent: UiIntent.warning,
                    action: UiButton(
                      label: 'Retry',
                      size: UiSize.xs,
                      variant: UiVariant.outline,
                      onPressed: _fetchRemoteTagPosts,
                    ),
                  ),
                ),

              // Tab content — strip already-consumed top MediaQuery padding so
              // CommunityFeedList's framed shell doesn't insert a second top gap.
              Expanded(
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: isMobile,
                  child: IndexedStack(
                    index: _tabController.index,
                    children: <Widget>[
                      _buildPostsList(_postsForTab(0)),
                      _buildPostsList(_postsForTab(1)),
                      _buildDiscussionsTab(topic),
                      _buildTradersList(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }

  Widget _buildDiscussionsTab(CommunityTopic topic) {
    final user = widget.currentUser ?? widget.repository.currentAuthor;
    final repo = _effectiveDiscussionsRepo;
    return CommunityDiscussionsBoardView(
      discussionsRepo: repo,
      communityRepo: widget.repository,
      currentUser: user,
      topicSlug: topic.slug,
      topicName: topic.name,
      onOpenDiscussion: (disc) {
        if (widget.onOpenDiscussion != null) {
          widget.onOpenDiscussion!(disc);
        } else {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                appBar: AppBar(
                  title: Text('Discussion #${disc.discussionNumber}'),
                ),
                body: CommunityDiscussionDetailView(
                  discussionId: disc.id,
                  initialDiscussion: disc,
                  discussionsRepo: repo,
                  communityRepo: widget.repository,
                  currentUser: user,
                  onShareToFeed: widget.onShareDiscussionToFeed,
                  onAuthorTap: widget.onAuthorTap,
                  onTagTap: widget.onTagTap,
                ),
              ),
            ),
          );
        }
      },
      onShareDiscussionToFeed: (summary) {
        if (widget.onShareDiscussionToFeed != null) {
          widget.onShareDiscussionToFeed!(summary);
        } else {
          UiDialog.show<void>(
            context,
            maxWidth: 640,
            child: CommunityComposerCard(
              author: user,
              repository: widget.repository,
              initialSharedDiscussion: summary,
              onPostCreated: () => Navigator.of(context).pop(),
              onClose: () => Navigator.of(context).pop(),
            ),
          );
        }
      },
      onTagTap: widget.onTagTap,
    );
  }

  Widget _buildPostsList(List<CommunityPost> posts) {
    return CommunityFeedList(
      posts: posts,
      repository: widget.repository,
      currentUser: widget.currentUser ?? widget.repository.currentAuthor,
      onPostTap: (post) {
        if (widget.onPostTap != null) {
          widget.onPostTap!(post);
        } else {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => CommunityPostDetailView(
                post: post,
                repository: widget.repository,
                currentUser:
                    widget.currentUser ?? widget.repository.currentAuthor,
                onOpenRef: widget.onOpenRef,
                onTagTap: widget.onTagTap,
              ),
            ),
          );
        }
      },
      onAuthorTap: widget.onAuthorTap,
      onOpenRef: widget.onOpenRef,
      onTagTap: widget.onTagTap,
    );
  }

  Widget _buildTradersList() {
    final authors = _uniqueTraders;
    final String myId =
        (widget.currentUser ?? widget.repository.currentAuthor).id;
    if (authors.isEmpty) {
      return const UiEmptyState(
        icon: Icons.people_outline_rounded,
        title: 'No traders for this topic yet',
      );
    }
    final UiTheme theme = context.ui;
    final bool isMobile = context.uiRes.isMobile;
    final double hPad = isMobile ? 0.0 : context.sp(theme.spacing.sm);
    final double bottomInset =
        MediaQuery.paddingOf(context).bottom +
        context.sp(isMobile ? theme.spacing.md : theme.spacing.lg);
    final bool shrinkToContent = authors.length <= 6;

    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints constraints) {
        final double topPad = ctx.sp(theme.spacing.xs);
        final double maxFrameH = constraints.hasBoundedHeight
            ? (constraints.maxHeight - topPad).clamp(120.0, double.infinity)
            : double.infinity;
        final Widget list = ListView.separated(
          shrinkWrap: shrinkToContent,
          padding: EdgeInsets.only(bottom: bottomInset),
          physics: const AlwaysScrollableScrollPhysics(),
          itemCount: authors.length,
          separatorBuilder: (_, _) => const UiDivider(spacing: 0),
          itemBuilder: (itemCtx, idx) {
            final rawAuthor = authors[idx];
            final bool isSelf =
                rawAuthor.id.isNotEmpty && rawAuthor.id == myId;
            final bool liveFollowing = widget.repository.isFollowing(
              rawAuthor.id,
            );
            final CommunityAuthor author = rawAuthor.copyWith(
              isFollowing: liveFollowing,
            );
            return CommunityTraderCard(
              trader: author,
              borderless: true,
              onTap: () => widget.onAuthorTap?.call(author),
              onFollow: isSelf
                  ? null
                  : () => widget.repository.toggleFollow(author.id),
            );
          },
        );
        if (isMobile) {
          return list;
        }
        final Widget frame = CommunityScrollFramedContainer(
          bottomInsetWhenClosed: bottomInset,
          initiallyClosedBottom: shrinkToContent,
          child: list,
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(height: topPad),
            if (shrinkToContent)
              Flexible(
                fit: FlexFit.loose,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: hPad),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxFrameH),
                    child: frame,
                  ),
                ),
              )
            else
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: hPad),
                  child: frame,
                ),
              ),
          ],
        );
      },
    );
  }
}
