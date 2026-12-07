import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:url_launcher/url_launcher.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'community_post_discussion.dart';
import 'community_reactions_dialog.dart';
import 'community_network_activity.dart';
import 'package:flutter/services.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/linking/link_graph.dart';
import 'package:alphajournal/features/community/data/community_discussions_repository.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/views/community_image_viewer_page.dart';
import 'package:alphajournal/features/community/presentation/widgets/public_workspace_attachment.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_audio_attachment_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_author_header.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_edit_post_dialog.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_engagement_bar.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_highlighted_text.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_link_preview_tile.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_poll_tile.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_post_insights_sheet.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_post_options_sheet.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_quote_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_repost_dialog.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_share_sheet.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_trade_setup_tile.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_composer_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_copilot_launcher.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_design.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_video_parser.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_video_player_card.dart';
import 'package:alphajournal/features/journal/data/journal_repository.dart';
import 'package:alphajournal/features/settings/presentation/widgets/settings_side_sheet.dart';

/// Visual presentation variant for [CommunityPostCard].
enum CommunityPostCardVariant {
  /// Flat timeline presentation with hairline separators and Threads-style avatar thread-line.
  feed,

  /// Standalone card container with border and elevation, used in bookmarks, quotes, and explore grid.
  boxed,
}

/// The signature Twitter/Threads-grade post card for alphajournal (alphajournal).
///
/// Features a Hybrid layout:
/// - In [CommunityPostCardVariant.feed]: flat timeline with a continuous vertical thread-line
///   down the avatar rail and no boxed card clutter.
/// - In [CommunityPostCardVariant.boxed]: wraps within a [UiCard] for standalone displays.
///
/// Handles inline trade setups, note/journal/strategy attachments, quoted posts,
/// image media, cashtag/hashtag highlighting, and interactive engagement states.
class CommunityPostCard extends StatefulWidget {
  const CommunityPostCard({
    super.key,
    required this.post,
    this.variant = CommunityPostCardVariant.feed,
    this.repository,
    this.onTap,
    this.onReply,
    this.onLike,
    this.onRepost,
    this.onBookmark,
    this.onShare,
    this.onCopySetup,
    this.onAuthorTap,
    this.onTagTap,
    this.onQuote,
    this.onVotePoll,
    this.onOpenRef,
    this.showAuthorHeader = true,
    this.showTradeSetup = true,
    this.showEngagementBar = true,
    this.showTagsAndTickers = true,
    this.loading = false,
    this.currentUser,
    this.inlineComments = true,
    this.expandBody = false,
    this.selectableBody = false,
    this.localAudioBytes,
    this.localAudioCoverBytes,
  });

  final bool inlineComments;
  final bool expandBody;
  final bool selectableBody;
  final Uint8List? localAudioBytes;
  final Uint8List? localAudioCoverBytes;
  final CommunityPost post;
  final CommunityPostCardVariant variant;
  final dynamic repository;
  final CommunityAuthor? currentUser;
  final VoidCallback? onTap;
  final VoidCallback? onReply;
  final VoidCallback? onLike;
  final VoidCallback? onRepost;
  final VoidCallback? onBookmark;
  final VoidCallback? onShare;
  final VoidCallback? onCopySetup;
  final ValueChanged<CommunityAuthor>? onAuthorTap;
  final ValueChanged<String>? onTagTap;
  final ValueChanged<CommunityPost>? onQuote;
  final void Function(int optionIndex)? onVotePoll;

  /// Opens the linked Writing-Desk record when the post's attachment tile is
  /// tapped. When null the attachment tile falls back to [onTap].
  final ValueChanged<AppLinkRef>? onOpenRef;

  /// Whether to render the author header (avatar + display name + handle).
  /// Defaults to true. On desktop detail view, this can be hidden when the author profile is shown in the right sidebar.
  final bool showAuthorHeader;

  /// Whether to render the embedded trade setup snippet tile.
  /// Defaults to true. On desktop detail view, this can be hidden when the trade setup blueprint is shown in the right sidebar.
  final bool showTradeSetup;

  /// Whether to render the engagement action bar (likes, reposts, comments, share).
  /// Defaults to true. On desktop detail view, this can be hidden when thread activity & actions are elevated to the companion sidebar.
  final bool showEngagementBar;

  /// Whether to render the cashtag and hashtag badge wrap.
  /// Defaults to true. On desktop detail view, this can be hidden when tags are elevated to the companion sidebar.
  final bool showTagsAndTickers;

  final bool loading;

  @override
  State<CommunityPostCard> createState() => _CommunityPostCardState();
}

class _CommunityPostCardState extends State<CommunityPostCard> {
  static final RegExp _leadingDollarRegex = RegExp(r'^\$+');
  static final RegExp _leadingTagPrefixRegex = RegExp(r'^[#\$]+');
  static final RegExp _nonAlphaNumRegex = RegExp(r'[^a-zA-Z0-9]');

  late bool _liked;
  late int _likes;
  String? _userReaction;
  late List<String> _reactions;
  late bool _reposted;
  late int _reposts;
  late bool _bookmarked;
  bool _shared = false;
  bool _commentsExpanded = false;
  bool _reactionSaving = false;
  bool _spoilerRevealed = false;
  late List<String> _deduplicatedTickers;
  late List<String> _deduplicatedTags;
  String? _resolvedVideoUrl;
  bool _listeningToDiscussionsScope = false;
  CommunityDiscussionsRepository? _observedDiscussionsRepo;
  String? _requestedHydrationDiscussionId;
  bool _discussionRebuildScheduled = false;

  CommunityRepository get _resolvedRepository =>
      widget.repository is CommunityRepository
      ? widget.repository as CommunityRepository
      : CommunityRepositoryScope.resolve();

  void _recomputeDerivedPostMeta() {
    final post = widget.post;
    final Set<String> seenTickers = <String>{};
    final List<String> tickers = <String>[];
    for (final raw in post.tickers) {
      final String clean = raw.trim().replaceFirst(_leadingDollarRegex, '');
      if (clean.isEmpty) continue;
      final String key = clean.replaceAll(_nonAlphaNumRegex, '').toLowerCase();
      if (seenTickers.add(key)) {
        tickers.add(clean);
      }
    }
    _deduplicatedTickers = tickers;

    final Set<String> seenTags = <String>{};
    final List<String> tags = <String>[];
    for (final raw in post.tags) {
      final String clean = raw.trim().replaceFirst(_leadingTagPrefixRegex, '');
      if (clean.isEmpty) continue;
      final String key = clean.replaceAll(_nonAlphaNumRegex, '').toLowerCase();
      if (seenTickers.contains(key)) continue;
      if (seenTags.add(key)) {
        tags.add(clean);
      }
    }
    _deduplicatedTags = tags;

    final String? explicitVideo = post.videoUrl?.trim();
    if (explicitVideo != null && explicitVideo.isNotEmpty) {
      _resolvedVideoUrl = explicitVideo;
    } else {
      _resolvedVideoUrl = CommunityVideoParser.extractFromText(post.body)?.url;
    }
  }

  @override
  void initState() {
    super.initState();
    _liked = widget.post.liked;
    _likes = widget.post.likes;
    _userReaction = widget.post.userReaction;
    _reactions = List<String>.from(widget.post.reactions);
    _reposted = widget.post.reposted;
    _reposts = widget.post.reposts;
    _bookmarked = widget.post.bookmarked;
    _recomputeDerivedPostMeta();
    _syncDiscussionsListener();
    final repo = widget.repository;
    if (repo is CommunityRepository && !repo.hasViewedPost(widget.post.id)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !repo.hasViewedPost(widget.post.id)) {
          repo.recordView(widget.post.id, notify: false);
        }
      });
    }
  }

  @override
  void didUpdateWidget(CommunityPostCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.liked != widget.post.liked ||
        oldWidget.post.likes != widget.post.likes ||
        oldWidget.post.userReaction != widget.post.userReaction ||
        oldWidget.post.reactions != widget.post.reactions) {
      _liked = widget.post.liked;
      _likes = widget.post.likes;
      _userReaction = widget.post.userReaction;
      _reactions = List<String>.from(widget.post.reactions);
    }
    if (oldWidget.post.reposted != widget.post.reposted ||
        oldWidget.post.reposts != widget.post.reposts) {
      _reposted = widget.post.reposted;
      _reposts = widget.post.reposts;
    }
    if (oldWidget.post.bookmarked != widget.post.bookmarked) {
      _bookmarked = widget.post.bookmarked;
    }
    if (oldWidget.post.id != widget.post.id ||
        oldWidget.post.body != widget.post.body ||
        oldWidget.post.videoUrl != widget.post.videoUrl ||
        oldWidget.post.tickers != widget.post.tickers ||
        oldWidget.post.tags != widget.post.tags) {
      _recomputeDerivedPostMeta();
    }
    if (oldWidget.post.quotedDiscussionId != widget.post.quotedDiscussionId ||
        oldWidget.post.quotedDiscussion?.id !=
            widget.post.quotedDiscussion?.id) {
      _requestedHydrationDiscussionId = null;
      _syncDiscussionsListener();
    }
  }

  @override
  void dispose() {
    _detachDiscussionsListener();
    super.dispose();
  }

  String? get _linkedDiscussionId {
    final String? id =
        widget.post.quotedDiscussionId?.trim() ??
        widget.post.quotedDiscussion?.id.trim();
    return (id != null && id.isNotEmpty) ? id : null;
  }

  void _syncDiscussionsListener() {
    final String? linkedId = _linkedDiscussionId;
    if (linkedId == null) {
      _detachDiscussionsListener();
      return;
    }
    if (!_listeningToDiscussionsScope) {
      CommunityDiscussionsRepositoryScope.listenable.addListener(
        _onDiscussionsScopeChanged,
      );
      _listeningToDiscussionsScope = true;
    }
    final active = CommunityDiscussionsRepositoryScope.active;
    if (!identical(_observedDiscussionsRepo, active)) {
      _observedDiscussionsRepo?.removeListener(_onDiscussionsChanged);
      _observedDiscussionsRepo = active;
      _observedDiscussionsRepo?.addListener(_onDiscussionsChanged);
    }
    _scheduleQuotedDiscussionHydration(linkedId);
  }

  void _detachDiscussionsListener() {
    if (_listeningToDiscussionsScope) {
      CommunityDiscussionsRepositoryScope.listenable.removeListener(
        _onDiscussionsScopeChanged,
      );
      _listeningToDiscussionsScope = false;
    }
    _observedDiscussionsRepo?.removeListener(_onDiscussionsChanged);
    _observedDiscussionsRepo = null;
  }

  void _safeDiscussionSetState() {
    if (!mounted) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.idle ||
        phase == SchedulerPhase.postFrameCallbacks) {
      setState(() {});
      return;
    }
    if (_discussionRebuildScheduled) return;
    _discussionRebuildScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _discussionRebuildScheduled = false;
      if (mounted) setState(() {});
    });
  }

  void _onDiscussionsScopeChanged() {
    if (!mounted) return;
    _syncDiscussionsListener();
    _safeDiscussionSetState();
  }

  void _onDiscussionsChanged() {
    _safeDiscussionSetState();
  }

  void _scheduleQuotedDiscussionHydration(String discussionId) {
    if (widget.post.quotedDiscussion != null) return;
    final active = CommunityDiscussionsRepositoryScope.active;
    if (active != null &&
        (active.findById(discussionId) != null ||
            active.isKnownMissing(discussionId))) {
      return;
    }
    if (!SupabaseConfig.isConfigured) return;
    if (_requestedHydrationDiscussionId == discussionId) return;
    _requestedHydrationDiscussionId = discussionId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final repo = CommunityDiscussionsRepositoryScope.ensureActive(
        autoFetch: false,
      );
      if (!identical(_observedDiscussionsRepo, repo)) {
        _syncDiscussionsListener();
      }
      if (repo.findById(discussionId) == null &&
          !repo.isKnownMissing(discussionId)) {
        unawaited(repo.fetchDiscussionById(discussionId));
      }
    });
  }

  Future<void> _handleLike() async {
    if (_reactionSaving) return;
    final oldRx = _userReaction;
    setState(() {
      _liked = !_liked;
      _likes += _liked ? 1 : -1;
      _userReaction = _liked ? (_userReaction ?? '👍') : null;
      if (_liked) {
        final rx = _userReaction ?? '👍';
        if (!_reactions.contains(rx)) {
          _reactions.insert(0, rx);
        }
      } else if (oldRx != null) {
        if (_likes <= 0) {
          _reactions.remove(oldRx);
        }
      }
    });
    if (widget.repository != null) {
      await _saveReaction();
    } else {
      widget.onLike?.call();
    }
  }

  Future<void> _copySetupToJournal(
    CommunityPost post,
    CommunityTradeSetup setup,
  ) async {
    final double? entry = double.tryParse(setup.entry);
    if (entry == null) {
      UiToast.error(
        context,
        title: 'Setup cannot be copied',
        message: 'The shared entry price is invalid.',
      );
      return;
    }
    try {
      await JournalRepositoryScope.repository.create(
        AppTrade(
          id: 'trade_community_${DateTime.now().millisecondsSinceEpoch}',
          ticker: setup.ticker,
          side: setup.side.toLowerCase() == 'short'
              ? AppSide.short
              : AppSide.long,
          openedAt: DateTime.now(),
          entry: entry,
          exit: double.tryParse(setup.exit ?? ''),
          stopLoss: double.tryParse(setup.stopLoss ?? ''),
          target: double.tryParse(setup.target ?? ''),
          size: 0,
          title: 'Community setup: ${setup.ticker}',
          content: 'Copied from ${post.author.displayHandle}\n\n${post.body}',
          strategy: setup.instrumentType?.trim().isNotEmpty == true
              ? setup.instrumentType!.trim()
              : 'Community setup',
        ),
      );
      if (!mounted) return;
      UiToast.success(
        context,
        title: 'Copied to Journal',
        message:
            'Trade setup for ${setup.ticker} is ready to review in your journal.',
      );
    } catch (e) {
      if (!mounted) return;
      UiToast.error(
        context,
        title: 'Could not copy setup',
        message: '$e',
      );
    }
  }

  Future<void> _handleReact(String reaction) async {
    if (_reactionSaving) return;
    final bool wasLiked = _liked;
    final bool sameReaction = wasLiked && _userReaction == reaction;
    final String? oldRx = _userReaction;
    setState(() {
      if (sameReaction) {
        _liked = false;
        _likes = (_likes - 1).clamp(0, 999999);
        _userReaction = null;
        if (_likes <= 0 && oldRx != null) {
          _reactions.remove(oldRx);
        }
      } else {
        _liked = true;
        _likes = wasLiked ? _likes : _likes + 1;
        _userReaction = reaction;
        if (_likes <= 1 && oldRx != null) {
          _reactions.remove(oldRx);
        }
        if (!_reactions.contains(reaction)) {
          _reactions.insert(0, reaction);
        }
      }
    });
    if (widget.repository != null) {
      await _saveReaction(reaction: reaction);
    } else {
      widget.onLike?.call();
    }
  }

  Future<void> _saveReaction({String? reaction}) async {
    _reactionSaving = true;
    try {
      final saved = await widget.repository.toggleLike(
        widget.post.id,
        reaction: reaction,
      );
      if (!mounted || saved != false) return;
      final restored =
          _resolvedRepository.findPost(widget.post.id) ?? widget.post;
      setState(() {
        _liked = restored.liked;
        _likes = restored.likes;
        _userReaction = restored.userReaction;
        _reactions = List.of(restored.reactions);
      });
      UiToast.show(
        context,
        title: 'Reaction not saved',
        message: 'Please sign in and try again.',
        intent: UiIntent.warning,
      );
    } finally {
      _reactionSaving = false;
    }
  }

  void _openQuoteComposer(BuildContext context) {
    final CommunityRepository repo = _resolvedRepository;
    final isMobile = context.uiRes.isMobile;
    if (isMobile) {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: context.uiColors.overlay,
        builder: (BuildContext ctx) => CommunityDensityScope(
          child: SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(ctx).bottom,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(ctx).height * 0.90,
                ),
                child: SingleChildScrollView(
                  child: CommunityComposerCard(
                    author: widget.currentUser ?? repo.currentAuthor,
                    repository: repo,
                    quotedPost: widget.post,
                    isDrawerTile: true,
                    onPostCreated: () => Navigator.of(ctx).pop(),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    } else {
      showSettingsSideSheet<void>(
        context,
        title: 'Quote Post',
        subtitle: 'Share your perspective on this post',
        desktopWidthRatio: 0.52,
        maxWidth: 720,
        minDesktopWidth: 540,
        scrollable: true,
        child: CommunityComposerCard(
          author: widget.currentUser ?? repo.currentAuthor,
          repository: repo,
          quotedPost: widget.post,
          onPostCreated: () => Navigator.of(context).pop(),
        ),
      );
    }
  }

  CommunityDiscussionSummary? _resolvedQuotedDiscussion(CommunityPost post) {
    if (post.quotedDiscussion != null) return post.quotedDiscussion;
    final id = post.quotedDiscussionId?.trim();
    if (id == null || id.isEmpty) return null;
    final cached = CommunityDiscussionsRepositoryScope.active?.findById(id);
    if (cached != null) return cached.toSummary();
    return null;
  }

  Future<void> _handlePromoteToDiscussion(BuildContext context) async {
    final post = _currentPost;
    final repo = _resolvedRepository;
    final discRepo = CommunityDiscussionsRepositoryScope.ensureActive(
      autoFetch: false,
    );
    final topic = repo.resolveTopic(
      post.topic?.trim().isNotEmpty == true ? post.topic! : 'price-action',
    );
    final defaultTitle = post.body
        .split('\n')
        .first
        .trim();
    final titleCtrl = TextEditingController(
      text: defaultTitle.length > 140
          ? defaultTitle.substring(0, 140)
          : defaultTitle,
    );
    CommunityDiscussionCategory selectedCat =
        post.tradeSetup != null
        ? CommunityDiscussionCategory.thesis
        : CommunityDiscussionCategory.qa;

    final promoted = await UiDialog.show<CommunityDiscussion>(
      context,
      maxWidth: 520,
      child: StatefulBuilder(
        builder: (ctx, setModalState) => UiDialog(
          title: 'Promote to Topic Discussion',
          description:
              'Convert this feed post into a searchable, upvotable discussion inside ${topic.emoji} ${topic.name}.',
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              UiInput(
                controller: titleCtrl,
                label: 'Discussion title',
                hintText: 'Clear, searchable title…',
                maxLength: 180,
              ),
              UiGap.v(ctx.ui.spacing.sm),
              Wrap(
                spacing: ctx.sp(ctx.ui.spacing.xs),
                runSpacing: ctx.sp(ctx.ui.spacing.xs),
                children: <Widget>[
                  for (final cat in CommunityDiscussionCategory.values)
                    UiButton(
                      label: '${cat.emoji} ${cat.shortLabel}',
                      size: UiSize.xs,
                      variant: selectedCat == cat
                          ? UiVariant.primary
                          : UiVariant.outline,
                      onPressed: () => setModalState(() => selectedCat = cat),
                    ),
                ],
              ),
            ],
          ),
          actions: <Widget>[
            UiButton(
              label: 'Cancel',
              variant: UiVariant.outline,
              onPressed: () => Navigator.of(ctx).pop(),
            ),
            UiButton(
              label: 'Promote',
              variant: UiVariant.primary,
              onPressed: () async {
                final cleanTitle = titleCtrl.text.trim();
                if (cleanTitle.length < 6) {
                  UiToast.warning(
                    ctx,
                    title: 'Title too short',
                    message: 'Enter at least 6 characters for the discussion title.',
                  );
                  return;
                }
                final created = await discRepo.promotePostToDiscussion(
                  post: post,
                  topicSlug: topic.slug,
                  topicName: topic.name,
                  topicEmoji: topic.emoji,
                  category: selectedCat,
                  title: cleanTitle,
                );
                repo.linkPostToPromotedDiscussion(post.id, created.id);
                if (!ctx.mounted) return;
                Navigator.of(ctx).pop(created);
              },
            ),
          ],
        ),
      ),
    );
    titleCtrl.dispose();
    if (promoted != null && context.mounted) {
      UiToast.show(
        context,
        title: 'Promoted to Discussion #${promoted.discussionNumber}',
        intent: UiIntent.success,
      );
      widget.onOpenRef?.call(
        AppLinkRef(
          kind: AppLinkKind.communityDiscussion,
          id: promoted.id,
          title: promoted.title,
          isPublicContext: true,
        ),
      );
    }
  }

  void _toggleRepostState() {
    setState(() {
      _reposted = !_reposted;
      _reposts += _reposted ? 1 : -1;
    });
    if (widget.onRepost != null) {
      widget.onRepost!();
    } else {
      _resolvedRepository.toggleRepost(widget.post.id);
    }
  }

  void _handleRepost() {
    CommunityRepostDialog.show(
      context,
      post: widget.post,
      onRepost: _toggleRepostState,
      onQuote: () {
        if (widget.onQuote != null) {
          widget.onQuote!(widget.post);
        } else {
          _openQuoteComposer(context);
        }
      },
    );
  }

  void _handleBookmark() {
    setState(() {
      _bookmarked = !_bookmarked;
    });
    if (widget.onBookmark != null) {
      widget.onBookmark!();
    } else {
      _resolvedRepository.toggleBookmark(widget.post.id);
    }
  }

  CommunityPost get _currentPost => widget.post.copyWith(
    likes: _likes,
    liked: _liked,
    reposts: _reposts,
    reposted: _reposted,
    bookmarked: _bookmarked,
    userReaction: _userReaction,
    reactions: _reactions,
  );

  void _handleShare(BuildContext context) {
    final CommunityRepository repo = _resolvedRepository;
    CommunityShareSheet.show(
      context,
      post: _currentPost,
      repository: repo,
      onRepost: _toggleRepostState,
      onQuote: (CommunityPost quoted) {
        if (widget.onQuote != null) {
          widget.onQuote!(quoted);
        } else {
          _openQuoteComposer(context);
        }
      },
      onShared: () {
        if (mounted) {
          setState(() {
            _shared = true;
          });
        }
        widget.onShare?.call();
      },
    );
  }

  bool get _isAuthor {
    final current =
        widget.currentUser ??
        (widget.repository is CommunityRepository
            ? (widget.repository as CommunityRepository).currentAuthor
            : CommunityRepositoryScope.active?.currentAuthor);
    if (current == null) return false;
    final author = widget.post.author;
    final authorId = author.id.trim();
    final currentId = current.id.trim();
    if (authorId.isNotEmpty && authorId == currentId) {
      return true;
    }
    final cleanCurrentHandle = current.handle
        .toLowerCase()
        .replaceFirst('@', '')
        .trim();
    final cleanAuthorHandle = author.handle
        .toLowerCase()
        .replaceFirst('@', '')
        .trim();
    if (cleanCurrentHandle.isNotEmpty &&
        cleanCurrentHandle == cleanAuthorHandle) {
      return true;
    }
    return false;
  }

  Future<void> _handleEditPost(BuildContext context) async {
    final repo = widget.repository is CommunityRepository
        ? widget.repository as CommunityRepository
        : CommunityRepositoryScope.resolve();
    await CommunityEditPostDialog.show(
      context,
      post: widget.post,
      repository: repo,
    );
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final bool isMobile = context.uiRes.isMobile;

    if (widget.loading) {
      return const CommunityPostCardSkeleton();
    }

    final post = widget.post;

    final bool isDesktop = context.uiRes.isDesktop;

    if (widget.variant == CommunityPostCardVariant.boxed) {
      return UiCard(
        onTap: widget.onTap,
        hoverLift: !isDesktop,
        padding: EdgeInsets.all(
          context.sp(isMobile ? theme.spacing.sm : theme.spacing.md),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildNetworkActivity(),
            _buildPostContent(context, theme, showAvatarInHeader: true),
          ],
        ),
      );
    }

    // Threads-style Flat Feed Timeline Layout with continuous avatar rail and
    // compact reply summary footer. Single-tap opens immediately with zero
    // double-tap gesture arena delay.
    final bool hasThreadActivity = post.comments > 0 || _commentsExpanded;
    final double avatarDim = context.sz(38);
    final double railWidth = avatarDim;
    final List<CommunityComment> loadedComments =
        widget.repository is CommunityRepository
        ? (widget.repository as CommunityRepository).commentsForPost(post.id)
        : const <CommunityComment>[];

    return InkWell(
      onTap: widget.onTap,
      hoverColor: Colors.transparent,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: context.sp(
            isMobile ? theme.spacing.sm : theme.spacing.md,
          ),
          vertical: context.sp(theme.spacing.md),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _buildNetworkActivity(),
            // Repost / Pinned Header Banners
            if (post.isPinned) ...<Widget>[
              Padding(
                padding: EdgeInsets.only(
                  left: railWidth + context.sp(theme.spacing.sm),
                  bottom: context.sp(theme.spacing.xs),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.push_pin_rounded,
                      size: context.sz(13),
                      color: theme.colors.primary,
                    ),
                    SizedBox(width: context.sp(theme.spacing.xs)),
                    Text(
                      'Pinned Thread',
                      style: context.uiText.caption.copyWith(
                        color: theme.colors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // Main Post with Threads-style Avatar Rail & Content
            if (widget.showAuthorHeader) ...<Widget>[
              Stack(
                children: <Widget>[
                  if (hasThreadActivity)
                    Positioned(
                      top: avatarDim + context.sp(theme.spacing.xs),
                      bottom: 2,
                      left: (railWidth / 2) - 1,
                      child: Container(
                        width: 2,
                        decoration: BoxDecoration(
                          color: theme.colors.border.withValues(
                            alpha: 0.78,
                          ),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      // Left: Avatar Rail
                      SizedBox(
                        width: railWidth,
                        child: Center(
                          child: UiAvatar(
                            name: post.author.displayName,
                            imageUrl: post.author.avatarUrl,
                            size: UiSize.md,
                            verified: post.author.verified,
                            verifiedColor: post.author.verifiedColor(theme),
                            onTap: () {
                              if (widget.repository is CommunityRepository) {
                                (widget.repository as CommunityRepository)
                                    .recordProfileVisit(post.id);
                              }
                              widget.onAuthorTap?.call(post.author);
                            },
                          ),
                        ),
                      ),
                      SizedBox(width: context.sp(theme.spacing.sm)),

                      // Right: Header, Body, Setup, Attachment, Media, Actions
                      Expanded(
                        child: _buildPostContent(
                          context,
                          theme,
                          showAvatarInHeader: false,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              if (hasThreadActivity)
                _buildThreadsReplyFooter(
                  context,
                  theme,
                  post: post,
                  railWidth: railWidth,
                  loadedComments: loadedComments,
                ),
            ] else
              // Full-width post content when author header is in desktop sidebar
              _buildPostContent(context, theme, showAvatarInHeader: false),
          ],
        ),
      ),
    );
  }

  Widget _buildThreadsReplyFooter(
    BuildContext context,
    UiTheme theme, {
    required CommunityPost post,
    required double railWidth,
    required List<CommunityComment> loadedComments,
  }) {
    final List<CommunityAuthor> replyAuthors = <CommunityAuthor>[];
    final Set<String> seenIds = <String>{};
    for (final c in loadedComments) {
      if (seenIds.add(c.author.id)) {
        replyAuthors.add(c.author);
        if (replyAuthors.length >= 2) break;
      }
    }
    final int replyCount = post.comments > 0
        ? post.comments
        : loadedComments.length;
    final String repliesLabel =
        '$replyCount ${replyCount == 1 ? 'reply' : 'replies'}';
    final String summaryText = repliesLabel;

    final double miniSize = context.sz(18);
    final double miniOverlap = context.sz(10);

    return Padding(
      padding: EdgeInsets.only(top: context.sp(theme.spacing.xs)),
      child: Semantics(
        button: true,
        label: 'View $repliesLabel',
        child: InkWell(
          borderRadius: context.radius(theme.radii.sm),
          hoverColor: Colors.transparent,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          onTap: () {
            if (widget.inlineComments &&
                widget.repository is CommunityRepository) {
              final next = !_commentsExpanded;
              setState(() => _commentsExpanded = next);
              if (next) {
                (widget.repository as CommunityRepository)
                    .ensureCommentsLoaded(post.id);
              }
            } else {
              (widget.onReply ?? widget.onTap)?.call();
            }
          },
          child: Padding(
            padding: EdgeInsets.symmetric(
              vertical: context.sp(theme.spacing.xxs),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                SizedBox(
                  width: railWidth,
                  child: Center(
                    child: replyAuthors.isNotEmpty
                        ? SizedBox(
                            width:
                                miniSize +
                                (replyAuthors.length - 1) * miniOverlap,
                            height: miniSize,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: <Widget>[
                                for (int i = 0; i < replyAuthors.length; i++)
                                  Positioned(
                                    left: i * miniOverlap,
                                    child: Container(
                                      width: miniSize,
                                      height: miniSize,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: theme.colors.surface,
                                          width: 1.5,
                                        ),
                                      ),
                                      child: ClipOval(
                                        child: UiAvatar(
                                          name: replyAuthors[i].displayName,
                                          imageUrl: replyAuthors[i].avatarUrl,
                                          size: UiSize.xs,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          )
                        : Container(
                            width: context.sz(20),
                            height: context.sz(20),
                            decoration: BoxDecoration(
                              color: theme.colors.surfaceMuted,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: theme.colors.border.withValues(
                                  alpha: 0.7,
                                ),
                                width: theme.borders.hairline,
                              ),
                            ),
                            child: Icon(
                              Icons.forum_outlined,
                              size: context.sz(11),
                              color: theme.colors.foregroundMuted,
                            ),
                          ),
                  ),
                ),
                SizedBox(width: context.sp(theme.spacing.sm)),
                Expanded(
                  child: Text(
                    _commentsExpanded ? 'Hide replies' : summaryText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.uiText.caption.copyWith(
                      color: theme.colors.foregroundMuted,
                      fontWeight: FontWeight.w500,
                      fontSize: context.fs(12.5),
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

  Widget _buildNetworkActivity() {
    if (widget.repository is! CommunityRepository || widget.onTap == null) {
      final repostedBy = widget.post.repostedBy?.trim();
      return repostedBy == null || repostedBy.isEmpty
          ? const SizedBox.shrink()
          : CommunityActivityRow(name: repostedBy, action: 'reposted this');
    }
    return CommunityNetworkActivity(
      repository: _resolvedRepository,
      postId: widget.post.id,
      repostedBy: widget.post.repostedBy,
      onAuthorTap: widget.onAuthorTap,
    );
  }

  Widget _buildPostContent(
    BuildContext context,
    UiTheme theme, {
    required bool showAvatarInHeader,
  }) {
    final post = widget.post;
    final List<String> displayTickers = _deduplicatedTickers;
    final List<String> displayTags = _deduplicatedTags;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        // Official Desk Alert Banner
        if (post.isDeskAlert) ...<Widget>[
          Container(
            margin: EdgeInsets.only(bottom: context.sp(theme.spacing.xs)),
            padding: EdgeInsets.symmetric(
              horizontal: context.sp(theme.spacing.sm),
              vertical: context.sp(theme.spacing.xs),
            ),
            decoration: BoxDecoration(
              color: theme.colors.danger.withValues(alpha: 0.12),
              borderRadius: context.radius(theme.radii.sm),
              border: Border.all(
                color: theme.colors.danger.withValues(alpha: 0.3),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.campaign,
                  color: theme.colors.danger,
                  size: context.sz(16),
                ),
                SizedBox(width: context.sp(theme.spacing.xs)),
                Text(
                  'OFFICIAL DESK ANNOUNCEMENT',
                  style: context.uiText.caption.copyWith(
                    color: theme.colors.danger,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                  ),
                ),
              ],
            ),
          ),
        ],

        // Pending Moderation Status Banner
        if (post.isPendingApproval) ...<Widget>[
          Container(
            margin: EdgeInsets.only(bottom: context.sp(theme.spacing.xs)),
            padding: EdgeInsets.symmetric(
              horizontal: context.sp(theme.spacing.sm),
              vertical: context.sp(theme.spacing.xs),
            ),
            decoration: BoxDecoration(
              color: theme.colors.warning.withValues(alpha: 0.12),
              borderRadius: context.radius(theme.radii.sm),
              border: Border.all(
                color: theme.colors.warning.withValues(alpha: 0.3),
              ),
            ),
            child: Row(
              children: [
                UiBadge(
                  label: 'Pending Approval',
                  intent: UiIntent.warning,
                  variant: UiBadgeVariant.soft,
                ),
                SizedBox(width: context.sp(theme.spacing.xs)),
                Expanded(
                  child: Text(
                    'Visible only to you until approved by moderators',
                    style: context.uiText.caption.copyWith(
                      color: theme.colors.foregroundMuted,
                      fontSize: context.sz(11),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],

        // Author Header or Compact Timestamp Strip
        if (widget.showAuthorHeader)
          CommunityAuthorHeader(
            author: post.author,
            createdAt: post.createdAt,
            topic: post.topic != null && post.topic!.trim().isNotEmpty
                ? _resolvedRepository.resolveTopic(post.topic!)
                : null,
            onTopicTap: post.topic != null && post.topic!.trim().isNotEmpty
                ? () => widget.onTagTap?.call('topic:${post.topic!.trim()}')
                : null,
            showAvatar: showAvatarInHeader,
            onAuthorTap: widget.onAuthorTap,
            onShare: () => _handleShare(context),
            onBookmark: _handleBookmark,
            bookmarked: _bookmarked,
            onEdit: _isAuthor ? () => _handleEditPost(context) : null,
            onExplainAi: () => showCommunityCopilotForPost(
              context,
              post: _currentPost,
              onOpenRef: widget.onOpenRef,
            ),
            onMoreTap: () {
              CommunityPostOptionsSheet.show(
                context,
                post: _currentPost,
                repository: _resolvedRepository,
                isAuthor: _isAuthor,
                onBookmark: _handleBookmark,
                onShare: () => _handleShare(context),
                onQuote: (CommunityPost quoted) {
                  if (widget.onQuote != null) {
                    widget.onQuote!(quoted);
                  } else {
                    _openQuoteComposer(context);
                  }
                },
                onPromoteToDiscussion: _isAuthor
                    ? () => _handlePromoteToDiscussion(context)
                    : null,
              );
            },
          )
        else ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    Icons.schedule_rounded,
                    size: context.sz(14),
                    color: theme.colors.foregroundSubtle,
                  ),
                  SizedBox(width: context.sp(theme.spacing.xxs)),
                  Text(
                    AppTokens.relativeTime(post.createdAt),
                    style: context.uiText.caption.copyWith(
                      color: theme.colors.foregroundSubtle,
                      fontSize: context.fs(12),
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  UiIconButton(
                    icon: Icons.ios_share_rounded,
                    size: context.uiRes.isMobile ? UiSize.md : UiSize.xs,
                    tooltip: 'Share',
                    onPressed: () => _handleShare(context),
                  ),
                  SizedBox(width: context.sp(theme.spacing.xxs)),
                  if (_isAuthor) ...<Widget>[
                    UiIconButton(
                      key: const ValueKey<String>('community-post-edit-button'),
                      icon: Icons.edit_outlined,
                      size: context.uiRes.isMobile ? UiSize.md : UiSize.xs,
                      tooltip: 'Edit post',
                      onPressed: () => _handleEditPost(context),
                    ),
                    SizedBox(width: context.sp(theme.spacing.xxs)),
                  ],
                  UiIconButton(
                    icon: Icons.auto_awesome_outlined,
                    size: context.uiRes.isMobile ? UiSize.md : UiSize.xs,
                    tooltip: 'Explain post with AI',
                    onPressed: () => showCommunityCopilotForPost(
                      context,
                      post: _currentPost,
                      onOpenRef: widget.onOpenRef,
                    ),
                  ),
                  SizedBox(width: context.sp(theme.spacing.xxs)),
                  UiIconButton(
                    icon: Icons.more_horiz_rounded,
                    size: context.uiRes.isMobile ? UiSize.md : UiSize.xs,
                    tooltip: 'More options',
                    onPressed: () {
                      CommunityPostOptionsSheet.show(
                        context,
                        post: _currentPost,
                        repository: _resolvedRepository,
                        isAuthor: _isAuthor,
                        onBookmark: _handleBookmark,
                        onShare: () => _handleShare(context),
                        onQuote: (CommunityPost quoted) {
                          if (widget.onQuote != null) {
                            widget.onQuote!(quoted);
                          } else {
                            _openQuoteComposer(context);
                          }
                        },
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        ],

        // Sentiment badge, NFA disclosure, scheduled pill, & edited note
        if (post.sentiment != null ||
            post.isEdited ||
            post.isNfaDisclosed ||
            post.isScheduled) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.xs)),
          Wrap(
            spacing: context.sp(theme.spacing.xs),
            runSpacing: context.sp(theme.spacing.xxs),
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (post.sentiment != null)
                UiBadge(
                  label: post.sentiment == CommunitySentiment.bullish
                      ? 'BULLISH'
                      : post.sentiment == CommunitySentiment.bearish
                      ? 'BEARISH'
                      : 'NEUTRAL',
                  intent: post.sentiment == CommunitySentiment.bullish
                      ? UiIntent.success
                      : post.sentiment == CommunitySentiment.bearish
                      ? UiIntent.danger
                      : UiIntent.info,
                  variant: UiBadgeVariant.soft,
                  size: UiSize.xs,
                ),
              if (post.isNfaDisclosed)
                const UiBadge(
                  label: 'NFA · Educational',
                  intent: UiIntent.neutral,
                  variant: UiBadgeVariant.outline,
                  size: UiSize.xs,
                ),
              if (post.isScheduled && post.scheduledFor != null)
                UiBadge(
                  label:
                      'Scheduled · ${post.scheduledFor!.toLocal().hour.toString().padLeft(2, '0')}:${post.scheduledFor!.toLocal().minute.toString().padLeft(2, '0')}',
                  icon: Icons.schedule_rounded,
                  intent: UiIntent.warning,
                  variant: UiBadgeVariant.soft,
                  size: UiSize.xs,
                ),
              if (post.isEdited)
                Text(
                  'Edited',
                  style: context.uiText.caption.copyWith(
                    color: theme.colors.foregroundMuted,
                    fontStyle: FontStyle.italic,
                    fontSize: context.fs(11),
                  ),
                ),
            ],
          ),
        ],

        // Optional Content Warning / Spoiler Gate
        if (post.contentWarning != null &&
            post.contentWarning!.trim().isNotEmpty &&
            !_spoilerRevealed) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.xs)),
          UiCallout(
            intent: UiIntent.warning,
            icon: Icons.visibility_off_outlined,
            title: 'Content warning: ${post.contentWarning!.trim()}',
            message: 'Tap below to reveal this post content.',
            action: UiButton(
              label: 'Show content',
              size: UiSize.xs,
              variant: UiVariant.outline,
              onPressed: () => setState(() => _spoilerRevealed = true),
            ),
          ),
        ] else ...<Widget>[
          // Body Text
          if (post.body.isNotEmpty) ...<Widget>[
            SizedBox(height: context.sp(theme.spacing.xs)),
            CommunityHighlightedText(
              text: post.body,
              onTagTap: widget.onTagTap,
              onOpenRef: widget.onOpenRef,
              selectable: widget.selectableBody,
              maxCollapsedChars: widget.expandBody ? null : 600,
            ),
          ],
        ],

        // Inline Audio Attachment Pill (opaque album sleeve + spinning vinyl)
        if (post.audioAttachment != null) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.xs)),
          CommunityAudioAttachmentCard(
            audio: post.audioAttachment!,
            compact: true,
            localBytes: widget.localAudioBytes,
            localCoverBytes: widget.localAudioCoverBytes,
          ),
        ],

        // Embedded Trade Setup Snippet (if any and if showTradeSetup is true)
        if (widget.showTradeSetup && post.tradeSetup != null) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.sm)),
          CommunityTradeSetupTile(
            setup: post.tradeSetup!,
            onTap: widget.onTap,
            onLogToJournal:
                widget.onCopySetup ??
                () => _copySetupToJournal(post, post.tradeSetup!),
          ),
        ],

        // Attached Workspace Record (Note, Trade, Strategy)
        if (post.attachment != null) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.sm)),
          PublicWorkspaceAttachment(
            attachment: post.attachment!,
            onTap: widget.onOpenRef != null
                ? () => widget.onOpenRef!(
                    post.attachment!.source.copyWith(
                      isPublicContext: true,
                      originPostId: post.id,
                    ),
                  )
                : widget.onTap,
          ),
        ],

        // Embedded Link Preview Card (if any)
        if (post.linkPreview != null) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.sm)),
          CommunityLinkPreviewTile(
            preview: post.linkPreview!,
            onTap: () async {
              final String rawUrl = post.linkPreview!.effectiveUrl;
              final AppLinkRef? deepTarget = AppDeepLink.tryParseUrl(rawUrl);
              if (deepTarget != null && widget.onOpenRef != null) {
                widget.onOpenRef!(deepTarget.copyWith(isPublicContext: true));
                return;
              }
              if (widget.repository is CommunityRepository) {
                (widget.repository as CommunityRepository).recordLinkClick(
                  post.id,
                );
              }
              final Uri? uri = Uri.tryParse(rawUrl);
              if (uri != null &&
                  (uri.scheme == 'https' || uri.scheme == 'http')) {
                try {
                  final bool launched = await launchUrl(
                    uri,
                    mode: LaunchMode.externalApplication,
                  );
                  if (launched) return;
                } catch (_) {}
              }
              await Clipboard.setData(ClipboardData(text: rawUrl));
              if (!context.mounted) return;
              UiToast.info(
                context,
                title: post.linkPreview!.title,
                message: 'External link copied: $rawUrl',
              );
            },
          ),
        ],

        // Embedded Poll (if any)
        if (post.poll != null) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.sm)),
          CommunityPollTile(
            poll: post.poll!,
            onVote: (idx) {
              if (widget.onVotePoll != null) {
                widget.onVotePoll!(idx);
              } else {
                widget.repository?.votePoll(post.id, idx);
              }
            },
            onVoteMultiple: (indices) {
              if (widget.repository is CommunityRepository) {
                (widget.repository as CommunityRepository).votePollMultiple(
                  post.id,
                  indices,
                );
              } else if (widget.onVotePoll != null) {
                for (final idx in indices) {
                  widget.onVotePoll!(idx);
                }
              }
            },
          ),
        ],

        if (post.effectiveImageUrls.isNotEmpty) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.sm)),
          _ThreadsImageCarousel(imageUrls: post.effectiveImageUrls),
        ],

        // Embedded Video Player (YouTube, Vimeo, Dailymotion, Twitch, MP4/WebM)
        if (_resolvedVideoUrl != null) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.sm)),
          CommunityVideoPlayerCard(url: _resolvedVideoUrl!),
        ],

        // Embedded Topic Discussion Share Card (Feed <-> Discussion Bridge)
        if (_resolvedQuotedDiscussion(post) != null) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.sm)),
          Builder(
            builder: (ctx) {
              final disc = _resolvedQuotedDiscussion(post)!;
              final live = CommunityDiscussionsRepositoryScope.active
                  ?.findById(disc.id)
                  ?.toLinkSummary();
              return AppDiscussionShareCard(
                key: ValueKey<String>('post-shared-discussion-${disc.id}'),
                discussionNumber: live?.discussionNumber ?? disc.discussionNumber,
                topicLabel: live != null
                    ? '${live.topicEmoji} ${live.topicName}'
                    : '${disc.topicEmoji} ${disc.topicName}',
                categoryLabel: live?.categoryLabel ?? disc.category.shortLabel,
                categoryEmoji: live?.categoryEmoji ?? disc.category.emoji,
                categoryIntent: live?.categoryIntent ?? disc.category.intent,
                statusLabel: live?.statusLabel ?? disc.status.label,
                statusIntent: live?.statusIntent ?? disc.status.intent,
                title: live?.title ?? disc.title,
                excerpt: live?.excerpt ?? disc.excerpt,
                authorName: live?.authorName ?? disc.authorName,
                upvotesCount: live?.upvotesCount ?? disc.upvotesCount,
                repliesCount: live?.repliesCount ?? disc.repliesCount,
                viewsCount: live?.viewsCount ?? 0,
                isPinned: live?.isPinned ?? false,
                tickers: live?.tickers ?? disc.tickers,
                bullVotes: live?.bullVotes ?? 0,
                neutralVotes: live?.neutralVotes ?? 0,
                bearVotes: live?.bearVotes ?? 0,
                setupTicker: live?.setupTicker,
                setupSide: live?.setupSide,
                setupEntry: live?.setupEntry,
                setupStopLoss: live?.setupStopLoss,
                setupTarget: live?.setupTarget,
                setupTimeframe: live?.setupTimeframe,
                pollQuestion: live?.pollQuestion,
                pollTotalVotes: live?.pollTotalVotes ?? 0,
                quotedReplyAuthor: disc.quotedReplyAuthorName,
                quotedReplyExcerpt: disc.quotedReplyExcerpt,
                quotedReplyIsAccepted: disc.quotedReplyIsAccepted,
                onTap: () => widget.onOpenRef?.call(
                  AppLinkRef(
                    kind: AppLinkKind.communityDiscussion,
                    id: disc.id,
                    title: live?.title ?? disc.title,
                    isPublicContext: true,
                  ),
                ),
              );
            },
          ),
        ] else if (post.quotedDiscussionId != null &&
            post.quotedDiscussionId!.trim().isNotEmpty) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.sm)),
          Builder(
            builder: (ctx) {
              final colors = ctx.ui.colors;
              final String discId = post.quotedDiscussionId!.trim();
              final bool missing =
                  CommunityDiscussionsRepositoryScope.active?.isKnownMissing(
                    discId,
                  ) ==
                  true;
              if (missing) {
                return UiCard(
                  key: ValueKey<String>(
                    'post-shared-discussion-missing-$discId',
                  ),
                  variant: UiCardVariant.outlined,
                  padding: EdgeInsets.all(ctx.sp(theme.spacing.sm)),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        Icons.forum_outlined,
                        size: ctx.sz(15),
                        color: colors.foregroundSubtle,
                      ),
                      UiGap.h(theme.spacing.xs),
                      Expanded(
                        child: Text(
                          'Linked topic discussion is no longer available.',
                          style: ctx.uiText.caption.copyWith(
                            color: colors.foregroundMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }
              return UiCard(
                key: ValueKey<String>('post-shared-discussion-fallback-$discId'),
                variant: UiCardVariant.outlined,
                padding: EdgeInsets.all(ctx.sp(theme.spacing.sm)),
                onTap: widget.onOpenRef == null
                    ? null
                    : () => widget.onOpenRef!(
                        AppLinkRef(
                          kind: AppLinkKind.communityDiscussion,
                          id: discId,
                          title: 'Topic Discussion',
                          isPublicContext: true,
                        ),
                      ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Icon(
                          Icons.forum_outlined,
                          size: ctx.sz(15),
                          color: colors.primary,
                        ),
                        UiGap.h(theme.spacing.xs),
                        Expanded(
                          child: Text(
                            'TOPIC DISCUSSION',
                            style: ctx.uiText.caption.copyWith(
                              color: colors.primary,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                        if (widget.onOpenRef != null)
                          Text(
                            'Join Discussion →',
                            style: ctx.uiText.caption.copyWith(
                              color: colors.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                    if (SupabaseConfig.isConfigured) ...<Widget>[
                      UiGap.v(theme.spacing.xs),
                      UiSkeleton.text(
                        height: ctx.sz(12),
                        lines: 2,
                        spacing: ctx.sp(5),
                      ),
                    ] else ...<Widget>[
                      UiGap.v(theme.spacing.xxs),
                      Text(
                        'Open linked topic discussion to view replies and votes.',
                        style: ctx.uiText.caption.copyWith(
                          color: colors.foregroundMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ],

        // Promoted Discussion link strip (if author promoted this post)
        if (post.promotedDiscussionId != null &&
            post.promotedDiscussionId!.trim().isNotEmpty) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.xs)),
          UiInteractive(
            onTap: () => widget.onOpenRef?.call(
              AppLinkRef(
                kind: AppLinkKind.communityDiscussion,
                id: post.promotedDiscussionId!,
                title: 'Topic Discussion',
                isPublicContext: true,
              ),
            ),
            builder: (_, _) => UiCallout(
              title: 'Promoted to Topic Discussion',
              message: 'Continue the structured Q&A and voting in the Topic forum →',
              intent: UiIntent.primary,
            ),
          ),
        ],

        // Quoted Post (if any)
        if (post.quoted != null) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.sm)),
          if (widget.repository is CommunityRepository)
            _SelectiveQuotedPostCard(
              repository: widget.repository as CommunityRepository,
              quotedPostId: post.quoted!.id,
              onAuthorTap: widget.onAuthorTap,
              onOpenRef: widget.onOpenRef,
              onTagTap: widget.onTagTap,
              fallbackOnTap: widget.onTap,
            )
          else
            const UiEmptyState(
              title: 'Original post unavailable',
              message: 'The original post could not be verified.',
            ),
        ],

        // Ticker Badges & Hashtags (Cleaned & Deduplicated)
        if (widget.showTagsAndTickers &&
            (displayTickers.isNotEmpty || displayTags.isNotEmpty)) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.sm)),
          Wrap(
            spacing: context.sp(theme.spacing.xs),
            runSpacing: context.sp(theme.spacing.xs),
            children: <Widget>[
              for (final ticker in displayTickers)
                UiBadge(
                  label: '\$$ticker',
                  intent: UiIntent.primary,
                  variant: UiBadgeVariant.soft,
                  size: UiSize.xs,
                  onTap: () {
                    if (widget.repository is CommunityRepository) {
                      (widget.repository as CommunityRepository)
                          .recordLinkClick(post.id);
                    }
                    widget.onTagTap?.call('\$$ticker');
                  },
                ),
              for (final tag in displayTags)
                UiBadge(
                  label: '#$tag',
                  intent: UiIntent.info,
                  variant: UiBadgeVariant.outline,
                  size: UiSize.xs,
                  onTap: () {
                    if (widget.repository is CommunityRepository) {
                      (widget.repository as CommunityRepository)
                          .recordLinkClick(post.id);
                    }
                    widget.onTagTap?.call('#$tag');
                  },
                ),
            ],
          ),
        ],

        // Engagement Action Bar
        if (widget.showEngagementBar) ...<Widget>[
          SizedBox(height: context.sp(theme.spacing.xs)),
          CommunityEngagementBar(
            comments: post.comments,
            likes: _likes,
            liked: _liked,
            userReaction: _userReaction,
            reactions: _reactions,
            reposted: _reposted,
            shared: _shared,
            commentsExpanded: _commentsExpanded,
            onReply:
                widget.inlineComments &&
                    widget.repository is CommunityRepository
                ? () {
                    final next = !_commentsExpanded;
                    setState(() => _commentsExpanded = next);
                    if (next) {
                      (widget.repository as CommunityRepository)
                          .ensureCommentsLoaded(post.id);
                    }
                  }
                : widget.onReply ?? widget.onTap,
            onShowReactions: () => CommunityReactionsDialog.show(
              context,
              repository: _resolvedRepository,
              targetId: post.id,
              onAuthorTap: widget.onAuthorTap,
            ),
            onRepost: _handleRepost,
            onLike: _handleLike,
            onReact: _handleReact,
            onShare: () => _handleShare(context),
            onInsights: _isAuthor
                ? () => CommunityPostInsightsSheet.show(
                    context,
                    post: _currentPost,
                    repository: _resolvedRepository,
                  )
                : null,
            showBorder: false,
          ),
          UiReveal(
            child: _commentsExpanded && widget.repository is CommunityRepository
                ? UiInteractive(
                    onTap: () {},
                    builder: (context, _) => Padding(
                      padding: EdgeInsets.only(
                        top: context.sp(theme.spacing.md),
                      ),
                      child: ListenableBuilder(
                        listenable: _resolvedRepository,
                        builder: (context, _) {
                          final viewer =
                              widget.currentUser ??
                              _resolvedRepository.currentAuthor;
                          final bool canReply = post.canUserReply(
                            userId: viewer.id,
                            userHandle: viewer.cleanHandle,
                            isFollowedByAuthor: _resolvedRepository
                                .followerAuthorIds
                                .contains(post.author.id),
                          );
                          return CommunityPostDiscussion(
                            key: ValueKey('discussion-${post.id}'),
                            postId: post.id,
                            comments: _resolvedRepository.commentsForPost(
                              post.id,
                            ),
                            isLoading: _resolvedRepository.isLoadingComments(
                              post.id,
                              expectedCount: post.comments,
                            ),
                            expectedCount: post.comments,
                            currentUser: viewer,
                            repository: _resolvedRepository,
                            postAuthorId: post.author.id,
                            replyAudience: post.replyAudience,
                            canReply: canReply,
                            onAuthorTap: widget.onAuthorTap,
                            onTagTap: widget.onTagTap,
                            onAddComment:
                                (text, {parentCommentId, sentiment}) =>
                                    _resolvedRepository.addComment(
                                      post.id,
                                      text,
                                      author: viewer,
                                      parentId: parentCommentId,
                                      sentiment: sentiment,
                                    ),
                            onLikeComment: (id, {reaction}) =>
                                _resolvedRepository.likeComment(
                                  post.id,
                                  id,
                                  reaction: reaction,
                                ),
                          );
                        },
                      ),
                    ),
                  )
                : null,
          ),
        ],
      ],
    );
  }
}

/// Shimmer loading placeholder skeleton for [CommunityPostCard].
class CommunityPostCardSkeleton extends StatelessWidget {
  const CommunityPostCardSkeleton({
    super.key,
    this.hasMedia = true,
    this.compact = false,
  });

  final bool hasMedia;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;

    return UiCard(
      variant: UiCardVariant.surface,
      padding: EdgeInsets.all(context.sp(theme.spacing.md)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // 1. Author Row Skeleton
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              ClipRRect(
                borderRadius: BorderRadius.circular(context.sz(20)),
                child: UiSkeleton(
                  width: context.sz(40),
                  height: context.sz(40),
                ),
              ),
              UiGap.h(theme.spacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(context.sz(4)),
                          child: UiSkeleton(
                            width: context.sz(110),
                            height: context.sz(14),
                          ),
                        ),
                        UiGap.h(theme.spacing.xxs),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(context.sz(4)),
                          child: UiSkeleton(
                            width: context.sz(14),
                            height: context.sz(14),
                          ),
                        ),
                        UiGap.h(theme.spacing.xs),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(context.sz(4)),
                          child: UiSkeleton(
                            width: context.sz(65),
                            height: context.sz(12),
                          ),
                        ),
                        UiGap.h(theme.spacing.xxs),
                        Text(
                          '·',
                          style: TextStyle(color: colors.foregroundSubtle),
                        ),
                        UiGap.h(theme.spacing.xxs),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(context.sz(4)),
                          child: UiSkeleton(
                            width: context.sz(35),
                            height: context.sz(12),
                          ),
                        ),
                      ],
                    ),
                    UiGap.v(theme.spacing.xxs),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(context.sz(8)),
                      child: UiSkeleton(
                        width: context.sz(75),
                        height: context.sz(16),
                      ),
                    ),
                  ],
                ),
              ),
              ClipRRect(
                borderRadius: BorderRadius.circular(context.sz(12)),
                child: UiSkeleton(
                  width: context.sz(24),
                  height: context.sz(24),
                ),
              ),
            ],
          ),

          UiGap.v(theme.spacing.md),

          // 2. Post Content Text Lines Skeleton
          ClipRRect(
            borderRadius: BorderRadius.circular(context.sz(4)),
            child: UiSkeleton(width: double.infinity, height: context.sz(14)),
          ),
          UiGap.v(theme.spacing.xs),
          ClipRRect(
            borderRadius: BorderRadius.circular(context.sz(4)),
            child: UiSkeleton(width: double.infinity, height: context.sz(13)),
          ),
          UiGap.v(theme.spacing.xs),
          ClipRRect(
            borderRadius: BorderRadius.circular(context.sz(4)),
            child: UiSkeleton(width: context.sz(280), height: context.sz(13)),
          ),

          UiGap.v(theme.spacing.sm),

          // 3. Ticker Tags Row Skeleton
          Row(
            children: <Widget>[
              ClipRRect(
                borderRadius: BorderRadius.circular(context.sz(12)),
                child: UiSkeleton(
                  width: context.sz(56),
                  height: context.sz(22),
                ),
              ),
              UiGap.h(theme.spacing.xs),
              ClipRRect(
                borderRadius: BorderRadius.circular(context.sz(12)),
                child: UiSkeleton(
                  width: context.sz(68),
                  height: context.sz(22),
                ),
              ),
              UiGap.h(theme.spacing.xs),
              ClipRRect(
                borderRadius: BorderRadius.circular(context.sz(12)),
                child: UiSkeleton(
                  width: context.sz(50),
                  height: context.sz(22),
                ),
              ),
            ],
          ),

          if (hasMedia && !compact) ...<Widget>[
            UiGap.v(theme.spacing.md),
            // 4. Trade Setup / Chart Embed Skeleton Box
            Container(
              decoration: BoxDecoration(
                borderRadius: context.radius(theme.radii.md),
                border: Border.all(
                  color: colors.border.withValues(alpha: 0.6),
                  width: theme.borders.hairline,
                ),
              ),
              child: ClipRRect(
                borderRadius: context.radius(theme.radii.md),
                child: Column(
                  children: <Widget>[
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: context.sp(theme.spacing.sm),
                        vertical: context.sp(theme.spacing.xs),
                      ),
                      color: colors.surfaceMuted.withValues(alpha: 0.4),
                      child: Row(
                        children: <Widget>[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(context.sz(4)),
                            child: UiSkeleton(
                              width: context.sz(70),
                              height: context.sz(18),
                            ),
                          ),
                          UiGap.h(theme.spacing.xs),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(context.sz(4)),
                            child: UiSkeleton(
                              width: context.sz(55),
                              height: context.sz(18),
                            ),
                          ),
                          const Spacer(),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(context.sz(4)),
                            child: UiSkeleton(
                              width: context.sz(90),
                              height: context.sz(16),
                            ),
                          ),
                        ],
                      ),
                    ),
                    UiSkeleton(width: double.infinity, height: context.sz(110)),
                  ],
                ),
              ),
            ),
          ],

          UiGap.v(theme.spacing.sm),
          Row(
            children: <Widget>[
              for (final width in [44.0, 40.0, 22.0, 22.0]) ...[
                UiSkeleton(width: context.sz(width), height: context.sz(20)),
                UiGap.h(theme.spacing.sm),
              ],
              const Spacer(),
              UiSkeleton(
                width: context.sz(40),
                height: context.sz(20),
                borderRadius: context.radius(theme.radii.lg),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Threads-style responsive media viewer for post image attachments.
///
/// - 1 image: renders a single crisp full-width rounded frame.
/// - 2+ images: renders a horizontal scrolling carousel with peeking neighbor
///   tiles, subtle index pill, and desktop chevron controls.
class _ThreadsImageCarousel extends StatefulWidget {
  const _ThreadsImageCarousel({required this.imageUrls});

  final List<String> imageUrls;

  @override
  State<_ThreadsImageCarousel> createState() => _ThreadsImageCarouselState();
}

class _ThreadsImageCarouselState extends State<_ThreadsImageCarousel> {
  final ScrollController _scrollController = ScrollController();
  bool _canScrollLeft = false;
  bool _canScrollRight = true;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_syncScrollArrows);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_syncScrollArrows);
    _scrollController.dispose();
    super.dispose();
  }

  void _syncScrollArrows() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final left = pos.pixels > 8;
    final right = pos.pixels < (pos.maxScrollExtent - 8);
    if (left != _canScrollLeft || right != _canScrollRight) {
      setState(() {
        _canScrollLeft = left;
        _canScrollRight = right;
      });
    }
  }

  void _scrollBy(double delta) {
    if (!_scrollController.hasClients) return;
    final target = (_scrollController.offset + delta).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    _scrollController.animateTo(
      target,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final colors = theme.colors;
    final bool isMobile = context.uiRes.isMobile;
    final BorderRadius cardRadius = context.radius(theme.radii.lg);

    if (widget.imageUrls.length == 1) {
      final url = widget.imageUrls.first;
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: isMobile ? 280 : 340),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: cardRadius,
            border: Border.all(
              color: colors.border.withValues(alpha: 0.72),
              width: theme.borders.hairline,
            ),
          ),
          child: ClipRRect(
            borderRadius: cardRadius,
            clipBehavior: Clip.hardEdge,
            child: AspectRatio(
              aspectRatio: 16 / 10,
              child: UiInteractive(
                onTap: () => CommunityImageViewerPage.open(
                  context,
                  imageUrls: widget.imageUrls,
                  initialIndex: 0,
                ),
                builder: (context, _) => UiRemoteImage(
                  url: url,
                  fit: BoxFit.cover,
                  maxWidth: isMobile ? 420 : 620,
                  semanticLabel: 'Post image 1 of 1',
                ),
              ),
            ),
          ),
        ),
      );
    }

    final double height = context.sz(isMobile ? 248 : 288);
    final double gap = context.sp(theme.spacing.xs);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double maxW = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 480;
        final double tileWidth = isMobile
            ? (maxW * 0.76).clamp(180.0, 260.0)
            : (maxW * 0.45).clamp(210.0, 272.0);

        return SizedBox(
          height: height,
          child: Stack(
            children: <Widget>[
              ListView.separated(
                key: const ValueKey<String>('community-image-carousel'),
                controller: _scrollController,
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                itemCount: widget.imageUrls.length,
                separatorBuilder: (_, _) => SizedBox(width: gap),
                itemBuilder: (BuildContext ctx, int index) {
                  return SizedBox(
                    width: tileWidth,
                    height: height,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: cardRadius,
                        border: Border.all(
                          color: colors.border.withValues(alpha: 0.72),
                          width: theme.borders.hairline,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: cardRadius,
                        clipBehavior: Clip.hardEdge,
                        child: Stack(
                          fit: StackFit.expand,
                          children: <Widget>[
                            UiInteractive(
                              onTap: () => CommunityImageViewerPage.open(
                                context,
                                imageUrls: widget.imageUrls,
                                initialIndex: index,
                              ),
                              builder: (context, _) => UiRemoteImage(
                                url: widget.imageUrls[index],
                                fit: BoxFit.cover,
                                maxWidth: tileWidth,
                                semanticLabel:
                                    'Post image ${index + 1} of ${widget.imageUrls.length}',
                              ),
                            ),
                            Positioned(
                              top: 8,
                              right: 8,
                              child: IgnorePointer(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.surface.withValues(
                                      alpha: 0.84,
                                    ),
                                    borderRadius: ctx.radius(theme.radii.pill),
                                    border: Border.all(
                                      color: colors.border.withValues(
                                        alpha: 0.6,
                                      ),
                                      width: theme.borders.hairline,
                                    ),
                                  ),
                                  child: Text(
                                    '${index + 1}/${widget.imageUrls.length}',
                                    style: ctx.uiText.caption.copyWith(
                                      fontSize: ctx.fs(10.5),
                                      fontWeight: FontWeight.w700,
                                      color: colors.foreground,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
              if (!isMobile && _canScrollLeft)
                Positioned(
                  left: 8,
                  top: (height - 36) / 2,
                  child: _carouselScrollButton(
                    context,
                    theme,
                    icon: Icons.chevron_left_rounded,
                    tooltip: 'Previous image',
                    onTap: () => _scrollBy(-(tileWidth + gap)),
                  ),
                ),
              if (!isMobile && _canScrollRight)
                Positioned(
                  right: 8,
                  top: (height - 36) / 2,
                  child: _carouselScrollButton(
                    context,
                    theme,
                    icon: Icons.chevron_right_rounded,
                    tooltip: 'Next image',
                    onTap: () => _scrollBy(tileWidth + gap),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _carouselScrollButton(
    BuildContext context,
    UiTheme theme, {
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Material(
      color: theme.colors.surface.withValues(alpha: 0.9),
      shape: CircleBorder(
        side: BorderSide(color: theme.colors.border.withValues(alpha: 0.85)),
      ),
      elevation: 2,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Tooltip(
          message: tooltip,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(
              icon,
              size: 20,
              color: theme.colors.foreground,
            ),
          ),
        ),
      ),
    );
  }
}

/// Selectively listens to [CommunityRepository] for a single quoted post so
/// unrelated repository updates do not rebuild every quoted card on scroll.
class _SelectiveQuotedPostCard extends StatefulWidget {
  const _SelectiveQuotedPostCard({
    required this.repository,
    required this.quotedPostId,
    this.onAuthorTap,
    this.onOpenRef,
    this.onTagTap,
    this.fallbackOnTap,
  });

  final CommunityRepository repository;
  final String quotedPostId;
  final ValueChanged<CommunityAuthor>? onAuthorTap;
  final ValueChanged<AppLinkRef>? onOpenRef;
  final ValueChanged<String>? onTagTap;
  final VoidCallback? fallbackOnTap;

  @override
  State<_SelectiveQuotedPostCard> createState() =>
      _SelectiveQuotedPostCardState();
}

class _SelectiveQuotedPostCardState extends State<_SelectiveQuotedPostCard> {
  CommunityPost? _original;

  @override
  void initState() {
    super.initState();
    _original = widget.repository.loadPostById(widget.quotedPostId);
    widget.repository.addListener(_onRepoChanged);
  }

  @override
  void didUpdateWidget(covariant _SelectiveQuotedPostCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      oldWidget.repository.removeListener(_onRepoChanged);
      widget.repository.addListener(_onRepoChanged);
    }
    if (oldWidget.repository != widget.repository ||
        oldWidget.quotedPostId != widget.quotedPostId) {
      _original = widget.repository.loadPostById(widget.quotedPostId);
    }
  }

  @override
  void dispose() {
    widget.repository.removeListener(_onRepoChanged);
    super.dispose();
  }

  void _onRepoChanged() {
    if (!mounted) return;
    final CommunityPost? next = widget.repository.loadPostById(
      widget.quotedPostId,
    );
    if (identical(next, _original)) return;
    if (next != null &&
        _original != null &&
        next.id == _original!.id &&
        next.isPublic == _original!.isPublic &&
        next.body == _original!.body &&
        next.author.displayName == _original!.author.displayName &&
        next.author.avatarUrl == _original!.author.avatarUrl) {
      return;
    }
    setState(() => _original = next);
  }

  @override
  Widget build(BuildContext context) {
    final CommunityPost? original = _original;
    if (original == null || !original.isPublic) {
      return const UiEmptyState(
        title: 'Original post unavailable',
        message: 'The original post is private or has been removed.',
      );
    }
    return CommunityQuoteCard(
      post: original,
      onAuthorTap: widget.onAuthorTap,
      onOpenRef: widget.onOpenRef,
      onTagTap: widget.onTagTap,
      onTap: widget.onOpenRef != null
          ? () => widget.onOpenRef!(
              AppLinkRef(
                kind: AppLinkKind.communityPost,
                id: original.id,
                title: 'Post by @${original.author.handle}',
                isPublicContext: true,
              ),
            )
          : widget.fallbackOnTap,
    );
  }
}
