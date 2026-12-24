import 'dart:async';
import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/data/community_discussions_repository.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_create_topic_dialog.dart';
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
    this.pageSize = CommunityDiscussionsRepository.defaultPageSize,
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
  final int pageSize;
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
  final ScrollController _scrollController = ScrollController();
  Timer? _debounce;
  String? _selectedTopicSlug;
  CommunityDiscussionCategory? _selectedCategory;
  CommunityDiscussionFilterMode _filter = CommunityDiscussionFilterMode.all;
  CommunityDiscussionSort _sort = CommunityDiscussionSort.hot;
  String _searchQuery = '';
  int _currentPage = 0;
  bool _loadingPage = false;
  int _fetchGeneration = 0;

  int get _effectivePageSize => widget.pageSize.clamp(1, 49);
  bool get _isAdmin => widget.currentUser.userRole == UserRole.userAdmin;
  String? get _effectiveTopicSlug => widget.topicSlug ?? _selectedTopicSlug;

  @override
  void initState() {
    super.initState();
    widget.discussionsRepo.addListener(_onRepoUpdate);
    widget.communityRepo.addListener(_onRepoUpdate);
    _fetch(force: false, allowSetState: false);
    if (_isAdmin) {
      unawaited(widget.discussionsRepo.loadAdminReports(isAdmin: true));
    }
  }

  @override
  void didUpdateWidget(covariant CommunityDiscussionsBoardView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.discussionsRepo != widget.discussionsRepo) {
      if (!oldWidget.discussionsRepo.isDisposed) {
        oldWidget.discussionsRepo.removeListener(_onRepoUpdate);
      }
      widget.discussionsRepo.addListener(_onRepoUpdate);
    }
    if (oldWidget.communityRepo != widget.communityRepo) {
      oldWidget.communityRepo.removeListener(_onRepoUpdate);
      widget.communityRepo.addListener(_onRepoUpdate);
    }
    if (oldWidget.topicSlug != widget.topicSlug) {
      _currentPage = 0;
      _fetch(force: false, page: 0);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scrollController.dispose();
    widget.communityRepo.removeListener(_onRepoUpdate);
    if (!widget.discussionsRepo.isDisposed) {
      widget.discussionsRepo.removeListener(_onRepoUpdate);
    }
    super.dispose();
  }

  void _onRepoUpdate() {
    if (mounted) setState(() {});
  }

  void _fetch({bool force = false, int? page, bool allowSetState = true}) {
    final int targetPage = (page ?? _currentPage).clamp(0, 999);
    final int offset = targetPage * _effectivePageSize;
    final String? q = _searchQuery.isEmpty ? null : _searchQuery;
    final bool needsNetworkSkeleton =
        force ||
        !widget.discussionsRepo.hasFreshPage(
          topicSlug: _effectiveTopicSlug,
          category: _selectedCategory,
          filter: _filter,
          query: q,
          sort: _sort,
          offset: offset,
          limit: _effectivePageSize,
        );
    final int gen = ++_fetchGeneration;
    if (needsNetworkSkeleton) {
      if (allowSetState && mounted) {
        setState(() => _loadingPage = true);
      } else {
        _loadingPage = true;
      }
    }
    unawaited(() async {
      try {
        await widget.discussionsRepo.loadDiscussions(
          topicSlug: _effectiveTopicSlug,
          category: _selectedCategory,
          filter: _filter,
          query: q,
          sort: _sort,
          limit: _effectivePageSize,
          offset: offset,
          force: force,
        );
      } finally {
        if (mounted && gen == _fetchGeneration && _loadingPage) {
          setState(() => _loadingPage = false);
        }
      }
    }());
  }

  void _goToPage(int page) {
    final int target = page < 0 ? 0 : page;
    if (target == _currentPage && !_loadingPage) return;
    setState(() => _currentPage = target);
    _fetch(force: false, page: target);
    if (!widget.embedInParentScroll && _scrollController.hasClients) {
      final reduced = MediaQuery.disableAnimationsOf(context);
      if (reduced) {
        _scrollController.jumpTo(0);
      } else {
        unawaited(
          _scrollController.animateTo(
            0,
            duration: context.ui.motion.normal,
            curve: Curves.easeOutCubic,
          ),
        );
      }
    }
  }

  void _onSearchChanged(String val) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 240), () {
      if (!mounted) return;
      setState(() {
        _searchQuery = val.trim();
        _currentPage = 0;
      });
      _fetch(force: false, page: 0);
    });
  }

  Future<void> _openNewDiscussion({
    String? overrideTopicSlug,
    CommunityDiscussionCategory? overrideCategory,
  }) async {
    final created = await CommunityDiscussionComposer.show(
      context,
      discussionsRepo: widget.discussionsRepo,
      communityRepo: widget.communityRepo,
      author: widget.currentUser,
      initialTopicSlug: overrideTopicSlug ?? _effectiveTopicSlug,
      initialCategory:
          overrideCategory ??
          _selectedCategory ??
          CommunityDiscussionCategory.qa,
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

  Future<void> _openCreateTopic() async {
    final created = await CommunityCreateTopicDialog.show(
      context,
      communityRepo: widget.communityRepo,
    );
    if (created == null || !mounted) return;
    setState(() {
      if (widget.topicSlug == null) {
        _selectedTopicSlug = created.topic.slug;
      }
      _currentPage = 0;
    });
    _fetch(force: false, page: 0);
    UiToast.show(
      context,
      title: 'Topic "${created.topic.name}" created',
      message: created.strategy != null
          ? 'Linked to your strategy playbook. Start the first thread now.'
          : 'Your custom topic hub is live.',
      intent: UiIntent.success,
      actionLabel: 'Start Thread',
      onAction: () => unawaited(
        _openNewDiscussion(
          overrideTopicSlug: created.topic.slug,
          overrideCategory: created.strategy != null
              ? CommunityDiscussionCategory.strategyReview
              : null,
        ),
      ),
    );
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
      _currentPage = 0;
    });
    _fetch(force: false, page: 0);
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
              setState(() {
                _selectedCategory = null;
                _currentPage = 0;
              });
              _fetch(force: false, page: 0);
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
                setState(() {
                  _selectedCategory = cat;
                  _currentPage = 0;
                });
                _fetch(force: false, page: 0);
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
      setState(() {
        _selectedTopicSlug = slug == '_all' ? null : slug;
        _currentPage = 0;
      });
      _fetch(force: false, page: 0);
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
      setState(() {
        _filter = mode;
        _currentPage = 0;
      });
      _fetch(force: false, page: 0);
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
          setState(() {
            _sort = s;
            _currentPage = 0;
          });
          _fetch(force: false, page: 0);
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
          final Widget mobileTopicBtn = UiIconButton(
            key: const ValueKey<String>('board-create-topic-btn'),
            icon: Icons.add_box_outlined,
            tooltip: 'Create Strategy Topic',
            variant: UiVariant.soft,
            intent: UiIntent.primary,
            size: UiSize.md,
            onPressed: _openCreateTopic,
          );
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
                  if (isGlobal) ...<Widget>[
                    UiGap.h(theme.spacing.xs),
                    mobileTopicBtn,
                  ],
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
          final Widget tabletTopicBtn = UiButton(
            key: const ValueKey<String>('board-create-topic-btn'),
            label: 'Strategy Topic',
            leadingIcon: Icons.add_box_outlined,
            variant: UiVariant.soft,
            intent: UiIntent.primary,
            size: UiSize.sm,
            rounded: true,
            onPressed: _openCreateTopic,
          );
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
                        if (isGlobal) ...<Widget>[
                          UiGap.h(theme.spacing.xs),
                          tabletTopicBtn,
                        ],
                        UiGap.h(theme.spacing.xs),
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
        final Widget desktopTopicBtn = UiButton(
          key: const ValueKey<String>('board-create-topic-btn'),
          label: 'Strategy Topic',
          leadingIcon: Icons.add_box_outlined,
          variant: UiVariant.soft,
          intent: UiIntent.primary,
          size: UiSize.sm,
          rounded: true,
          onPressed: _openCreateTopic,
        );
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
              buildSectionHeading(
                trailingCta: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    desktopTopicBtn,
                    UiGap.h(theme.spacing.xs),
                    desktopCta,
                  ],
                ),
              ),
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

  Widget _buildRowCard(CommunityDiscussion disc) {
    final theme = context.ui;
    return AppDiscussionRowCard(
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
    );
  }

  Widget _buildPaginationFooter({
    required UiTheme theme,
    required UiColors colors,
    required int page,
    required int pageCount,
    required int pageItemCount,
    required int knownTotal,
    required bool hasMore,
  }) {
    final int start = pageItemCount == 0 ? 0 : (page * _effectivePageSize) + 1;
    final int end = pageItemCount == 0 ? 0 : start + pageItemCount - 1;
    final String summary = pageItemCount == 0
        ? 'Page ${page + 1}'
        : (hasMore
              ? 'Showing $start–$end · more available'
              : 'Showing $start–$end of $knownTotal');

    return Padding(
      key: const ValueKey<String>('discussions-pagination-bar'),
      padding: EdgeInsets.only(top: context.sp(theme.spacing.sm)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Text(
            summary,
            style: context.uiText.caption.copyWith(
              color: colors.foregroundSubtle,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          UiGap.v(theme.spacing.xs),
          UiPagination(
            page: page,
            pageCount: pageCount,
            onPageChanged: _goToPage,
          ),
        ],
      ),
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
    final String? q = _searchQuery.isEmpty ? null : _searchQuery;
    final int pageSize = _effectivePageSize;
    final allCached = widget.discussionsRepo.cachedDiscussions(
      topicSlug: _effectiveTopicSlug,
      category: _selectedCategory,
      filter: _filter,
      query: q,
      sort: _sort,
      currentUserId: widget.currentUser.id,
    );
    final int cachedPages =
        allCached.isEmpty ? 1 : ((allCached.length - 1) ~/ pageSize) + 1;
    final bool hasMoreRemote = widget.discussionsRepo.hasMoreFor(
      topicSlug: _effectiveTopicSlug,
      category: _selectedCategory,
      filter: _filter,
      query: q,
      sort: _sort,
    );
    final int maxSelectablePage =
        hasMoreRemote ? cachedPages : (cachedPages - 1);
    final int activePage = _currentPage.clamp(0, maxSelectablePage);
    final pageItems = widget.discussionsRepo.cachedPageDiscussions(
      topicSlug: _effectiveTopicSlug,
      category: _selectedCategory,
      filter: _filter,
      query: q,
      sort: _sort,
      currentUserId: widget.currentUser.id,
      page: activePage,
      pageSize: pageSize,
    );
    final bool hasCachedPage = widget.discussionsRepo.hasCachedQuery(
      topicSlug: _effectiveTopicSlug,
      category: _selectedCategory,
      filter: _filter,
      query: q,
      sort: _sort,
      offset: activePage * pageSize,
      limit: pageSize,
    );
    final bool hasMoreAfterActive = widget.discussionsRepo.hasMoreAfterPage(
      topicSlug: _effectiveTopicSlug,
      category: _selectedCategory,
      filter: _filter,
      query: q,
      sort: _sort,
      currentUserId: widget.currentUser.id,
      page: activePage,
      pageSize: pageSize,
    );
    final int pageCount = hasMoreAfterActive
        ? (activePage + 2 > cachedPages ? activePage + 2 : cachedPages)
        : (activePage + 1 > cachedPages ? activePage + 1 : cachedPages);
    final bool showPagination =
        pageCount > 1 || activePage > 0 || hasMoreAfterActive;
    final lastError = widget.discussionsRepo.lastError;
    final bool showSkeleton =
        (_loadingPage ||
            (widget.discussionsRepo.isLoading && pageItems.isEmpty) ||
            (!hasCachedPage && pageItems.isEmpty && lastError == null));
    final openReports = widget.discussionsRepo.openReportsCount;

    final Widget headerWidget = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildResponsiveHeaderAndToolbar(
          context: context,
          theme: theme,
          colors: colors,
          topics: topics,
          filterModes: filterModes,
          count: allCached.length,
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
              onPressed: () => _fetch(force: true, page: activePage),
            ),
          ),
          UiGap.v(theme.spacing.sm),
        ],
      ],
    );

    final Widget skeletonList = Column(
      key: const ValueKey<String>('discussions-board-skeleton'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (int i = 0; i < 4; i++) ...<Widget>[
          AppDiscussionRowSkeleton(twoLineExcerpt: i.isEven),
          UiGap.v(theme.spacing.sm),
        ],
      ],
    );

    final Widget emptyState = UiEmptyState(
      icon: Icons.forum_outlined,
      title: activePage > 0
          ? 'No more discussions on page ${activePage + 1}'
          : (widget.topicName != null
                ? 'No discussions in ${widget.topicName} yet'
                : 'No matching discussions'),
      message: activePage > 0
          ? 'You reached the end of this topic feed. Jump back to an earlier page.'
          : 'Start a Q&A, trade thesis, live poll, strategy peer review, or macro debate — and share it to the feed to bring traders in.',
      action: activePage > 0
          ? UiButton(
              label: 'Back to Page 1',
              variant: UiVariant.outline,
              size: context.uiRes.isMobile ? UiSize.md : UiSize.sm,
              rounded: true,
              onPressed: () => _goToPage(0),
            )
          : UiButton(
              label: 'Start a Discussion',
              variant: UiVariant.primary,
              size: context.uiRes.isMobile ? UiSize.md : UiSize.sm,
              rounded: true,
              leadingIcon: Icons.add_comment_outlined,
              onPressed: _openNewDiscussion,
            ),
    );

    if (widget.embedInParentScroll) {
      return Padding(
        padding: EdgeInsets.all(context.sp(theme.spacing.md)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            headerWidget,
            if (showSkeleton)
              skeletonList
            else if (pageItems.isEmpty)
              emptyState
            else ...<Widget>[
              for (final disc in pageItems) ...<Widget>[
                _buildRowCard(disc),
                UiGap.v(theme.spacing.sm),
              ],
            ],
            if (!showSkeleton && showPagination)
              _buildPaginationFooter(
                theme: theme,
                colors: colors,
                page: activePage,
                pageCount: pageCount,
                pageItemCount: pageItems.length,
                knownTotal: allCached.length,
                hasMore: hasMoreRemote,
              ),
          ],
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
    final int bodySlotCount = showSkeleton || pageItems.isEmpty
        ? 1
        : pageItems.length;
    final int footerSlotCount = (!showSkeleton && showPagination) ? 1 : 0;
    final int totalSlots = 1 + bodySlotCount + footerSlotCount;

    return ListView.builder(
      controller: _scrollController,
      padding: EdgeInsets.fromLTRB(
        hPad,
        topInset,
        hPad,
        context.sp(theme.spacing.md) + dockInset,
      ),
      itemCount: totalSlots,
      itemBuilder: (BuildContext ctx, int index) {
        if (index == 0) return headerWidget;
        final int bodyIdx = index - 1;
        if (showSkeleton) return skeletonList;
        if (pageItems.isEmpty) {
          if (bodyIdx == 0) return emptyState;
          return _buildPaginationFooter(
            theme: theme,
            colors: colors,
            page: activePage,
            pageCount: pageCount,
            pageItemCount: 0,
            knownTotal: allCached.length,
            hasMore: hasMoreRemote,
          );
        }
        if (bodyIdx < pageItems.length) {
          return Padding(
            padding: EdgeInsets.only(bottom: ctx.sp(theme.spacing.sm)),
            child: _buildRowCard(pageItems[bodyIdx]),
          );
        }
        return _buildPaginationFooter(
          theme: theme,
          colors: colors,
          page: activePage,
          pageCount: pageCount,
          pageItemCount: pageItems.length,
          knownTotal: allCached.length,
          hasMore: hasMoreRemote,
        );
      },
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
