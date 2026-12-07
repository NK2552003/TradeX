import 'dart:async';
import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/data/community_discussions_repository.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_discussion_composer.dart';

/// GitHub Discussions-style board usable both globally and scoped inside a
/// specific Topic Hub ([topicSlug]), with Topic/Category/Status/Sort filters,
/// bookmarks, quick emoji counts, and an Admin Moderation Reports Queue.
class CommunityDiscussionsBoardView extends StatefulWidget {
  const CommunityDiscussionsBoardView({
    super.key,
    required this.discussionsRepo,
    required this.communityRepo,
    required this.currentUser,
    this.topicSlug,
    this.topicName,
    this.embedInParentScroll = false,
    required this.onOpenDiscussion,
    this.onShareDiscussionToFeed,
    this.onTopicTap,
    this.onTagTap,
  });

  final CommunityDiscussionsRepository discussionsRepo;
  final CommunityRepository communityRepo;
  final CommunityAuthor currentUser;
  final String? topicSlug;
  final String? topicName;
  final bool embedInParentScroll;
  final ValueChanged<CommunityDiscussion> onOpenDiscussion;
  final ValueChanged<CommunityDiscussionSummary>? onShareDiscussionToFeed;
  final ValueChanged<String>? onTopicTap;
  final ValueChanged<String>? onTagTap;

  @override
  State<CommunityDiscussionsBoardView> createState() =>
      _CommunityDiscussionsBoardViewState();
}

class _CommunityDiscussionsBoardViewState
    extends State<CommunityDiscussionsBoardView> {
  Timer? _debounce;
  String? _selectedTopicSlug;
  CommunityDiscussionCategory? _selectedCategory;
  CommunityDiscussionFilterMode _filter = CommunityDiscussionFilterMode.all;
  CommunityDiscussionSort _sort = CommunityDiscussionSort.hot;
  String _searchQuery = '';
  bool _loadingMore = false;

  bool get _isAdmin => widget.currentUser.userRole == UserRole.userAdmin;
  String? get _effectiveTopicSlug => widget.topicSlug ?? _selectedTopicSlug;

  @override
  void initState() {
    super.initState();
    widget.discussionsRepo.addListener(_onRepoUpdate);
    _fetch(force: false);
    if (_isAdmin) {
      unawaited(widget.discussionsRepo.loadAdminReports(isAdmin: true));
    }
  }

  @override
  void didUpdateWidget(covariant CommunityDiscussionsBoardView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.discussionsRepo != widget.discussionsRepo) {
      oldWidget.discussionsRepo.removeListener(_onRepoUpdate);
      widget.discussionsRepo.addListener(_onRepoUpdate);
    }
    if (oldWidget.topicSlug != widget.topicSlug) {
      _fetch(force: false);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.discussionsRepo.removeListener(_onRepoUpdate);
    super.dispose();
  }

  void _onRepoUpdate() {
    if (mounted) setState(() {});
  }

  void _fetch({bool force = false, int offset = 0}) {
    unawaited(
      widget.discussionsRepo.loadDiscussions(
        topicSlug: _effectiveTopicSlug,
        category: _selectedCategory,
        filter: _filter,
        query: _searchQuery.isEmpty ? null : _searchQuery,
        sort: _sort,
        offset: offset,
        force: force,
      ),
    );
  }

  void _onSearchChanged(String val) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 240), () {
      if (!mounted) return;
      setState(() => _searchQuery = val.trim());
      _fetch(force: false);
    });
  }

  Future<void> _openNewDiscussion() async {
    final created = await CommunityDiscussionComposer.show(
      context,
      discussionsRepo: widget.discussionsRepo,
      communityRepo: widget.communityRepo,
      author: widget.currentUser,
      initialTopicSlug: _effectiveTopicSlug,
      initialCategory: _selectedCategory ?? CommunityDiscussionCategory.qa,
    );
    if (created != null && mounted) {
      UiToast.show(
        context,
        title: 'Discussion #${created.discussionNumber} started',
        intent: UiIntent.success,
      );
      widget.onOpenDiscussion(created);
    }
  }

  Future<void> _openAdminReportsQueue() async {
    if (!_isAdmin) return;
    await widget.discussionsRepo.loadAdminReports(isAdmin: true);
    if (!mounted) return;
    await UiDialog.show<void>(
      context,
      maxWidth: 620,
      child: _AdminDiscussionReportsDialog(
        discussionsRepo: widget.discussionsRepo,
        onOpenDiscussion: (disc) {
          Navigator.of(context).pop();
          widget.onOpenDiscussion(disc);
        },
      ),
    );
  }

  Future<void> _loadMore(int currentCount) async {
    if (_loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      await widget.discussionsRepo.loadDiscussions(
        topicSlug: _effectiveTopicSlug,
        category: _selectedCategory,
        filter: _filter,
        query: _searchQuery.isEmpty ? null : _searchQuery,
        sort: _sort,
        offset: currentCount,
        force: true,
      );
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  String _excerptOf(String body) {
    final compact = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    return compact.length > 150 ? '${compact.substring(0, 147)}…' : compact;
  }

  bool get _hasActiveFilters =>
      _selectedTopicSlug != null ||
      _selectedCategory != null ||
      _filter != CommunityDiscussionFilterMode.all ||
      _searchQuery.isNotEmpty;

  void _resetFilters() {
    _debounce?.cancel();
    setState(() {
      _selectedTopicSlug = null;
      _selectedCategory = null;
      _filter = CommunityDiscussionFilterMode.all;
      _searchQuery = '';
    });
    _fetch(force: false);
  }

  Widget _buildCategoryStrip(BuildContext context, UiTheme theme) {
    final bool isMobile = context.uiRes.isMobile;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: <Widget>[
          UiBadge(
            key: const ValueKey<String>('discussion-filter-cat-all'),
            label: 'All',
            size: isMobile ? UiSize.md : UiSize.sm,
            intent: _selectedCategory == null
                ? UiIntent.primary
                : UiIntent.neutral,
            variant: _selectedCategory == null
                ? UiBadgeVariant.solid
                : UiBadgeVariant.soft,
            onTap: () {
              setState(() => _selectedCategory = null);
              _fetch(force: false);
            },
          ),
          for (final cat in CommunityDiscussionCategory.values) ...<Widget>[
            UiGap.h(theme.spacing.xs),
            UiBadge(
              key: ValueKey<String>('discussion-filter-cat-${cat.slug}'),
              label: '${cat.emoji} ${cat.shortLabel}',
              size: isMobile ? UiSize.md : UiSize.sm,
              intent: _selectedCategory == cat
                  ? UiIntent.primary
                  : UiIntent.neutral,
              variant: _selectedCategory == cat
                  ? UiBadgeVariant.solid
                  : UiBadgeVariant.soft,
              onTap: () {
                setState(() => _selectedCategory = cat);
                _fetch(force: false);
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTopicSelect({
    required List<CommunityTopic> topics,
    required bool expand,
    double? minWidth,
  }) => UiSelect<String>(
    value: _selectedTopicSlug ?? '_all',
    leadingIcon: Icons.tag_rounded,
    size: UiSize.sm,
    expand: expand,
    minWidth: expand ? null : (minWidth ?? 138),
    searchable: true,
    options: <UiOption<String>>[
      const UiOption<String>(value: '_all', label: 'All topics'),
      for (final t in topics)
        UiOption<String>(value: t.slug, label: '${t.emoji} ${t.name}'),
    ],
    onChanged: (slug) {
      setState(() => _selectedTopicSlug = slug == '_all' ? null : slug);
      _fetch(force: false);
    },
  );

  Widget _buildStatusSelect({
    required List<CommunityDiscussionFilterMode> filterModes,
    required bool expand,
    double? minWidth,
  }) => UiSelect<CommunityDiscussionFilterMode>(
    value: filterModes.contains(_filter)
        ? _filter
        : CommunityDiscussionFilterMode.all,
    leadingIcon: Icons.filter_list_rounded,
    size: UiSize.sm,
    expand: expand,
    minWidth: expand ? null : (minWidth ?? 136),
    options: <UiOption<CommunityDiscussionFilterMode>>[
      for (final mode in filterModes)
        UiOption<CommunityDiscussionFilterMode>(
          value: mode,
          label: mode.label,
        ),
    ],
    onChanged: (mode) {
      setState(() => _filter = mode);
      _fetch(force: false);
    },
  );

  Widget _buildSortSelect({required bool expand, double? minWidth}) =>
      UiSelect<CommunityDiscussionSort>(
        value: _sort,
        leadingIcon: Icons.swap_vert_rounded,
        size: UiSize.sm,
        expand: expand,
        minWidth: expand ? null : (minWidth ?? 120),
        options: <UiOption<CommunityDiscussionSort>>[
          for (final s in CommunityDiscussionSort.values)
            UiOption<CommunityDiscussionSort>(value: s, label: s.label),
        ],
        onChanged: (s) {
          setState(() => _sort = s);
          _fetch(force: false);
        },
      );

  Widget _buildCountAndReset(
    BuildContext context,
    UiTheme theme,
    UiColors colors,
    int count,
  ) {
    final String label =
        '$count ${count == 1 ? 'discussion' : 'discussions'}';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          label,
          style: context.uiText.caption.copyWith(
            color: colors.foregroundSubtle,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
        if (_hasActiveFilters) ...<Widget>[
          UiGap.h(theme.spacing.xs),
          UiButton(
            key: const ValueKey<String>('discussions-reset-filters-btn'),
            label: 'Reset',
            size: UiSize.xs,
            variant: UiVariant.ghost,
            intent: UiIntent.primary,
            rounded: true,
            onPressed: _resetFilters,
          ),
        ],
      ],
    );
  }

  Widget _buildResponsiveHeaderAndToolbar({
    required BuildContext context,
    required UiTheme theme,
    required UiColors colors,
    required List<CommunityTopic> topics,
    required List<CommunityDiscussionFilterMode> filterModes,
    required int count,
    required int openReports,
  }) {
    final bool isGlobal = widget.topicSlug == null;
    final bool showTopicPicker = isGlobal && topics.isNotEmpty;
    final UiResponsive res = context.uiRes;

    final Widget searchField = UiSearchField(
      value: _searchQuery,
      size: res.isMobile ? UiSize.md : UiSize.sm,
      hintText: widget.topicName != null
          ? 'Search ${widget.topicName} discussions…'
          : 'Search discussions, #tags, \$tickers…',
      onChanged: _onSearchChanged,
      onSubmitted: (val) {
        _debounce?.cancel();
        setState(() => _searchQuery = val.trim());
        _fetch(force: false);
      },
    );

    final Widget? adminQueueButton = _isAdmin
        ? UiButton(
            key: const ValueKey<String>('admin-mod-queue-button'),
            label: openReports > 0 ? 'Mod Queue ($openReports)' : 'Mod Queue',
            leadingIcon: Icons.admin_panel_settings_outlined,
            size: UiSize.sm,
            rounded: true,
            intent: openReports > 0 ? UiIntent.warning : UiIntent.neutral,
            variant: openReports > 0 ? UiVariant.soft : UiVariant.outline,
            onPressed: _openAdminReportsQueue,
          )
        : null;

    Widget buildSectionHeading({Widget? trailingCta}) => Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Container(
          width: context.sz(38),
          height: context.sz(38),
          decoration: BoxDecoration(
            color: colors.surfaceMuted,
            borderRadius: context.radius(theme.radii.md),
            border: Border.all(
              color: colors.border.withValues(alpha: 0.75),
              width: theme.borders.hairline,
            ),
          ),
          alignment: Alignment.center,
          child: Icon(
            Icons.forum_outlined,
            size: context.sz(19),
            color: colors.foreground,
          ),
        ),
        UiGap.h(theme.spacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                'Community Discussions',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.uiText.heading.copyWith(
                  color: colors.foreground,
                ),
              ),
              SizedBox(height: context.sp(2)),
              Text(
                'Structured Q&A, trade theses, polls, strategy reviews, and macro debates',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: context.uiText.caption.copyWith(
                  color: colors.foregroundMuted,
                ),
              ),
            ],
          ),
        ),
        if (adminQueueButton != null) ...<Widget>[
          UiGap.h(theme.spacing.xs),
          adminQueueButton,
        ],
        if (trailingCta != null) ...<Widget>[
          UiGap.h(theme.spacing.xs),
          trailingCta,
        ],
      ],
    );

    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints constraints) {
        final double width = constraints.maxWidth;
        final bool isMobileLayout = res.isMobile || width < 560;
        final bool isTabletLayout =
            !isMobileLayout && (res.isTablet || width < 820);

        // ── 1. MOBILE LAYOUT (< 560px) ───────────────────────────────────────
        // Clean, thumb-friendly & Appearance-driven: no duplicate giant heading
        // (floating AppTopBar already shows "Discussions"), height-aligned
        // Search + New button on one row, smooth horizontal category pills,
        // and flush edge-to-edge dropdown rows with zero awkward orphans.
        if (isMobileLayout) {
          final double fieldHeight = UiSize.md.fieldHeight(ctx);
          final Widget mobileCta = UiButton(
            key: const ValueKey<String>('start-discussion-cta'),
            label: 'New',
            leadingIcon: Icons.add_comment_outlined,
            tooltip: 'New Discussion',
            variant: UiVariant.primary,
            size: UiSize.md,
            rounded: true,
            style: UiButtonStyle(height: fieldHeight),
            onPressed: _openNewDiscussion,
          );
          return Column(
            key: const ValueKey<String>('discussions-toolbar-mobile'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (isGlobal && adminQueueButton != null) ...<Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        'Q&A, theses, polls & peer reviews',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ctx.uiText.caption.copyWith(
                          color: colors.foregroundMuted,
                        ),
                      ),
                    ),
                    UiGap.h(theme.spacing.xs),
                    adminQueueButton,
                  ],
                ),
                UiGap.v(theme.spacing.xs),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  Expanded(child: searchField),
                  UiGap.h(theme.spacing.xs),
                  mobileCta,
                ],
              ),
              UiGap.v(theme.spacing.sm),
              _buildCategoryStrip(ctx, theme),
              UiGap.v(theme.spacing.sm),
              if (showTopicPicker) ...<Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _buildTopicSelect(topics: topics, expand: true),
                    ),
                    UiGap.h(theme.spacing.xs),
                    Expanded(
                      child: _buildStatusSelect(
                        filterModes: filterModes,
                        expand: true,
                      ),
                    ),
                  ],
                ),
                UiGap.v(theme.spacing.xs),
                Row(
                  children: <Widget>[
                    Expanded(child: _buildSortSelect(expand: true)),
                    UiGap.h(theme.spacing.sm),
                    _buildCountAndReset(ctx, theme, colors, count),
                  ],
                ),
              ] else ...<Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _buildStatusSelect(
                        filterModes: filterModes,
                        expand: true,
                      ),
                    ),
                    UiGap.h(theme.spacing.xs),
                    Expanded(child: _buildSortSelect(expand: true)),
                  ],
                ),
                UiGap.v(theme.spacing.xs),
                Align(
                  alignment: Alignment.centerRight,
                  child: _buildCountAndReset(ctx, theme, colors, count),
                ),
              ],
            ],
          );
        }

        // ── 2. TABLET LAYOUT (560px–819px or tablet dock) ────────────────────
        if (isTabletLayout) {
          final Widget tabletCta = UiButton(
            key: const ValueKey<String>('start-discussion-cta'),
            label: 'New Discussion',
            leadingIcon: Icons.add_comment_outlined,
            variant: UiVariant.primary,
            size: UiSize.sm,
            rounded: true,
            onPressed: _openNewDiscussion,
          );
          return Column(
            key: const ValueKey<String>('discussions-toolbar-tablet'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (isGlobal) ...<Widget>[
                buildSectionHeading(),
                UiGap.v(theme.spacing.md),
              ],
              UiCard(
                variant: UiCardVariant.outlined,
                padding: EdgeInsets.all(ctx.sp(theme.spacing.sm)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(child: searchField),
                        UiGap.h(theme.spacing.sm),
                        tabletCta,
                      ],
                    ),
                    UiGap.v(theme.spacing.sm),
                    _buildCategoryStrip(ctx, theme),
                    UiGap.v(theme.spacing.sm),
                    Divider(
                      height: 1,
                      thickness: theme.borders.hairline,
                      color: colors.border.withValues(alpha: 0.6),
                    ),
                    UiGap.v(theme.spacing.sm),
                    Row(
                      children: <Widget>[
                        if (showTopicPicker) ...<Widget>[
                          Expanded(
                            child: _buildTopicSelect(
                              topics: topics,
                              expand: true,
                            ),
                          ),
                          UiGap.h(theme.spacing.xs),
                        ],
                        Expanded(
                          child: _buildStatusSelect(
                            filterModes: filterModes,
                            expand: true,
                          ),
                        ),
                        UiGap.h(theme.spacing.xs),
                        Expanded(child: _buildSortSelect(expand: true)),
                        UiGap.h(theme.spacing.sm),
                        _buildCountAndReset(ctx, theme, colors, count),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );
        }

        // ── 3. DESKTOP LAYOUT (>= 820px) ─────────────────────────────────────
        // Unified framed command bar: CTA promoted into the header on the
        // global board, inline Search + aligned dropdowns on Row 1, and
        // Category pills + tabular count / Reset cleanly anchored on Row 2.
        final Widget desktopCta = UiButton(
          key: const ValueKey<String>('start-discussion-cta'),
          label: 'New Discussion',
          leadingIcon: Icons.add_comment_outlined,
          variant: UiVariant.primary,
          size: UiSize.sm,
          rounded: true,
          onPressed: _openNewDiscussion,
        );
        final bool inlineControls = width >= (showTopicPicker ? 820 : 680);

        return Column(
          key: const ValueKey<String>('discussions-toolbar-desktop'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (isGlobal) ...<Widget>[
              buildSectionHeading(trailingCta: desktopCta),
              UiGap.v(theme.spacing.md),
            ],
            UiCard(
              variant: UiCardVariant.outlined,
              padding: EdgeInsets.all(ctx.sp(theme.spacing.sm) + 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (inlineControls)
                    Row(
                      children: <Widget>[
                        Expanded(child: searchField),
                        UiGap.h(theme.spacing.sm),
                        if (showTopicPicker) ...<Widget>[
                          _buildTopicSelect(
                            topics: topics,
                            expand: false,
                            minWidth: 132,
                          ),
                          UiGap.h(theme.spacing.xs),
                        ],
                        _buildStatusSelect(
                          filterModes: filterModes,
                          expand: false,
                          minWidth: 136,
                        ),
                        UiGap.h(theme.spacing.xs),
                        _buildSortSelect(expand: false, minWidth: 112),
                        if (!isGlobal) ...<Widget>[
                          UiGap.h(theme.spacing.sm),
                          desktopCta,
                        ],
                      ],
                    )
                  else ...<Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(child: searchField),
                        if (!isGlobal) ...<Widget>[
                          UiGap.h(theme.spacing.sm),
                          desktopCta,
                        ],
                      ],
                    ),
                    UiGap.v(theme.spacing.sm),
                    Row(
                      children: <Widget>[
                        if (showTopicPicker) ...<Widget>[
                          Expanded(
                            child: _buildTopicSelect(
                              topics: topics,
                              expand: true,
                            ),
                          ),
                          UiGap.h(theme.spacing.xs),
                        ],
                        Expanded(
                          child: _buildStatusSelect(
                            filterModes: filterModes,
                            expand: true,
                          ),
                        ),
                        UiGap.h(theme.spacing.xs),
                        Expanded(child: _buildSortSelect(expand: true)),
                      ],
                    ),
                  ],
                  UiGap.v(theme.spacing.sm),
                  Divider(
                    height: 1,
                    thickness: theme.borders.hairline,
                    color: colors.border.withValues(alpha: 0.6),
                  ),
                  UiGap.v(theme.spacing.sm),
                  Row(
                    children: <Widget>[
                      Expanded(child: _buildCategoryStrip(ctx, theme)),
                      UiGap.h(theme.spacing.sm),
                      _buildCountAndReset(ctx, theme, colors, count),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final topics = widget.communityRepo.topics;
    final filterModes = CommunityDiscussionFilterMode.values
        .where((m) => !m.adminOnly || _isAdmin)
        .toList(growable: false);
    final items = widget.discussionsRepo.cachedDiscussions(
      topicSlug: _effectiveTopicSlug,
      category: _selectedCategory,
      filter: _filter,
      query: _searchQuery.isEmpty ? null : _searchQuery,
      sort: _sort,
      currentUserId: widget.currentUser.id,
    );
    final isLoading = widget.discussionsRepo.isLoading && items.isEmpty;
    final lastError = widget.discussionsRepo.lastError;
    final hasMore = widget.discussionsRepo.hasMoreFor(
      topicSlug: _effectiveTopicSlug,
      category: _selectedCategory,
      filter: _filter,
      query: _searchQuery.isEmpty ? null : _searchQuery,
      sort: _sort,
    );
    final openReports = widget.discussionsRepo.openReportsCount;

    final children = <Widget>[
      _buildResponsiveHeaderAndToolbar(
        context: context,
        theme: theme,
        colors: colors,
        topics: topics,
        filterModes: filterModes,
        count: items.length,
        openReports: openReports,
      ),
      UiGap.v(theme.spacing.md),
      if (lastError != null) ...<Widget>[
        UiCallout(
          title: 'Sync notice',
          message: lastError,
          intent: UiIntent.warning,
          action: UiButton(
            label: 'Retry',
            size: UiSize.sm,
            variant: UiVariant.outline,
            rounded: true,
            onPressed: () => _fetch(force: true),
          ),
        ),
        UiGap.v(theme.spacing.sm),
      ],
      if (isLoading)
        Column(
          children: <Widget>[
            for (int i = 0; i < 3; i++) ...<Widget>[
              const UiSkeleton(height: 112),
              UiGap.v(theme.spacing.sm),
            ],
          ],
        )
      else if (items.isEmpty)
        UiEmptyState(
          icon: Icons.forum_outlined,
          title: widget.topicName != null
              ? 'No discussions in ${widget.topicName} yet'
              : 'No matching discussions',
          message:
              'Start a Q&A, trade thesis, live poll, strategy peer review, or macro debate — and share it to the feed to bring traders in.',
          action: UiButton(
            label: 'Start a Discussion',
            variant: UiVariant.primary,
            size: context.uiRes.isMobile ? UiSize.md : UiSize.sm,
            rounded: true,
            leadingIcon: Icons.add_comment_outlined,
            onPressed: _openNewDiscussion,
          ),
        )
      else ...<Widget>[
        for (final disc in items) ...<Widget>[
          AppDiscussionRowCard(
            key: ValueKey<String>('discussion-row-${disc.id}'),
            discussionNumber: disc.discussionNumber,
            title: disc.title,
            excerpt: _excerptOf(disc.body),
            topicLabel: '${disc.topicEmoji} ${disc.topicName}',
            categoryLabel: disc.category.shortLabel,
            categoryEmoji: disc.category.emoji,
            categoryIntent: disc.category.intent,
            statusLabel: disc.status.label,
            statusIcon: disc.status.icon,
            statusIntent: disc.status.intent,
            authorName: disc.author.displayName,
            authorHandle: disc.author.displayHandle,
            authorAvatarUrl: disc.author.avatarUrl,
            authorVerified: disc.author.verified,
            authorVerifiedColor: disc.author.verifiedColor(theme),
            relativeTime: AppTokens.relativeTime(disc.lastActivityAt),
            upvotesCount: disc.upvotesCount,
            hasUpvoted: disc.hasUpvoted,
            repliesCount: disc.repliesCount,
            sharesCount: disc.sharesCount,
            viewsCount: disc.viewsCount,
            bookmarksCount: disc.bookmarksCount,
            isBookmarked: disc.isBookmarked,
            isPinned: disc.isPinned,
            isAnswered: disc.isAnswered,
            hasPoll: disc.poll != null,
            hasTradeSetup: disc.tradeSetup != null,
            isHiddenByModeration: disc.isHiddenByModeration,
            reactions: disc.reactions,
            tickers: disc.tickers,
            tags: disc.tags,
            onTap: () => widget.onOpenDiscussion(disc),
            onUpvote: () =>
                unawaited(widget.discussionsRepo.toggleDiscussionUpvote(disc.id)),
            onBookmark: () =>
                unawaited(widget.discussionsRepo.toggleBookmark(disc.id)),
            onShareToFeed: widget.onShareDiscussionToFeed == null
                ? null
                : () => widget.onShareDiscussionToFeed!(disc.toSummary()),
            onTopicTap: widget.onTopicTap == null
                ? null
                : () => widget.onTopicTap!(disc.topicName),
            onTagTap: widget.onTagTap,
          ),
          UiGap.v(theme.spacing.sm),
        ],
        if (hasMore)
          Center(
            child: UiButton(
              label: _loadingMore ? 'Loading…' : 'Load more discussions',
              variant: UiVariant.outline,
              size: UiSize.sm,
              rounded: true,
              loading: _loadingMore,
              onPressed: _loadingMore ? null : () => _loadMore(items.length),
            ),
          ),
      ],
    ];

    if (widget.embedInParentScroll) {
      return Padding(
        padding: EdgeInsets.all(context.sp(theme.spacing.md)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      );
    }

    final double topInset =
        MediaQuery.paddingOf(context).top +
        context.sp(
          context.uiRes.usesDockShell ? theme.spacing.sm : theme.spacing.md,
        );
    final double dockInset = AppMobileDockMetrics.bottomClearance(context);
    final double hPad = context.sp(
      context.uiRes.isMobile ? theme.spacing.sm + 4 : theme.spacing.md,
    );
    return ListView(
      padding: EdgeInsets.fromLTRB(
        hPad,
        topInset,
        hPad,
        context.sp(theme.spacing.md) + dockInset,
      ),
      children: children,
    );
  }
}

class _AdminDiscussionReportsDialog extends StatefulWidget {
  const _AdminDiscussionReportsDialog({
    required this.discussionsRepo,
    required this.onOpenDiscussion,
  });

  final CommunityDiscussionsRepository discussionsRepo;
  final ValueChanged<CommunityDiscussion> onOpenDiscussion;

  @override
  State<_AdminDiscussionReportsDialog> createState() =>
      _AdminDiscussionReportsDialogState();
}

class _AdminDiscussionReportsDialogState
    extends State<_AdminDiscussionReportsDialog> {
  @override
  void initState() {
    super.initState();
    widget.discussionsRepo.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.discussionsRepo.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final reports = widget.discussionsRepo.adminReports
        .where((r) => r.isOpen)
        .toList(growable: false);

    return UiDialog(
      title: 'Discussion Moderation Queue',
      description: 'Review user-reported threads and replies with audit logging.',
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 420),
        child: reports.isEmpty
            ? const UiEmptyState(
                icon: Icons.verified_user_outlined,
                title: 'Queue is clear',
                message: 'No open discussion reports waiting for moderation.',
              )
            : SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (final rep in reports) ...<Widget>[
                      UiCard(
                        variant: UiCardVariant.outlined,
                        padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Wrap(
                              spacing: context.sp(theme.spacing.xs),
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: <Widget>[
                                UiBadge(
                                  label: rep.reason.label,
                                  intent: UiIntent.warning,
                                  variant: UiBadgeVariant.soft,
                                  size: UiSize.xs,
                                ),
                                Text(
                                  'by @${rep.reporterHandle} · ${AppTokens.relativeTime(rep.createdAt)}',
                                  style: context.uiText.caption.copyWith(
                                    color: colors.foregroundSubtle,
                                  ),
                                ),
                              ],
                            ),
                            if (rep.discussionTitle != null) ...<Widget>[
                              UiGap.v(theme.spacing.xxs),
                              Text(
                                rep.discussionTitle!,
                                style: context.uiText.bodyStrong,
                              ),
                            ],
                            if (rep.details != null &&
                                rep.details!.isNotEmpty) ...<Widget>[
                              UiGap.v(theme.spacing.xxs),
                              Text(
                                rep.details!,
                                style: context.uiText.caption.copyWith(
                                  color: colors.foregroundMuted,
                                ),
                              ),
                            ],
                            UiGap.v(theme.spacing.xs),
                            Wrap(
                              spacing: context.sp(theme.spacing.xs),
                              runSpacing: context.sp(theme.spacing.xs),
                              children: <Widget>[
                                if (rep.discussionId != null &&
                                    widget.discussionsRepo
                                            .findById(rep.discussionId!) !=
                                        null)
                                  UiButton(
                                    label: 'Open Thread',
                                    size: UiSize.xs,
                                    variant: UiVariant.outline,
                                    rounded: true,
                                    onPressed: () => widget.onOpenDiscussion(
                                      widget.discussionsRepo
                                          .findById(rep.discussionId!)!,
                                    ),
                                  ),
                                UiButton(
                                  label: 'Dismiss',
                                  size: UiSize.xs,
                                  variant: UiVariant.ghost,
                                  rounded: true,
                                  onPressed: () => unawaited(
                                    widget.discussionsRepo.adminResolveReport(
                                      reportId: rep.id,
                                      status: 'dismissed',
                                      isAdmin: true,
                                    ),
                                  ),
                                ),
                                UiButton(
                                  label: 'Resolve & Hide',
                                  size: UiSize.xs,
                                  variant: UiVariant.outline,
                                  intent: UiIntent.danger,
                                  rounded: true,
                                  onPressed: () async {
                                    if (rep.replyId != null &&
                                        rep.discussionId != null) {
                                      await widget.discussionsRepo
                                          .adminModerateReply(
                                            discussionId: rep.discussionId!,
                                            replyId: rep.replyId!,
                                            moderationStatus:
                                                CommunityDiscussionModerationStatus
                                                    .removed,
                                            isAdmin: true,
                                          );
                                    } else if (rep.discussionId != null) {
                                      await widget.discussionsRepo
                                          .adminModerateDiscussion(
                                            discussionId: rep.discussionId!,
                                            moderationStatus:
                                                CommunityDiscussionModerationStatus
                                                    .removed,
                                            moderationNote:
                                                'Hidden after moderation review.',
                                            isAdmin: true,
                                          );
                                    }
                                    await widget.discussionsRepo
                                        .adminResolveReport(
                                          reportId: rep.id,
                                          status: 'resolved',
                                          resolutionNote:
                                              'Content hidden by moderator.',
                                          isAdmin: true,
                                        );
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      UiGap.v(theme.spacing.xs),
                    ],
                  ],
                ),
              ),
      ),
      actions: <Widget>[
        UiButton(
          label: 'Close',
          variant: UiVariant.primary,
          size: UiSize.sm,
          rounded: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
