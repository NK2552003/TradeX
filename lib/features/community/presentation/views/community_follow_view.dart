import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/notifications/push_service.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/views/community_moderation_list_page.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_widgets.dart';
import 'package:alphajournal/features/settings/presentation/widgets/settings_side_sheet.dart';

/// Full Network & "Who to follow" page (accessible from sidebar 'Show more').
class CommunityFollowView extends StatefulWidget {
  const CommunityFollowView({
    super.key,
    required this.repository,
    this.onAuthorTap,
    this.searchQuery,
  });

  final CommunityRepository repository;
  final ValueChanged<CommunityAuthor>? onAuthorTap;
  final String? searchQuery;

  @override
  State<CommunityFollowView> createState() => _CommunityFollowViewState();
}

class _CommunityFollowViewState extends State<CommunityFollowView>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final String _searchQuery = '';
  String _leaderboardPeriod = '1M';
  bool _refreshing = false;
  bool _loadingLeaderboard = false;

  String get _effectiveQuery => (widget.searchQuery?.trim().isNotEmpty ?? false)
      ? widget.searchQuery!.trim()
      : _searchQuery;

  List<String> get _tabLabels => <String>[
    'Suggested',
    'Following (${widget.repository.followingCount})',
    'Followers (${widget.repository.followersCount})',
    'Leaderboard',
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this)
      ..addListener(_onDataChanged);
    widget.repository.addListener(_onDataChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadLeaderboard(_leaderboardPeriod);
      if (!widget.repository.hasLoadedFollows && !widget.repository.isLoading) {
        widget.repository.fetchFromSupabase();
      }
    });
  }

  Future<void> _loadLeaderboard(String period) async {
    setState(() => _loadingLeaderboard = true);
    try {
      await widget.repository.fetchLeaderboard(period: period);
    } finally {
      if (mounted) setState(() => _loadingLeaderboard = false);
    }
  }

  Future<void> _refreshNetwork() async {
    if (_refreshing || widget.repository.isLoading) return;
    setState(() => _refreshing = true);
    try {
      await widget.repository.fetchFromSupabase();
      await widget.repository.fetchLeaderboard(period: _leaderboardPeriod);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    widget.repository.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant CommunityFollowView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      oldWidget.repository.removeListener(_onDataChanged);
      widget.repository.addListener(_onDataChanged);
    }
  }

  Widget _networkState(
    Widget child, {
    required double topPadding,
    double bottomPadding = 0,
  }) {
    final UiTheme theme = context.ui;
    if (widget.repository.isLoading && !widget.repository.hasLoadedFollows) {
      return Padding(
        padding: EdgeInsets.only(
          top: topPadding + context.sp(theme.spacing.xs),
          bottom: bottomPadding,
        ),
        child: UiSkeleton.settingsList(showHeader: false, rows: 6),
      );
    }
    if (widget.repository.refreshError != null &&
        !widget.repository.isLoading) {
      return Center(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            context.sp(theme.spacing.xl),
            topPadding + context.sp(theme.spacing.xl),
            context.sp(theme.spacing.xl),
            bottomPadding + context.sp(theme.spacing.xl),
          ),
          child: UiEmptyState(
            icon: Icons.cloud_off_outlined,
            title: 'Could not refresh your network',
            message: 'Check your connection and try again.',
            actionLabel: 'Retry',
            onActionPressed: _refreshNetwork,
          ),
        ),
      );
    }
    return child;
  }

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final bool isMobile = context.uiRes.isMobile;

    return CommunityFloatingTabShell(
      tabBar: _buildFloatingBar(context, theme, isMobile),
      body: Builder(
        builder: (BuildContext bodyCtx) {
          final EdgeInsets innerPad = MediaQuery.paddingOf(bodyCtx);
          final double innerTop = innerPad.top;
          final double innerBottom = innerPad.bottom;
          return TabBarView(
            controller: _tabController,
            physics: context.uiRes.isDesktop
                ? const NeverScrollableScrollPhysics()
                : null,
            children: <Widget>[
              _CommunityKeepAliveTab(
                child: _networkState(
                  _buildSuggestedTab(topPadding: innerTop),
                  topPadding: innerTop,
                  bottomPadding: innerBottom,
                ),
              ),
              _CommunityKeepAliveTab(
                child: _networkState(
                  _buildFollowingTab(topPadding: innerTop),
                  topPadding: innerTop,
                  bottomPadding: innerBottom,
                ),
              ),
              _CommunityKeepAliveTab(
                child: _networkState(
                  _buildFollowersTab(topPadding: innerTop),
                  topPadding: innerTop,
                  bottomPadding: innerBottom,
                ),
              ),
              _CommunityKeepAliveTab(
                child: _buildLeaderboardTab(
                  topPadding: innerTop,
                  bottomPadding: innerBottom,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildFloatingBar(BuildContext context, UiTheme theme, bool isMobile) {
    return CommunityPillTabBar(
      tabs: _tabLabels,
      selectedIndex: _tabController.index,
      onChanged: _tabController.animateTo,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          UiIconButton(
            icon: Icons.refresh_rounded,
            size: UiSize.sm,
            tooltip: _refreshing || widget.repository.isLoading
                ? 'Refreshing...'
                : 'Refresh Network',
            onPressed: _refreshing || widget.repository.isLoading
                ? null
                : _refreshNetwork,
          ),
          UiIconButton(
            icon: Icons.shield_outlined,
            size: UiSize.sm,
            tooltip: 'Muted & Blocked Accounts',
            onPressed: () {
              showSettingsSideSheet<void>(
                context,
                title: 'Muted & Blocked Accounts',
                subtitle: 'Review restricted and muted trader profiles',
                desktopWidthRatio: 0.44,
                maxWidth: 620,
                minDesktopWidth: 460,
                child: CommunityModerationListPage(
                  repository: widget.repository,
                  isEmbedded: true,
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 0: Suggested
  // ---------------------------------------------------------------------------

  Widget _buildSuggestedTab({double topPadding = 0}) {
    final UiTheme theme = context.ui;
    final isMobile = context.uiRes.isMobile;
    final traders = widget.repository.suggestedTraders.where((t) {
      if (t.id == widget.repository.currentAuthor.id) return false;
      if (_effectiveQuery.isEmpty) return true;
      final q = _effectiveQuery.toLowerCase();
      return t.displayName.toLowerCase().contains(q) ||
          t.handle.toLowerCase().contains(q) ||
          (t.tradingStyle?.toLowerCase().contains(q) ?? false);
    }).toList();

    return _buildTraderList(
      traders,
      isMobile,
      theme,
      topPadding: topPadding,
      sectionTitle: 'Follow suggestions',
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 1: Following
  // ---------------------------------------------------------------------------

  Widget _buildFollowingTab({double topPadding = 0}) {
    final UiTheme theme = context.ui;
    final isMobile = context.uiRes.isMobile;
    final traders = widget.repository.allKnownAuthors.where((t) {
      final isF =
          t.isFollowing || widget.repository.followedAuthorIds.contains(t.id);
      if (!isF) return false;
      if (_effectiveQuery.isEmpty) return true;
      final q = _effectiveQuery.toLowerCase();
      return t.displayName.toLowerCase().contains(q) ||
          t.handle.toLowerCase().contains(q) ||
          (t.tradingStyle?.toLowerCase().contains(q) ?? false);
    }).toList();

    if (traders.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            context.sp(theme.spacing.xl),
            topPadding + context.sp(theme.spacing.xl),
            context.sp(theme.spacing.xl),
            context.sp(theme.spacing.xl),
          ),
          child: UiEmptyState(
            icon: Icons.person_add_disabled_outlined,
            title: _effectiveQuery.isNotEmpty
                ? 'No matching traders'
                : 'Not following anyone yet',
            message: _effectiveQuery.isNotEmpty
                ? 'Try another name, handle, or trading style.'
                : 'Browse suggested traders to build your trading network.',
            actionLabel: _effectiveQuery.isEmpty ? 'Browse traders' : null,
            onActionPressed: _effectiveQuery.isEmpty
                ? () => _tabController.animateTo(0)
                : null,
          ),
        ),
      );
    }

    return _buildTraderList(traders, isMobile, theme, topPadding: topPadding);
  }

  // ---------------------------------------------------------------------------
  // Tab 2: Followers
  // ---------------------------------------------------------------------------

  Widget _buildFollowersTab({double topPadding = 0}) {
    final UiTheme theme = context.ui;
    final isMobile = context.uiRes.isMobile;
    final traders = widget.repository.allKnownAuthors.where((t) {
      if (!widget.repository.followerAuthorIds.contains(t.id)) return false;
      if (_effectiveQuery.isEmpty) return true;
      final q = _effectiveQuery.toLowerCase();
      return t.displayName.toLowerCase().contains(q) ||
          t.handle.toLowerCase().contains(q) ||
          (t.tradingStyle?.toLowerCase().contains(q) ?? false);
    }).toList();

    if (traders.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            context.sp(theme.spacing.xl),
            topPadding + context.sp(theme.spacing.xl),
            context.sp(theme.spacing.xl),
            context.sp(theme.spacing.xl),
          ),
          child: UiEmptyState(
            icon: Icons.people_outline_rounded,
            title: _effectiveQuery.isNotEmpty
                ? 'No matching traders'
                : 'No followers yet',
            message: _effectiveQuery.isNotEmpty
                ? 'Try another name, handle, or trading style.'
                : 'People who follow your profile will appear here.',
          ),
        ),
      );
    }
    return _buildTraderList(traders, isMobile, theme, topPadding: topPadding);
  }

  // ---------------------------------------------------------------------------
  // Tab 3: Leaderboard
  // ---------------------------------------------------------------------------

  Widget _buildLeaderboardTab({
    double topPadding = 0,
    double bottomPadding = 0,
  }) {
    final UiTheme theme = context.ui;
    final isMobile = context.uiRes.isMobile;
    final rawEntries = widget.repository.leaderboardForPeriod(
      _leaderboardPeriod,
    );
    final query = _effectiveQuery.toLowerCase();
    final entries = query.isEmpty
        ? rawEntries
        : rawEntries.where((entry) {
            final t = entry.key;
            return t.displayName.toLowerCase().contains(query) ||
                t.handle.toLowerCase().contains(query) ||
                (t.tradingStyle?.toLowerCase().contains(query) ?? false);
          }).toList();

    final Widget content = Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            context.sp(theme.spacing.md),
            topPadding + context.sp(theme.spacing.xs),
            context.sp(theme.spacing.md),
            context.sp(theme.spacing.xs),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'Ranked by Win-Rate · $_leaderboardPeriod',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.uiText.caption.copyWith(
                    color: theme.colors.foregroundMuted,
                  ),
                ),
              ),
              SizedBox(width: context.sp(theme.spacing.xs)),
              UiToggleGroup<String>(
                size: UiSize.xs,
                variant: UiToggleGroupVariant.segmented,
                value: _leaderboardPeriod,
                onChanged: (v) {
                  setState(() => _leaderboardPeriod = v);
                  _loadLeaderboard(v);
                },
                options: const [
                  UiToggleOption(value: '1W', label: '1W'),
                  UiToggleOption(value: '1M', label: '1M'),
                  UiToggleOption(value: '3M', label: '3M'),
                  UiToggleOption(value: 'ALL', label: 'All'),
                ],
              ),
            ],
          ),
        ),
        SizedBox(height: context.sp(theme.spacing.xs)),
        if (_loadingLeaderboard && entries.isEmpty)
          Expanded(child: UiSkeleton.settingsList(showHeader: false, rows: 6))
        else if (entries.isEmpty)
          Expanded(
            child: Center(
              child: UiEmptyState(
                icon: Icons.emoji_events_outlined,
                title: query.isNotEmpty
                    ? 'No matching traders'
                    : 'No ranked traders yet',
                message: query.isNotEmpty
                    ? 'Try another name, handle, or trading style.'
                    : 'Public win-rates and verified setups for this timeframe will appear here.',
                actionLabel: query.isEmpty ? 'Refresh' : null,
                onActionPressed: query.isEmpty ? _refreshNetwork : null,
              ),
            ),
          )
        else
          Expanded(
            child: ListView.separated(
              padding: EdgeInsets.fromLTRB(
                context.sp(isMobile ? theme.spacing.sm : theme.spacing.md),
                context.sp(isMobile ? theme.spacing.sm : theme.spacing.md),
                context.sp(isMobile ? theme.spacing.sm : theme.spacing.md),
                context.sp(isMobile ? theme.spacing.sm : theme.spacing.md) +
                    bottomPadding,
              ),
              itemCount: entries.length,
              separatorBuilder: (_, _) =>
                  SizedBox(height: context.sp(theme.spacing.xs)),
              itemBuilder: (BuildContext context, int index) {
                final rank = index + 1;
                final trader = entries[index].key;
                final winRate = entries[index].value;
                final bool isSelf =
                    trader.id.isNotEmpty &&
                    trader.id == widget.repository.currentAuthor.id;

                return UiCard(
                  padding: EdgeInsets.symmetric(
                    horizontal: context.sp(theme.spacing.md),
                    vertical: context.sp(theme.spacing.sm),
                  ),
                  child: CommunityTraderRow(
                    trader: trader,
                    knownAuthors: widget.repository.allKnownAuthors,
                    rank: rank,
                    winRate: winRate,
                    showBio: !isMobile,
                    onTap: () => widget.onAuthorTap?.call(trader),
                    onFollow: isSelf
                        ? null
                        : () => widget.repository.toggleFollow(trader.id),
                    notifyPreference: widget.repository
                        .traderNotifyPreferenceFor(
                          trader.id,
                          displayName: trader.displayName,
                          handle: trader.cleanHandle,
                          avatarUrl: trader.avatarUrl,
                        ),
                    onNotifyTap: isSelf
                        ? null
                        : () => _openTraderNotifySheet(context, trader),
                  ),
                );
              },
            ),
          ),
      ],
    );

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: context.sz(700)),
        child: content,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Responsive Trader List / Grid with Dynamic Card Heights
  // ---------------------------------------------------------------------------

  Future<void> _openTraderNotifySheet(
    BuildContext context,
    CommunityAuthor trader,
  ) async {
    final pref = await widget.repository.loadTraderNotifyPreference(
      trader.id,
      displayName: trader.displayName,
      handle: trader.cleanHandle,
      avatarUrl: trader.avatarUrl,
    );
    if (!context.mounted) return;
    await AppTraderNotifySheet.show(
      context,
      initial: pref,
      pushDisabledHint:
          PushService.instance.isConfigured &&
          PushService.instance.status != 'subscribed',
      onEnablePush: PushService.instance.enable,
      onSave: widget.repository.setTraderNotifyPreference,
      onUnfollow: () async {
        await widget.repository.toggleFollow(trader.id);
      },
    );
  }

  Widget _buildTraderList(
    List<CommunityAuthor> traders,
    bool isMobile,
    UiTheme theme, {
    double topPadding = 0,
    String? sectionTitle,
  }) {
    final double effectiveTop = topPadding;
    if (traders.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            context.sp(theme.spacing.xl),
            effectiveTop + context.sp(theme.spacing.xl),
            context.sp(theme.spacing.xl),
            context.sp(theme.spacing.xl),
          ),
          child: UiEmptyState(
            icon: Icons.person_search_outlined,
            title: 'No traders found',
            message: 'Try adjusting your search query or filters.',
          ),
        ),
      );
    }

    final colors = theme.colors;
    final double hPad = isMobile ? 0.0 : context.sp(theme.spacing.md);
    final EdgeInsets mediaPad = MediaQuery.paddingOf(context);
    final double bottomInset =
        mediaPad.bottom +
        context.sp(isMobile ? theme.spacing.md : theme.spacing.lg);
    final bool shrinkToContent = traders.length <= 6;

    final Widget innerList = MediaQuery.removePadding(
      context: context,
      removeTop: true,
      removeBottom: true,
      child: ListView.separated(
        shrinkWrap: shrinkToContent,
        padding: EdgeInsets.only(bottom: bottomInset),
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: traders.length + (sectionTitle != null ? 1 : 0),
        separatorBuilder: (_, int idx) {
          if (sectionTitle != null && idx == 0) {
            return const SizedBox.shrink();
          }
          return const UiDivider(spacing: 0);
        },
        itemBuilder: (BuildContext ctx, int rawIndex) {
          if (sectionTitle != null && rawIndex == 0) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                ctx.sp(theme.spacing.md),
                ctx.sp(theme.spacing.md),
                ctx.sp(theme.spacing.md),
                ctx.sp(theme.spacing.xs),
              ),
              child: Text(
                sectionTitle,
                style: ctx.uiText.bodyStrong.copyWith(
                  color: colors.foregroundMuted,
                  fontWeight: FontWeight.w600,
                  fontSize: ctx.fs(14),
                ),
              ),
            );
          }
          final int index = sectionTitle != null ? rawIndex - 1 : rawIndex;
          final trader = traders[index];
          final bool isSelf =
              trader.id.isNotEmpty &&
              trader.id == widget.repository.currentAuthor.id;
          return CommunityTraderCard(
            trader: trader,
            knownAuthors: widget.repository.allKnownAuthors,
            borderless: true,
            onTap: () => widget.onAuthorTap?.call(trader),
            onFollow: isSelf
                ? null
                : () => widget.repository.toggleFollow(trader.id),
            notifyPreference: widget.repository.traderNotifyPreferenceFor(
              trader.id,
              displayName: trader.displayName,
              handle: trader.cleanHandle,
              avatarUrl: trader.avatarUrl,
            ),
            onNotifyTap: isSelf
                ? null
                : () => _openTraderNotifySheet(ctx, trader),
          );
        },
      ),
    );

    final Widget content = LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints constraints) {
        final double topGap = effectiveTop + ctx.sp(theme.spacing.xs);
        final double maxFrameH = constraints.hasBoundedHeight
            ? (constraints.maxHeight - topGap).clamp(120.0, double.infinity)
            : double.infinity;
        final Widget frame = CommunityScrollFramedContainer(
          bottomInsetWhenClosed: bottomInset,
          initiallyClosedBottom: shrinkToContent,
          child: innerList,
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(height: topGap),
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

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: context.sz(680)),
        child: content,
      ),
    );
  }
}

/// Preserves tab scroll state across switches for optimal performance.
class _CommunityKeepAliveTab extends StatefulWidget {
  const _CommunityKeepAliveTab({required this.child});
  final Widget child;

  @override
  State<_CommunityKeepAliveTab> createState() => _CommunityKeepAliveTabState();
}

class _CommunityKeepAliveTabState extends State<_CommunityKeepAliveTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
