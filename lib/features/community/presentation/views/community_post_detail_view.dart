import 'package:alphajournal/core/utils/share_actions.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_composer_card.dart';
import 'dart:async' show unawaited;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../widgets/community_comment_composer.dart';
import 'package:alphajournal/features/market_data/presentation/market_sidebar.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart' hide CommunityPostCard;
import 'package:alphajournal/core/notifications/push_service.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_trade_setup_tile.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_edit_post_dialog.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_new_posts_pill.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_post_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_repost_dialog.dart';
import 'package:alphajournal/features/copilot/copilot.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_send_dm_dialog.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_share_sheet.dart';
import 'package:alphajournal/features/community/presentation/widgets/universal_comments_section.dart';
import 'package:alphajournal/features/journal/data/journal_repository.dart';

// ---------------------------------------------------------------------------
// CommunityPostDetailView
// ---------------------------------------------------------------------------

/// Detailed thread view with unified post card and responsive multi-device layouts.
///
/// Uses the canonical [CommunityPostCard] (with [CommunityPostCardVariant.boxed])
/// ensuring 100% design fidelity and consistency with feed post cards.
///
/// Layout Strategy:
/// - Desktop: 2-column architecture (left: canonical post card & LinkedIn comments thread;
///   right: sticky author analytics sidebar with win-rate stats, recent setups, and risk compliance).
/// - Tablet: Adaptive stacked layout with interactive author stat card.
/// - Mobile: Full-width feed-centric layout with sticky bottom quick reply bar.
class CommunityPostDetailView extends StatefulWidget {
  const CommunityPostDetailView({
    super.key,
    required this.post,
    required this.repository,
    required this.currentUser,
    this.onAuthorTap,
    this.onStartDirectMessage,
    this.onBack,
    this.showHeader = true,
    this.forceSingleColumn = false,
    this.onOpenRef,
    this.onTagTap,
    this.onPostTap,
  });

  final CommunityPost post;
  final CommunityRepository repository;
  final CommunityAuthor currentUser;
  final ValueChanged<CommunityAuthor>? onAuthorTap;
  final ValueChanged<AppTrader>? onStartDirectMessage;
  final VoidCallback? onBack;
  final bool showHeader;
  final bool forceSingleColumn;
  final ValueChanged<AppLinkRef>? onOpenRef;
  final ValueChanged<String>? onTagTap;
  final ValueChanged<CommunityPost>? onPostTap;

  @override
  State<CommunityPostDetailView> createState() =>
      _CommunityPostDetailViewState();
}

class _CommunityPostDetailViewState extends State<CommunityPostDetailView> {
  final FocusNode _mobileReplyFocusNode = FocusNode();
  final ScrollController _rightSidebarController = ScrollController();
  bool? _authorFollowingOverride;
  late CommunityPost _currentPost = widget.post;
  late bool _postUnavailable = widget.repository.isPostUnavailable(
    widget.post.id,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.repository.recordDetailExpand(widget.post.id);
      widget.repository.recordView(widget.post.id);
      unawaited(widget.repository.ensureCommentsLoaded(widget.post.id));
      widget.repository.watchPostComments(widget.post.id);
    });
    widget.repository.addListener(_onDataChanged);
  }

  @override
  void didUpdateWidget(covariant CommunityPostDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.id != widget.post.id) {
      oldWidget.repository.unwatchPostComments(oldWidget.post.id);
      _currentPost = widget.post;
      _postUnavailable = widget.repository.isPostUnavailable(widget.post.id);
      unawaited(widget.repository.ensureCommentsLoaded(widget.post.id));
      widget.repository.watchPostComments(widget.post.id);
    }
  }

  @override
  void dispose() {
    widget.repository.unwatchPostComments(widget.post.id);
    _mobileReplyFocusNode.dispose();
    _rightSidebarController.dispose();
    widget.repository.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (!mounted) return;
    if (widget.repository.isPostUnavailable(widget.post.id)) {
      setState(() => _postUnavailable = true);
      return;
    }
    if (_postUnavailable) {
      setState(() => _postUnavailable = false);
    }
    final updated = widget.repository.loadPostById(widget.post.id);
    setState(() => _currentPost = updated ?? widget.post);
  }

  void _handleLike() {
    widget.repository.toggleLike(widget.post.id);
  }

  void _handleRepost() {
    CommunityRepostDialog.show(
      context,
      post: _currentPost,
      onRepost: () {
        widget.repository.toggleRepost(widget.post.id);
      },
      onQuote: () => _quotePost(_currentPost),
    );
  }

  void _quotePost(CommunityPost post) {
    UiDialog.show<void>(
      context,
      maxWidth: 680,
      child: Builder(
        builder: (dialogContext) => SingleChildScrollView(
          child: CommunityComposerCard(
            author: widget.currentUser,
            repository: widget.repository,
            quotedPost: post,
            onPostCreated: () => Navigator.of(dialogContext).pop(),
            onClose: () => Navigator.of(dialogContext).pop(),
          ),
        ),
      ),
    );
  }

  void _handleBookmark() {
    widget.repository.toggleBookmark(widget.post.id);
    final bool isBookmarked = !_currentPost.bookmarked;
    UiToast.show(
      context,
      title: isBookmarked ? 'Bookmark Added' : 'Bookmark Removed',
      message: isBookmarked
          ? 'Post saved to your bookmarks library.'
          : 'Removed from bookmarks.',
      intent: isBookmarked ? UiIntent.primary : UiIntent.neutral,
    );
  }

  void _handleShare() {
    CommunityShareSheet.show(
      context,
      post: _currentPost,
      repository: widget.repository,
      onQuote: _quotePost,
    );
  }

  Future<void> _togglePostVisibility(bool next) async {
    if (next) {
      final bool ok = await UiDialog.confirm(
        context,
        title: 'Make this post public?',
        description:
            'This post will become visible to all community members and appear in the explore feed.',
        confirmLabel: 'Make Public',
      );
      if (!ok || !mounted) return;
    }
    try {
      await widget.repository.setPostVisibility(_currentPost.id, next);
    } catch (error) {
      if (mounted) {
        UiToast.error(
          context,
          title: 'Visibility was not changed',
          message: '$error',
        );
      }
      return;
    }
    if (mounted) {
      UiToast.show(
        context,
        title: next ? 'Post Published' : 'Post Made Private',
        message: next
            ? 'Your post is now visible to the trading community.'
            : 'Your post is now private to your profile.',
        intent: next ? UiIntent.success : UiIntent.warning,
      );
    }
  }

  Future<void> _copySetupToJournal(CommunityTradeSetup setup) async {
    final double? entry = double.tryParse(setup.entry);
    if (entry == null) {
      UiToast.error(
        context,
        title: 'Setup cannot be copied',
        message: 'The shared entry price is invalid.',
      );
      return;
    }
    await JournalRepositoryScope.repository.create(
      AppTrade(
        id: 'trade_community_${DateTime.now().millisecondsSinceEpoch}',
        ticker: setup.ticker,
        side: setup.side.toLowerCase() == 'short'
            ? AppSide.short
            : AppSide.long,
        openedAt: DateTime.now(),
        entry: entry,
        exit: null,
        stopLoss: double.tryParse(setup.stopLoss ?? ''),
        target: double.tryParse(setup.target ?? ''),
        size: 0,
        title: 'Community setup: ${setup.ticker}',
        content:
            'Copied from @${_currentPost.author.handle}\n\n${_currentPost.body}',
        strategy: 'Community setup',
      ),
    );
    if (!mounted) return;
    UiToast.success(
      context,
      title: 'Copied to Journal',
      message:
          'Trade setup for ${setup.ticker} is ready to review in your journal.',
    );
  }

  bool get _canCurrentUserReply => _currentPost.canUserReply(
    userId: widget.currentUser.id,
    userHandle: widget.currentUser.cleanHandle,
    isFollowedByAuthor: widget.repository.followerAuthorIds.contains(
      _currentPost.author.id,
    ),
  );

  bool get _isAuthor {
    final current = widget.currentUser;
    final author = _currentPost.author;
    final authorId = author.id.trim();
    final currentId = current.id.trim();
    if (authorId.isNotEmpty && authorId == currentId) {
      return true;
    }
    final cleanCurrent = current.handle
        .toLowerCase()
        .replaceFirst('@', '')
        .trim();
    final cleanAuthor = author.handle
        .toLowerCase()
        .replaceFirst('@', '')
        .trim();
    return cleanCurrent.isNotEmpty && cleanCurrent == cleanAuthor;
  }

  Future<void> _handleEditPost() async {
    await CommunityEditPostDialog.show(
      context,
      post: _currentPost,
      repository: widget.repository,
    );
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_postUnavailable) {
      return Center(
        child: UiEmptyState(
          icon: Icons.article_outlined,
          title: 'Post unavailable',
          message: 'This post was deleted or is no longer available.',
          action: UiButton(
            label: 'Back to Community',
            onPressed:
                widget.onBack ?? () => Navigator.of(context).maybePop(),
          ),
        ),
      );
    }
    final UiTheme theme = context.ui;
    final author = _currentPost.author;
    final comments = widget.repository.commentsForPost(widget.post.id);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double availableWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : context.uiRes.width;
        // Right sidebar (340) + main thread (700) fits cleanly at >= 1080px,
        // while compact mobile chrome applies below 680px.
        final bool isDesktop =
            !widget.forceSingleColumn && availableWidth >= 1080;
        final bool isMobile = widget.forceSingleColumn || availableWidth < 680;

        return Scaffold(
          backgroundColor: widget.showHeader
              ? theme.colors.background
              : Colors.transparent,
          body: isDesktop
              ? SafeArea(
                  bottom: false,
                  child: _buildDesktopLayout(theme, author, comments),
                )
              : _buildStandardLayout(theme, isMobile, author, comments),
        );
      },
    );
  }

  /// Floating pill header with frosted glass, hairline border, soft glow,
  /// back button, ticker pill, and thread action buttons.
  Widget _buildFloatingHeader(
    BuildContext context,
    UiTheme theme, {
    required bool isMobile,
  }) {
    final post = _currentPost;
    final ticker =
        post.tradeSetup?.ticker ??
        (post.tickers.isNotEmpty ? post.tickers.first : null);

    final bool isDark = theme.brightness == Brightness.dark;
    final BorderRadius pillRadius = context.radius(theme.radii.pill);

    return RepaintBoundary(
      child: Container(
        height: context.sz(44),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: theme.colors.surface.withValues(alpha: isDark ? 0.94 : 0.96),
          borderRadius: pillRadius,
          border: Border.all(
            color: theme.colors.border.withValues(alpha: 0.72),
            width: theme.borders.hairline,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.08),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
              children: <Widget>[
                UiIconButton(
                  icon: Icons.arrow_back_rounded,
                  size: UiSize.xs,
                  tooltip: 'Back to Feed',
                  onPressed:
                      widget.onBack ?? () => Navigator.of(context).maybePop(),
                ),
                Container(
                  height: context.sz(18),
                  width: theme.borders.hairline,
                  color: theme.colors.border.withValues(alpha: 0.6),
                  margin: const EdgeInsets.symmetric(horizontal: 6),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          'Post Thread',
                          style: context.uiText.bodyStrong.copyWith(
                            fontWeight: FontWeight.w700,
                            fontSize: context.fs(isMobile ? 13 : 14),
                            color: theme.colors.foreground,
                          ),
                        ),
                        if (ticker != null) ...[
                          SizedBox(width: context.sp(theme.spacing.xs)),
                          UiBadge(
                            label: ticker,
                            intent: UiIntent.primary,
                            variant: UiBadgeVariant.solid,
                            size: UiSize.xs,
                          ),
                        ],
                        if (post.tradeSetup?.side != null) ...[
                          SizedBox(width: context.sp(theme.spacing.xxs)),
                          UiBadge(
                            label: post.tradeSetup!.side,
                            intent: post.tradeSetup!.isBullish
                                ? UiIntent.success
                                : UiIntent.danger,
                            variant: UiBadgeVariant.soft,
                            size: UiSize.xs,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                SizedBox(width: context.sp(theme.spacing.xs)),
                if (!isMobile)
                  UiIconButton(
                    icon: Icons.link_rounded,
                    size: UiSize.xs,
                    tooltip: 'Copy Thread Link',
                    onPressed: () async {
                      if (await ShareActions.copy(
                        context,
                        CommunityShareSheet.postUrl(post),
                      )) {
                        widget.repository.recordShare(post.id);
                      }
                    },
                  ),
                if (_isAuthor)
                  UiIconButton(
                    key: const ValueKey<String>(
                      'community-post-detail-edit-button',
                    ),
                    icon: Icons.edit_outlined,
                    size: UiSize.xs,
                    tooltip: 'Edit post',
                    onPressed: _handleEditPost,
                  ),
                UiIconButton(
                  icon: Icons.auto_awesome_rounded,
                  size: UiSize.xs,
                  tooltip: 'Analyze with AI Copilot',
                  intent: UiIntent.primary,
                  onPressed: () {
                    final String prompt =
                        'Analyze community post by @${post.author.handle}:\n\n'
                        '"${post.body}"\n\n'
                        'Provide sentiment breakdown, technical setup validity, and potential counter-thesis risks.';

                    CopilotSheet.show(
                      context,
                      repository: CopilotScope.repository,
                      initialPrompt: prompt,
                      contextTitle: 'Post by @${post.author.handle}',
                      contextSubtitle: post.body.length > 50
                          ? '${post.body.substring(0, 50)}...'
                          : post.body,
                      contextIcon: Icons.public_rounded,
                      contextRef: AppLinkRef(
                        id: post.id,
                        kind: AppLinkKind.communityPost,
                        title: 'Post by @${post.author.handle}',
                        subtitle: post.body,
                      ),
                    );
                  },
                ),
                UiIconButton(
                  icon: Icons.ios_share_rounded,
                  size: UiSize.xs,
                  tooltip: 'Share Thread',
                  onPressed: _handleShare,
                ),
              ],
            ),
      ),
    );
  }

  Widget _buildDesktopHeader(BuildContext context, UiTheme theme) {
    final post = _currentPost;
    final ticker =
        post.tradeSetup?.ticker ??
        (post.tickers.isNotEmpty ? post.tickers.first : null);

    return Container(
      height: context.sz(40),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: <Widget>[
          UiIconButton(
            icon: Icons.arrow_back_rounded,
            size: UiSize.xs,
            tooltip: 'Back to Feed',
            onPressed: widget.onBack ?? () => Navigator.of(context).maybePop(),
          ),
          Container(
            height: context.sz(18),
            width: theme.borders.hairline,
            color: theme.colors.border.withValues(alpha: 0.6),
            margin: const EdgeInsets.symmetric(horizontal: 6),
          ),
          if (ticker != null) ...[
            UiBadge(
              label: ticker,
              intent: UiIntent.primary,
              variant: UiBadgeVariant.solid,
              size: UiSize.xs,
            ),
            SizedBox(width: context.sp(theme.spacing.xs)),
          ],
          if (post.tradeSetup?.side != null) ...[
            UiBadge(
              label: post.tradeSetup!.side,
              intent: post.tradeSetup!.isBullish
                  ? UiIntent.success
                  : UiIntent.danger,
              variant: UiBadgeVariant.soft,
              size: UiSize.xs,
            ),
            SizedBox(width: context.sp(theme.spacing.xs)),
          ],
          const Spacer(),
          UiIconButton(
            icon: Icons.link_rounded,
            size: UiSize.xs,
            tooltip: 'Copy Thread Link',
            onPressed: () {
              final url =
                  'https://community.alphajournal.in/post/${_currentPost.id}';
              Clipboard.setData(ClipboardData(text: url));
              UiToast.show(
                context,
                title: 'Link Copied',
                message: 'Thread URL copied to clipboard.',
                intent: UiIntent.success,
              );
            },
          ),
          if (_isAuthor)
            UiIconButton(
              key: const ValueKey<String>('community-post-detail-edit-button'),
              icon: Icons.edit_outlined,
              size: UiSize.xs,
              tooltip: 'Edit post',
              onPressed: _handleEditPost,
            ),
          UiIconButton(
            icon: Icons.auto_awesome_rounded,
            size: UiSize.xs,
            tooltip: 'Analyze with AI Copilot',
            intent: UiIntent.primary,
            onPressed: () {
              final String prompt =
                  'Analyze community post by @${post.author.handle}:\n\n'
                  '"${post.body}"\n\n'
                  'Provide sentiment breakdown, technical setup validity, and potential counter-thesis risks.';

              CopilotSheet.show(
                context,
                repository: CopilotScope.repository,
                initialPrompt: prompt,
                contextTitle: 'Post by @${post.author.handle}',
                contextSubtitle: post.body.length > 50
                    ? '${post.body.substring(0, 50)}...'
                    : post.body,
                contextIcon: Icons.public_rounded,
                contextRef: AppLinkRef(
                  id: post.id,
                  kind: AppLinkKind.communityPost,
                  title: 'Post by @${post.author.handle}',
                  subtitle: post.body,
                ),
              );
            },
          ),
          UiIconButton(
            icon: Icons.ios_share_rounded,
            size: UiSize.xs,
            tooltip: 'Share Thread',
            onPressed: _handleShare,
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Desktop 2-Column Responsive Layout: Left Main Column, Right Sticky Sidebar
  // ---------------------------------------------------------------------------

  Widget _buildDesktopLayout(
    UiTheme theme,
    CommunityAuthor author,
    List<CommunityComment> comments,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // Panel 1: Main Post Thread & Comments Panel (Expanded to span all space up to the right sidebar)
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                right: BorderSide(
                  color: theme.colors.border.withValues(alpha: 0.6),
                  width: theme.borders.hairline,
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (widget.showHeader)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      context.sp(theme.spacing.md),
                      context.sp(theme.spacing.xs),
                      context.sp(theme.spacing.md),
                      0,
                    ),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: context.sz(700)),
                        child: _buildDesktopHeader(context, theme),
                      ),
                    ),
                  ),
                // Thread content (post card & comments centered at maxWidth: 700px)
                Expanded(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: context.sz(700)),
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(
                          context.sp(theme.spacing.md),
                          context.sp(theme.spacing.md),
                          context.sp(theme.spacing.md),
                          context.sp(theme.spacing.xl),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Container(
                              decoration: BoxDecoration(
                                color: theme.colors.surface,
                                borderRadius: BorderRadius.circular(
                                  context.sz(20),
                                ),
                                border: Border.all(
                                  color: theme.colors.border,
                                  width: theme.borders.hairline,
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(
                                  context.sz(20),
                                ),
                                child: CommunityPostCard(
                                  inlineComments: false,
                                  expandBody: true,
                                  selectableBody: true,
                                  key: ValueKey<String>(
                                    'detail_${_currentPost.id}',
                                  ),
                                  post: _currentPost,
                                  variant: CommunityPostCardVariant.feed,
                                  showTradeSetup: false,
                                  repository: widget.repository,
                                  currentUser: widget.currentUser,
                                  onLike: _handleLike,
                                  onRepost: () => widget.repository
                                      .toggleRepost(widget.post.id),
                                  onQuote: _quotePost,
                                  onBookmark: _handleBookmark,
                                  onShare: _handleShare,
                                  onCopySetup: _currentPost.tradeSetup == null
                                      ? null
                                      : () => _copySetupToJournal(
                                          _currentPost.tradeSetup!,
                                        ),
                                  onAuthorTap: widget.onAuthorTap,
                                  onOpenRef: widget.onOpenRef,
                                  onTagTap: widget.onTagTap,
                                  onVotePoll: (idx) => widget.repository
                                      .votePoll(widget.post.id, idx),
                                ),
                              ),
                            ),
                            SizedBox(height: context.sp(theme.spacing.lg)),
                            if (widget.repository.pendingNewRepliesCount(
                                      widget.post.id,
                                    ) >
                                    0 ||
                                widget.repository.isLoadingNewReplies(
                                  widget.post.id,
                                )) ...<Widget>[
                              Padding(
                                padding: EdgeInsets.only(
                                  bottom: context.sp(theme.spacing.sm),
                                ),
                                child: CommunityNewPostsPill(
                                  count: widget.repository
                                      .pendingNewRepliesCount(widget.post.id),
                                  isLoading: widget.repository
                                      .isLoadingNewReplies(widget.post.id),
                                  singularLabel: 'reply',
                                  pluralLabel: 'replies',
                                  loadingLabel: 'Loading new replies...',
                                  icon: Icons.forum_outlined,
                                  onTap: () => unawaited(
                                    widget.repository.loadPendingNewReplies(
                                      widget.post.id,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                            UniversalCommentsSection(
                              targetId: widget.post.id,
                              targetType: 'post',
                              repository: widget.repository,
                              postAuthorId: _currentPost.author.id,
                              replyAudience: _currentPost.replyAudience,
                              canReply: _canCurrentUserReply,
                              comments: comments,
                              isLoading: widget.repository.isLoadingComments(
                                widget.post.id,
                                expectedCount: _currentPost.comments,
                              ),
                              expectedCount: _currentPost.comments,
                              currentUser: widget.currentUser,
                              isPublic: _currentPost.isPublic,
                              canToggleVisibility:
                                  _currentPost.author.id ==
                                  widget.currentUser.id,
                              onToggleVisibility: _togglePostVisibility,
                              onAuthorTap: widget.onAuthorTap,
                              onTagTap: widget.onTagTap,

                              onAddComment:
                                  (text, {parentCommentId, sentiment}) async {
                                    await widget.repository.addComment(
                                      widget.post.id,
                                      text,
                                      author: widget.currentUser,
                                      parentId: parentCommentId,
                                      sentiment: sentiment,
                                    );
                                  },
                              onLikeComment: (commentId, {reaction}) {
                                widget.repository.likeComment(
                                  widget.post.id,
                                  commentId,
                                  reaction: reaction,
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Panel 2: Right Companion Sidebar (docked firmly to the right side of the screen at width 340)
        SizedBox(
          width: context.sz(340),
          child: Scrollbar(
            controller: _rightSidebarController,
            child: SingleChildScrollView(
              controller: _rightSidebarController,
              padding: EdgeInsets.all(context.sp(theme.spacing.md)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (!_isAuthor) ...[
                    _buildAuthorProfileCard(theme, author),
                    SizedBox(height: context.sp(theme.spacing.md)),
                  ],
                  if (_currentPost.tradeSetup != null) ...[
                    UiGap.v(theme.spacing.md),
                    UiCard(
                      title: 'Setup Blueprint',
                      padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
                      child: CommunityTradeSetupTile(
                        setup: _currentPost.tradeSetup!,
                        onLogToJournal: () =>
                            _copySetupToJournal(_currentPost.tradeSetup!),
                      ),
                    ),
                  ],
                  SizedBox(height: context.sp(theme.spacing.md)),
                  _buildThreadActivityCard(theme, comments),
                  SizedBox(height: context.sp(theme.spacing.md)),
                  _buildAuthorRecentSetupsCard(theme, author),
                  SizedBox(height: context.sp(theme.spacing.md)),
                  _buildRiskComplianceCard(theme),
                  UiGap.v(theme.spacing.md),
                  const MarketSidebar(),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Tablet / Mobile Standard Layout with Floating Header
  // ---------------------------------------------------------------------------

  Widget _buildStandardLayout(
    UiTheme theme,
    bool isMobile,
    CommunityAuthor author,
    List<CommunityComment> comments,
  ) {
    final EdgeInsets mediaPadding = MediaQuery.paddingOf(context);
    final double safeTop = mediaPadding.top;
    final double safeLeft = mediaPadding.left;
    final double safeRight = mediaPadding.right;
    final double safeBottom = mediaPadding.bottom;
    final double hPad = context.sp(
      isMobile ? theme.spacing.sm : theme.spacing.md,
    );
    final double clearance = widget.showHeader
        ? (context.sz(44) +
              context.sp(theme.spacing.sm) +
              context.sp(theme.spacing.xs))
        : context.sp(theme.spacing.xs);
    final bool useDock = context.uiRes.usesDockShell;
    final AppQuietDockScaffold? dockAncestor = useDock
        ? context.findAncestorWidgetOfExactType<AppQuietDockScaffold>()
        : null;
    final bool hasVisibleDockShell =
        dockAncestor != null && dockAncestor.theme.height > 0;
    final bool keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    final double dockHeight = hasVisibleDockShell
        ? dockAncestor.theme.height
        : 0.0;
    final double dockMargin = hasVisibleDockShell
        ? dockAncestor.theme.margin
        : 0.0;
    final double replyGap = context.sp(theme.spacing.sm);
    final double scrollBottomPadding = useDock
        ? safeBottom +
              (hasVisibleDockShell ? dockMargin + dockHeight + replyGap : 0.0) +
              context.sz(96)
        : context.sp(theme.spacing.lg);

    return Stack(
      children: <Widget>[
        SingleChildScrollView(
          key: const ValueKey<String>('community-post-detail-scroll'),
          padding: EdgeInsets.fromLTRB(
            safeLeft + hPad,
            safeTop + clearance,
            safeRight + hPad,
            scrollBottomPadding,
          ),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: context.sz(700)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (isMobile) ...<Widget>[
                    CommunityPostCard(
                      inlineComments: false,
                      expandBody: true,
                      selectableBody: true,
                      key: ValueKey<String>('detail_${_currentPost.id}'),
                      post: _currentPost,
                      variant: CommunityPostCardVariant.feed,
                      repository: widget.repository,
                      currentUser: widget.currentUser,
                      onReply: () => _mobileReplyFocusNode.requestFocus(),
                      onLike: _handleLike,
                      onRepost: () =>
                          widget.repository.toggleRepost(widget.post.id),
                      onQuote: _quotePost,
                      onBookmark: _handleBookmark,
                      onShare: _handleShare,
                      onCopySetup: _currentPost.tradeSetup == null
                          ? null
                          : () => _copySetupToJournal(_currentPost.tradeSetup!),
                      onAuthorTap: widget.onAuthorTap,
                      onOpenRef: widget.onOpenRef,
                      onTagTap: widget.onTagTap,
                      onVotePoll: (idx) =>
                          widget.repository.votePoll(widget.post.id, idx),
                    ),
                    const UiDivider(spacing: 0),
                  ] else
                    Container(
                      decoration: BoxDecoration(
                        color: theme.colors.surface,
                        borderRadius: BorderRadius.circular(context.sz(20)),
                        border: Border.all(
                          color: theme.colors.border,
                          width: theme.borders.hairline,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(context.sz(20)),
                        child: CommunityPostCard(
                          inlineComments: false,
                          expandBody: true,
                          selectableBody: true,
                          key: ValueKey<String>('detail_${_currentPost.id}'),
                          post: _currentPost,
                          variant: CommunityPostCardVariant.feed,
                          repository: widget.repository,
                          currentUser: widget.currentUser,
                          onLike: _handleLike,
                          onRepost: () =>
                              widget.repository.toggleRepost(widget.post.id),
                          onQuote: _quotePost,
                          onBookmark: _handleBookmark,
                          onShare: _handleShare,
                          onCopySetup: _currentPost.tradeSetup == null
                              ? null
                              : () => _copySetupToJournal(
                                  _currentPost.tradeSetup!,
                                ),
                          onAuthorTap: widget.onAuthorTap,
                          onOpenRef: widget.onOpenRef,
                          onTagTap: widget.onTagTap,
                          onVotePoll: (idx) =>
                              widget.repository.votePoll(widget.post.id, idx),
                        ),
                      ),
                    ),
                  if (!_isAuthor) ...[
                    SizedBox(height: context.sp(theme.spacing.md)),
                    _buildAuthorProfileCard(theme, author),
                  ],
                  SizedBox(height: context.sp(theme.spacing.md)),
                  if (widget.repository.pendingNewRepliesCount(
                            widget.post.id,
                          ) >
                          0 ||
                      widget.repository.isLoadingNewReplies(
                        widget.post.id,
                      )) ...<Widget>[
                    Padding(
                      padding: EdgeInsets.only(
                        bottom: context.sp(theme.spacing.sm),
                      ),
                      child: CommunityNewPostsPill(
                        count: widget.repository.pendingNewRepliesCount(
                          widget.post.id,
                        ),
                        isLoading: widget.repository.isLoadingNewReplies(
                          widget.post.id,
                        ),
                        singularLabel: 'reply',
                        pluralLabel: 'replies',
                        loadingLabel: 'Loading new replies...',
                        icon: Icons.forum_outlined,
                        onTap: () => unawaited(
                          widget.repository.loadPendingNewReplies(
                            widget.post.id,
                          ),
                        ),
                      ),
                    ),
                  ],
                  UniversalCommentsSection(
                    showPrimaryComposer: !isMobile,
                    targetId: widget.post.id,
                    targetType: 'post',
                    repository: widget.repository,
                    postAuthorId: _currentPost.author.id,
                    replyAudience: _currentPost.replyAudience,
                    canReply: _canCurrentUserReply,
                    comments: comments,
                    isLoading: widget.repository.isLoadingComments(
                      widget.post.id,
                      expectedCount: _currentPost.comments,
                    ),
                    expectedCount: _currentPost.comments,
                    currentUser: widget.currentUser,
                    isPublic: _currentPost.isPublic,
                    canToggleVisibility:
                        _currentPost.author.id == widget.currentUser.id,
                    onToggleVisibility: _togglePostVisibility,
                    onAuthorTap: widget.onAuthorTap,
                    onTagTap: widget.onTagTap,

                    onAddComment: (text, {parentCommentId, sentiment}) async {
                      await widget.repository.addComment(
                        widget.post.id,
                        text,
                        author: widget.currentUser,
                        parentId: parentCommentId,
                        sentiment: sentiment,
                      );
                    },
                    onLikeComment: (commentId, {reaction}) {
                      widget.repository.likeComment(
                        widget.post.id,
                        commentId,
                        reaction: reaction,
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),

        // Standalone views own a header; the app shell supplies it when embedded.
        if (widget.showHeader)
          Positioned(
            top: safeTop + context.sp(theme.spacing.xs),
            left: safeLeft + hPad,
            right: safeRight + hPad,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: context.sz(700)),
                child: _buildFloatingHeader(context, theme, isMobile: isMobile),
              ),
            ),
          ),

        // Mobile floating frosted-glass reply bar that rides above the dock when
        // revealed and glides down to the bottom edge when the dock hides.
        if (isMobile)
          ValueListenableBuilder<bool>(
            valueListenable: AppDockVisibility.hidden,
            builder: (BuildContext context, bool dockHidden, Widget? child) {
              final bool dockRevealed =
                  hasVisibleDockShell && !dockHidden && !keyboardVisible;
              final double bottomInset = dockRevealed
                  ? (safeBottom + dockMargin + dockHeight + replyGap)
                  : ((keyboardVisible ||
                            (dockAncestor != null && !hasVisibleDockShell))
                        ? replyGap
                        : (safeBottom + replyGap));
              final bool reducedMotion = MediaQuery.disableAnimationsOf(
                context,
              );
              return AnimatedPositioned(
                key: const ValueKey<String>(
                  'community-mobile-floating-reply-bar-pos',
                ),
                duration: reducedMotion
                    ? Duration.zero
                    : Duration(milliseconds: dockHidden ? 220 : 260),
                curve: dockHidden ? Curves.easeInCubic : Curves.easeOutCubic,
                left: safeLeft + context.sp(theme.spacing.sm),
                right: safeRight + context.sp(theme.spacing.sm),
                bottom: bottomInset,
                child: child!,
              );
            },
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: context.sz(700)),
                child: _buildMobileFloatingReplyBar(theme),
              ),
            ),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Desktop Sidebar Companion Cards
  // ---------------------------------------------------------------------------

  Widget _buildAuthorProfileCard(UiTheme theme, CommunityAuthor postAuthor) {
    final author = widget.repository.authorById(postAuthor.id) ?? postAuthor;
    final bool isCurrentUser = _isAuthor;
    final bool isFollowing = _authorFollowingOverride ?? author.isFollowing;
    final int followers =
        author.followers +
        (isFollowing == author.isFollowing ? 0 : (isFollowing ? 1 : -1));
    return UiCard(
      semanticLabel: 'Post author ${author.displayName}',
      padding: EdgeInsets.all(context.sp(theme.spacing.md)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _sidebarStat(
                  theme,
                  label: 'Win Rate',
                  value: author.winRate == null
                      ? '—'
                      : '${author.winRate!.toStringAsFixed(1)}%',
                  intent: UiIntent.success,
                ),
              ),
              UiGap.h(theme.spacing.sm),
              Expanded(
                child: _sidebarStat(
                  theme,
                  label: 'Followers',
                  value: uiCompactNumber(followers < 0 ? 0 : followers),
                ),
              ),
            ],
          ),
          if (!isCurrentUser) ...[
            UiGap.v(theme.spacing.md),
            LayoutBuilder(
              builder: (context, constraints) {
                final bool stackActions =
                    constraints.maxWidth < context.sz(280) ||
                    MediaQuery.textScalerOf(context).scale(1) > 1.3;
                final follow = ListenableBuilder(
                  listenable: widget.repository,
                  builder: (btnCtx, _) {
                    final pref = widget.repository.traderNotifyPreferenceFor(
                      author.id,
                      displayName: author.displayName,
                      handle: author.cleanHandle,
                      avatarUrl: author.avatarUrl,
                    );
                    Future<void> handleToggleFollow() async {
                      await widget.repository.toggleFollow(author.id);
                      if (!mounted) return;
                      setState(() => _authorFollowingOverride = !isFollowing);
                    }

                    return AppFollowBellSplitButton(
                      isFollowing: isFollowing,
                      handleLabel: author.displayHandle,
                      size: UiSize.sm,
                      expand: true,
                      iconOnlyOnMobile: false,
                      intent: UiIntent.primary,
                      preference: pref,
                      onFollowTap: handleToggleFollow,
                      onNotifyTap: () async {
                        final loaded = await widget.repository
                            .loadTraderNotifyPreference(
                              author.id,
                              displayName: author.displayName,
                              handle: author.cleanHandle,
                              avatarUrl: author.avatarUrl,
                            );
                        if (!btnCtx.mounted) return;
                        await AppTraderNotifySheet.show(
                          btnCtx,
                          initial: loaded,
                          pushDisabledHint:
                              PushService.instance.isConfigured &&
                              PushService.instance.status != 'subscribed',
                          onEnablePush: PushService.instance.enable,
                          onSave: widget.repository.setTraderNotifyPreference,
                          onUnfollow: handleToggleFollow,
                        );
                      },
                    );
                  },
                );
                final message = UiButton(
                  label: 'Message',
                  variant: UiVariant.outline,
                  size: UiSize.sm,
                  expand: true,
                  leadingIcon: Icons.mail_outline_rounded,
                  onPressed: () {
                    if (widget.onStartDirectMessage case final open?) {
                      open(
                        AppTrader(
                          id: author.id,
                          handle: author.handle,
                          displayName: author.displayName,
                          avatarUrl: author.avatarUrl,
                        ),
                      );
                      return;
                    }
                    CommunitySendDmDialog.show(
                      context,
                      repository: widget.repository,
                      initialRecipient: author,
                    );
                  },
                );
                if (stackActions) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [follow, UiGap.v(theme.spacing.xs), message],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: follow),
                    UiGap.h(theme.spacing.xs),
                    Expanded(child: message),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildThreadActivityCard(
    UiTheme theme,
    List<CommunityComment> comments,
  ) {
    final Set<String> seenTickers = <String>{};
    final List<String> distinctTickers = <String>[];
    for (final raw in _currentPost.tickers) {
      final String clean = raw.trim().replaceFirst(RegExp(r'^\$+'), '');
      if (clean.isEmpty) continue;
      final String key = clean
          .replaceAll(RegExp(r'[^a-zA-Z0-9]'), '')
          .toLowerCase();
      if (seenTickers.add(key)) {
        distinctTickers.add(clean);
      }
    }

    final Set<String> tickerKeys = distinctTickers
        .map((t) => t.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toLowerCase())
        .toSet();
    final Set<String> seenTags = <String>{};
    final List<String> distinctTags = <String>[];
    for (final raw in _currentPost.tags) {
      final String clean = raw.trim().replaceFirst(RegExp(r'^[#\$]+'), '');
      if (clean.isEmpty) continue;
      final String key = clean
          .replaceAll(RegExp(r'[^a-zA-Z0-9]'), '')
          .toLowerCase();
      if (tickerKeys.contains(key)) continue;
      if (seenTags.add(key)) {
        distinctTags.add(clean);
      }
    }

    return UiCard(
      variant: UiCardVariant.surface,
      padding: EdgeInsets.all(context.sp(theme.spacing.md)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(
                Icons.forum_outlined,
                size: context.sz(16),
                color: theme.colors.primary,
              ),
              SizedBox(width: context.sp(theme.spacing.xs)),
              Text(
                'Thread Activity',
                style: context.uiText.label.copyWith(
                  fontWeight: FontWeight.w700,
                  fontSize: context.fs(13),
                ),
              ),
            ],
          ),
          SizedBox(height: context.sp(theme.spacing.sm)),
          Row(
            children: <Widget>[
              Expanded(
                child: _sidebarStat(
                  theme,
                  label: 'Replies',
                  value: '${comments.length}',
                ),
              ),
              Expanded(
                child: _sidebarStat(
                  theme,
                  label: 'Likes',
                  value: uiCompactNumber(_currentPost.likes),
                ),
              ),
              Expanded(
                child: _sidebarStat(
                  theme,
                  label: 'Reposts',
                  value: uiCompactNumber(_currentPost.reposts),
                ),
              ),
              Expanded(
                child: _sidebarStat(
                  theme,
                  label: 'Views',
                  value: uiCompactNumber(_currentPost.views),
                ),
              ),
            ],
          ),
          SizedBox(height: context.sp(theme.spacing.sm)),
          const UiDivider(),
          SizedBox(height: context.sp(theme.spacing.xs)),
          // Interactive Action Controls for Desktop Companion Sidebar
          Row(
            children: <Widget>[
              Expanded(
                child: UiButton(
                  label: _currentPost.liked ? 'Liked' : 'Like',
                  icon: _currentPost.liked
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  variant: _currentPost.liked
                      ? UiVariant.soft
                      : UiVariant.outline,
                  intent: _currentPost.liked
                      ? UiIntent.danger
                      : UiIntent.primary,
                  size: UiSize.xs,
                  onPressed: _handleLike,
                ),
              ),
              SizedBox(width: context.sp(theme.spacing.xs)),
              Expanded(
                child: UiButton(
                  label: _currentPost.reposted ? 'Reposted' : 'Repost',
                  icon: Icons.repeat_rounded,
                  variant: _currentPost.reposted
                      ? UiVariant.soft
                      : UiVariant.outline,
                  intent: _currentPost.reposted
                      ? UiIntent.success
                      : UiIntent.primary,
                  size: UiSize.xs,
                  onPressed: _handleRepost,
                ),
              ),
              SizedBox(width: context.sp(theme.spacing.xs)),
              UiIconButton(
                icon: _currentPost.bookmarked
                    ? Icons.bookmark_rounded
                    : Icons.bookmark_border_rounded,
                tooltip: _currentPost.bookmarked ? 'Bookmarked' : 'Bookmark',
                size: UiSize.xs,
                intent: _currentPost.bookmarked
                    ? UiIntent.warning
                    : UiIntent.primary,
                variant: _currentPost.bookmarked
                    ? UiVariant.soft
                    : UiVariant.ghost,
                onPressed: _handleBookmark,
              ),
              SizedBox(width: context.sp(theme.spacing.xxs)),
              UiIconButton(
                icon: Icons.ios_share_rounded,
                tooltip: 'Share',
                size: UiSize.xs,
                variant: UiVariant.ghost,
                onPressed: _handleShare,
              ),
            ],
          ),
          if (distinctTickers.isNotEmpty ||
              distinctTags.isNotEmpty) ...<Widget>[
            SizedBox(height: context.sp(theme.spacing.sm)),
            const UiDivider(),
            SizedBox(height: context.sp(theme.spacing.xs)),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(
                  Icons.tag_rounded,
                  size: context.sz(14),
                  color: theme.colors.foregroundSubtle,
                ),
                SizedBox(width: context.sp(theme.spacing.xxs)),
                Flexible(
                  child: Text(
                    'Associated Tickers & Tags',
                    style: context.uiText.caption.copyWith(
                      color: theme.colors.foregroundSubtle,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            SizedBox(height: context.sp(theme.spacing.xs)),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: context.sp(theme.spacing.xs),
              runSpacing: context.sp(theme.spacing.xs),
              children: <Widget>[
                for (final ticker in distinctTickers)
                  UiBadge(
                    label: '\$$ticker',
                    intent: UiIntent.primary,
                    variant: UiBadgeVariant.soft,
                    size: UiSize.xs,
                  ),
                for (final tag in distinctTags)
                  UiBadge(
                    label: '#$tag',
                    intent: UiIntent.info,
                    variant: UiBadgeVariant.outline,
                    size: UiSize.xs,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAuthorRecentSetupsCard(UiTheme theme, CommunityAuthor author) {
    final bool isCurrentUser = author.id == widget.currentUser.id;
    final seen = <String>{};
    final recentSetups =
        <CommunityPost>[
              _currentPost,
              ...widget.repository.postsForAuthor(author.id),
            ]
            .where((post) => post.tradeSetup != null && seen.add(post.id))
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    return UiCard(
      variant: UiCardVariant.surface,
      padding: EdgeInsets.all(context.sp(theme.spacing.md)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.history_rounded,
                size: context.sz(16),
                color: theme.colors.primary,
              ),
              SizedBox(width: context.sp(theme.spacing.xs)),
              Expanded(
                child: Text(
                  isCurrentUser
                      ? 'Your Recent Setups'
                      : 'Recent Setups by @${author.handle}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.uiText.label.copyWith(
                    fontWeight: FontWeight.w700,
                    fontSize: context.fs(13),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: context.sp(theme.spacing.sm)),
          if (recentSetups.isEmpty)
            Text(
              'No public setups shared yet.',
              style: context.uiText.caption.copyWith(
                color: theme.colors.foregroundMuted,
              ),
            ),
          for (final post in recentSetups.take(3)) ...[
            _recentSetupRow(theme, post),
            UiGap.v(theme.spacing.xs),
          ],
        ],
      ),
    );
  }

  Widget _sidebarStat(
    UiTheme theme, {
    required String label,
    required String value,
    UiIntent? intent,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          label,
          textAlign: TextAlign.center,
          style: context.uiText.caption.copyWith(
            color: theme.colors.foregroundSubtle,
            fontSize: context.fs(11),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          textAlign: TextAlign.center,
          style: context.uiText.numeric.copyWith(
            fontWeight: FontWeight.w700,
            fontSize: context.fs(14),
            color: intent == UiIntent.success
                ? theme.colors.bullish
                : intent == UiIntent.danger
                ? theme.colors.bearish
                : theme.colors.foreground,
          ),
        ),
      ],
    );
  }

  Widget _recentSetupRow(UiTheme theme, CommunityPost post) {
    final setup = post.tradeSetup!;
    return UiCard(
      variant: UiCardVariant.subtle,
      padding: EdgeInsets.all(context.sp(theme.spacing.xs)),
      onTap: widget.onPostTap == null ? null : () => widget.onPostTap!(post),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              '${setup.ticker} · ${setup.side}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.uiText.caption.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          UiGap.h(theme.spacing.xs),
          UiBadge(
            label: setup.pnl?.isNotEmpty == true ? setup.pnl! : 'Open',
            intent: setup.isWin == null
                ? UiIntent.neutral
                : (setup.isWin! ? UiIntent.success : UiIntent.danger),
            variant: UiBadgeVariant.soft,
            size: UiSize.xs,
          ),
        ],
      ),
    );
  }

  Widget _buildRiskComplianceCard(UiTheme theme) {
    return Container(
      padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
      decoration: BoxDecoration(
        color: theme.colors.surfaceMuted.withValues(alpha: 0.5),
        borderRadius: context.radius(theme.radii.sm),
        border: Border.all(color: theme.colors.border.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.shield_outlined,
            size: context.sz(14),
            color: theme.colors.foregroundSubtle,
          ),
          SizedBox(width: context.sp(theme.spacing.xs)),
          Expanded(
            child: Text(
              'AlphaJournal Community posts are for educational purposes. Always manage position sizing and risk parameters.',
              style: context.uiText.caption.copyWith(
                color: theme.colors.foregroundSubtle,
                fontSize: context.fs(10),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Mobile Floating Frosted-Glass Quick Reply Bar
  // ---------------------------------------------------------------------------

  Widget _buildMobileFloatingReplyBar(UiTheme theme) {
    final bool isDark = theme.brightness == Brightness.dark;
    final BorderRadius radius = context.radius(theme.radii.xl);
    return RepaintBoundary(
      key: const ValueKey<String>('community-mobile-floating-reply-bar'),
      child: Container(
        decoration: BoxDecoration(
          color: theme.colors.surface.withValues(alpha: isDark ? 0.94 : 0.96),
          borderRadius: radius,
          border: Border.all(
            color: theme.colors.borderStrong.withValues(
              alpha: isDark ? 0.65 : 0.75,
            ),
            width: 1.2,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.12),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Padding(
          padding: EdgeInsets.all(context.sp(theme.spacing.xs)),
          child: CommunityCommentComposer(
            author: widget.currentUser,
            repository: widget.repository,
            currentPostId: widget.post.id,
            focusNode: _mobileReplyFocusNode,
            hintText:
                'Reply to @${widget.post.author.handle.replaceFirst(RegExp(r'^@'), '')}...',
            onSubmit: (text) => widget.repository.addComment(
              widget.post.id,
              text,
              author: widget.currentUser,
            ),
          ),
        ),
      ),
    );
  }
}
