import 'dart:async';

import 'package:flutter/material.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/core/notifications/push_service.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/views/community_profile_view.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_trader_card.dart';

/// Initial tab shown in [TraderConnectionsPage].
enum TraderConnectionsTab { followers, following }

/// Dedicated Followers & Following connections screen with mutual-follow privacy.
///
/// Privacy rule:
/// - A user can always view their own **Followers** and **Following** lists.
/// - Another trader's Followers & Following lists are visible **only when both
///   users mutually follow each other**. Otherwise, a privacy-locked view is
///   displayed without fetching the list.
class TraderConnectionsPage extends StatefulWidget {
  const TraderConnectionsPage({
    super.key,
    required this.profileUserId,
    required this.displayName,
    required this.handle,
    required this.repository,
    this.isCurrentUser = false,
    this.initialTab = TraderConnectionsTab.followers,
    this.followersCount = 0,
    this.followingCount = 0,
    this.onAuthorTap,
    this.onOpenRef,
  });

  final String profileUserId;
  final String displayName;
  final String handle;
  final CommunityRepository repository;
  final bool isCurrentUser;
  final TraderConnectionsTab initialTab;
  final int followersCount;
  final int followingCount;
  final ValueChanged<CommunityAuthor>? onAuthorTap;
  final ValueChanged<AppLinkRef>? onOpenRef;

  /// Opens the Connections screen as a right-side drawer on desktop/tablet or
  /// a full-screen route on mobile.
  static Future<void> show(
    BuildContext context, {
    required String profileUserId,
    required String displayName,
    required String handle,
    required CommunityRepository repository,
    bool isCurrentUser = false,
    TraderConnectionsTab initialTab = TraderConnectionsTab.followers,
    int followersCount = 0,
    int followingCount = 0,
    ValueChanged<CommunityAuthor>? onAuthorTap,
    ValueChanged<AppLinkRef>? onOpenRef,
  }) {
    final bool isMobile = context.uiRes.isMobile;
    if (!isMobile) {
      return UiDrawer.show<void>(
        context,
        title: displayName.trim().isNotEmpty ? displayName : '@$handle',
        width: 560,
        fromRight: true,
        scrollable: false,
        showHeader: false,
        contentPadding: EdgeInsets.zero,
        child: TraderConnectionsPage(
          profileUserId: profileUserId,
          displayName: displayName,
          handle: handle,
          repository: repository,
          isCurrentUser: isCurrentUser,
          initialTab: initialTab,
          followersCount: followersCount,
          followingCount: followingCount,
          onAuthorTap: onAuthorTap,
          onOpenRef: onOpenRef,
        ),
      );
    }

    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => TraderConnectionsPage(
          profileUserId: profileUserId,
          displayName: displayName,
          handle: handle,
          repository: repository,
          isCurrentUser: isCurrentUser,
          initialTab: initialTab,
          followersCount: followersCount,
          followingCount: followingCount,
          onAuthorTap: onAuthorTap,
          onOpenRef: onOpenRef,
        ),
      ),
    );
  }

  @override
  State<TraderConnectionsPage> createState() => _TraderConnectionsPageState();
}

class _TraderConnectionsPageState extends State<TraderConnectionsPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  String _searchQuery = '';

  bool _loading = true;
  bool _togglingFollow = false;
  String? _error;

  bool _allowed = false;
  bool _viewerFollowsTarget = false;
  bool _targetFollowsViewer = false;

  List<CommunityAuthor> _followers = const <CommunityAuthor>[];
  List<CommunityAuthor> _following = const <CommunityAuthor>[];
  static const int _pageSize = 60;
  bool _moreFollowers = false;
  bool _moreFollowing = false;
  bool _loadingMore = false;
  bool _moreError = false;
  int _loadGeneration = 0;

  String get _cleanHandle =>
      widget.handle.replaceFirst(RegExp(r'^@+'), '').trim();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      initialIndex: widget.initialTab == TraderConnectionsTab.following ? 1 : 0,
      vsync: this,
    )..addListener(_onTabChanged);
    widget.repository.addListener(_onRepoChanged);
    _loadConnections();
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    widget.repository.removeListener(_onRepoChanged);
    super.dispose();
  }

  void _onTabChanged() {
    if (mounted) setState(() {});
  }

  void _onRepoChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadConnections() async {
    if (!mounted) return;
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _moreError = false;
      _error = null;
    });

    try {
      final followersRes = await widget.repository.fetchProfileConnections(
        profileUserId: widget.profileUserId,
        kind: 'followers',
      );
      if (!mounted || generation != _loadGeneration) return;

      if (!followersRes.allowed) {
        setState(() {
          _allowed = false;
          _viewerFollowsTarget = followersRes.viewerFollowsTarget;
          _targetFollowsViewer = followersRes.targetFollowsViewer;
          _followers = const <CommunityAuthor>[];
          _following = const <CommunityAuthor>[];
          _loading = false;
        });
        return;
      }

      final followingRes = await widget.repository.fetchProfileConnections(
        profileUserId: widget.profileUserId,
        kind: 'following',
      );
      if (!mounted || generation != _loadGeneration) return;

      if (!followingRes.allowed) {
        setState(() {
          _allowed = false;
          _viewerFollowsTarget = followingRes.viewerFollowsTarget;
          _targetFollowsViewer = followingRes.targetFollowsViewer;
          _followers = const <CommunityAuthor>[];
          _following = const <CommunityAuthor>[];
          _loading = false;
        });
        return;
      }

      setState(() {
        _allowed = true;
        _viewerFollowsTarget = true;
        _targetFollowsViewer = true;
        _followers = followersRes.traders;
        _following = followingRes.traders;
        _moreFollowers = _followers.length == _pageSize;
        _moreFollowing = _following.length == _pageSize;
        _loading = false;
      });
    } catch (e) {
      debugPrint('[TraderConnectionsPage] _loadConnections error: $e');
      if (!mounted) return;
      setState(() {
        _error = 'Could not load connections. Please try again.';
        _loading = false;
      });
    }
  }

  Future<void> _loadMore(bool following) async {
    if (_loadingMore || _loading) return;
    final generation = _loadGeneration;
    setState(() {
      _loadingMore = true;
      _moreError = false;
    });
    try {
      final result = await widget.repository.fetchProfileConnections(
        profileUserId: widget.profileUserId,
        kind: following ? 'following' : 'followers',
        limit: _pageSize,
        offset: following ? _following.length : _followers.length,
      );
      if (!mounted || generation != _loadGeneration) return;
      if (!result.allowed) {
        await _loadConnections();
        return;
      }
      setState(() {
        if (following) {
          _following = <CommunityAuthor>[..._following, ...result.traders];
          _moreFollowing = result.traders.length == _pageSize;
        } else {
          _followers = <CommunityAuthor>[..._followers, ...result.traders];
          _moreFollowers = result.traders.length == _pageSize;
        }
      });
    } catch (_) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _moreError = true);
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loadingMore = false);
      }
    }
  }

  Future<void> _followTargetAndRecheck() async {
    if (_togglingFollow || widget.profileUserId.isEmpty) return;
    setState(() => _togglingFollow = true);
    try {
      await widget.repository.toggleFollow(widget.profileUserId);
      await _loadConnections();
    } finally {
      if (mounted) setState(() => _togglingFollow = false);
    }
  }

  void _openTraderProfile(CommunityAuthor trader) {
    if (widget.onAuthorTap != null) {
      widget.onAuthorTap!(trader);
      return;
    }
    CommunityProfileView.showOverlay(
      context,
      author: trader,
      repository: widget.repository,
      isCurrentUser: trader.id == widget.repository.currentAuthor.id,
      onOpenRef: widget.onOpenRef,
    );
  }

  List<CommunityAuthor> _filter(List<CommunityAuthor> source) {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return source;
    return source
        .where(
          (a) =>
              a.displayName.toLowerCase().contains(q) ||
              a.cleanHandle.toLowerCase().contains(q) ||
              (a.bio?.toLowerCase().contains(q) ?? false),
        )
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final colors = theme.colors;
    final int displayedFollowers = widget.isCurrentUser
        ? widget.repository.followersCount
        : widget.followersCount;
    final int displayedFollowing = widget.isCurrentUser
        ? widget.repository.followingCount
        : widget.followingCount;

    return Scaffold(
      backgroundColor: colors.background,
      appBar: AppBar(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: UiIconButton(
          icon: Icons.arrow_back_rounded,
          tooltip: 'Back',
          size: UiSize.sm,
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              widget.displayName.trim().isNotEmpty
                  ? widget.displayName.trim()
                  : '@$_cleanHandle',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.uiText.heading.copyWith(
                fontWeight: FontWeight.w700,
                fontSize: context.fs(15.5),
              ),
            ),
            Text(
              widget.isCurrentUser
                  ? 'Your Connections'
                  : '@$_cleanHandle · Connections',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.uiText.caption.copyWith(
                color: colors.foregroundMuted,
                fontSize: context.fs(12),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          if (_allowed && !_loading)
            UiIconButton(
              icon: Icons.refresh_rounded,
              tooltip: 'Refresh connections',
              size: UiSize.sm,
              onPressed: _loadConnections,
            ),
          SizedBox(width: context.sp(theme.spacing.xs)),
        ],
        bottom: _allowed
            ? PreferredSize(
                preferredSize: Size.fromHeight(context.sz(48)),
                child: Container(
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: colors.border.withValues(alpha: 0.7),
                        width: theme.borders.hairline,
                      ),
                    ),
                  ),
                  child: TabBar(
                    controller: _tabController,
                    labelColor: colors.foreground,
                    unselectedLabelColor: colors.foregroundMuted,
                    indicatorColor: colors.primary,
                    indicatorWeight: 2.5,
                    labelStyle: context.uiText.bodyStrong.copyWith(
                      fontSize: context.fs(13.5),
                    ),
                    unselectedLabelStyle: context.uiText.body.copyWith(
                      fontSize: context.fs(13.5),
                    ),
                    tabs: <Tab>[
                      Tab(text: 'Followers ($displayedFollowers)'),
                      Tab(text: 'Following ($displayedFollowing)'),
                    ],
                  ),
                ),
              )
            : PreferredSize(
                preferredSize: const Size.fromHeight(1),
                child: Container(
                  color: colors.border.withValues(alpha: 0.7),
                  height: theme.borders.hairline,
                ),
              ),
      ),
      body: SafeArea(top: false, child: _buildBody(context, theme)),
    );
  }

  Widget _buildBody(BuildContext context, UiTheme theme) {
    final colors = theme.colors;

    if (_loading) {
      return Padding(
        padding: EdgeInsets.all(context.sp(theme.spacing.md)),
        child: UiSkeleton.settingsList(showHeader: false, rows: 6),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(context.sp(theme.spacing.xl)),
          child: UiEmptyState(
            icon: Icons.cloud_off_outlined,
            title: 'Could not load connections',
            message: _error!,
            actionLabel: 'Try again',
            onActionPressed: _loadConnections,
          ),
        ),
      );
    }

    if (!_allowed) {
      return _buildMutualPrivacyLockedState(context, theme);
    }

    return Column(
      children: <Widget>[
        Padding(
          padding: EdgeInsets.fromLTRB(
            context.sp(theme.spacing.md),
            context.sp(theme.spacing.sm),
            context.sp(theme.spacing.md),
            context.sp(theme.spacing.xs),
          ),
          child: UiSearchField(
            value: _searchQuery,
            hintText: _tabController.index == 0
                ? 'Search followers…'
                : 'Search following…',
            onChanged: (v) => setState(() => _searchQuery = v),
          ),
        ),
        if (!widget.isCurrentUser)
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.sp(theme.spacing.md),
              vertical: context.sp(theme.spacing.xxs),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.verified_user_outlined,
                  size: context.sz(14),
                  color: colors.bullish,
                ),
                SizedBox(width: context.sp(theme.spacing.xs)),
                Expanded(
                  child: Text(
                    'Visible because you and @$_cleanHandle follow each other.',
                    style: context.uiText.caption.copyWith(
                      color: colors.foregroundMuted,
                      fontSize: context.fs(12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: <Widget>[
              _buildTraderList(
                context,
                theme,
                traders: _filter(_followers),
                following: false,
                emptyTitle: widget.isCurrentUser
                    ? 'No followers yet'
                    : '@$_cleanHandle has no followers yet',
                emptyMessage: _searchQuery.trim().isNotEmpty
                    ? 'No traders match "$_searchQuery".'
                    : (widget.isCurrentUser
                          ? 'Share your trading playbooks and ideas to build your community.'
                          : 'Followers will appear here once traders connect.'),
              ),
              _buildTraderList(
                context,
                theme,
                traders: _filter(_following),
                following: true,
                emptyTitle: widget.isCurrentUser
                    ? 'Not following anyone yet'
                    : '@$_cleanHandle is not following anyone yet',
                emptyMessage: _searchQuery.trim().isNotEmpty
                    ? 'No traders match "$_searchQuery".'
                    : (widget.isCurrentUser
                          ? 'Follow traders in Community to keep up with their setups and discussions.'
                          : 'Traders they follow will appear here.'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMutualPrivacyLockedState(BuildContext context, UiTheme theme) {
    final colors = theme.colors;
    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(context.sp(theme.spacing.lg)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: UiCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: context.sz(56),
                  height: context.sz(56),
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.lock_outline_rounded,
                    size: context.sz(28),
                    color: colors.primary,
                  ),
                ),
                SizedBox(height: context.sp(theme.spacing.md)),
                Text(
                  'Mutual Followers Only',
                  style: context.uiText.heading.copyWith(
                    fontWeight: FontWeight.w700,
                    fontSize: context.fs(17),
                  ),
                  textAlign: TextAlign.center,
                ),
                SizedBox(height: context.sp(theme.spacing.xs)),
                Text(
                  'You and @$_cleanHandle must both follow each other to view their Followers and Following lists.',
                  style: context.uiText.body.copyWith(
                    color: colors.foregroundMuted,
                    height: 1.45,
                  ),
                  textAlign: TextAlign.center,
                ),
                SizedBox(height: context.sp(theme.spacing.md)),
                Container(
                  padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
                  decoration: BoxDecoration(
                    color: colors.surfaceMuted.withValues(alpha: 0.6),
                    borderRadius: context.radius(theme.radii.md),
                    border: Border.all(
                      color: colors.border.withValues(alpha: 0.7),
                    ),
                  ),
                  child: Column(
                    children: <Widget>[
                      _MutualStatusRow(
                        label: 'You follow @$_cleanHandle',
                        satisfied: _viewerFollowsTarget,
                      ),
                      SizedBox(height: context.sp(theme.spacing.xs)),
                      _MutualStatusRow(
                        label: '@$_cleanHandle follows you',
                        satisfied: _targetFollowsViewer,
                      ),
                    ],
                  ),
                ),
                SizedBox(height: context.sp(theme.spacing.md)),
                if (!_viewerFollowsTarget)
                  UiButton(
                    label: _targetFollowsViewer
                        ? 'Follow Back @$_cleanHandle'
                        : 'Follow @$_cleanHandle',
                    leadingIcon: Icons.person_add_alt_1_rounded,
                    variant: UiVariant.solid,
                    intent: UiIntent.primary,
                    loading: _togglingFollow,
                    onPressed: _togglingFollow ? null : _followTargetAndRecheck,
                  )
                else
                  UiBadge(
                    label: 'Waiting for @$_cleanHandle to follow you back',
                    icon: Icons.hourglass_bottom_rounded,
                    intent: UiIntent.neutral,
                    variant: UiBadgeVariant.soft,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTraderList(
    BuildContext context,
    UiTheme theme, {
    required List<CommunityAuthor> traders,
    required bool following,
    required String emptyTitle,
    required String emptyMessage,
  }) {
    final bool hasMore = following ? _moreFollowing : _moreFollowers;
    if (traders.isEmpty && !hasMore) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(context.sp(theme.spacing.xl)),
          child: UiEmptyState(
            icon: Icons.people_outline_rounded,
            title: emptyTitle,
            message: emptyMessage,
          ),
        ),
      );
    }

    final String currentUid = widget.repository.currentAuthor.id;

    return RefreshIndicator(
      onRefresh: _loadConnections,
      child: ListView.separated(
        padding: EdgeInsets.symmetric(vertical: context.sp(theme.spacing.xs)),
        itemCount: traders.length + (hasMore ? 1 : 0),
        separatorBuilder: (_, _) => Divider(
          height: 1,
          thickness: theme.borders.hairline,
          color: theme.colors.border.withValues(alpha: 0.5),
        ),
        itemBuilder: (BuildContext ctx, int index) {
          if (index == traders.length) {
            return Padding(
              padding: EdgeInsets.all(context.sp(theme.spacing.md)),
              child: UiButton(
                label: _moreError ? 'Try again' : 'Load more',
                loading: _loadingMore,
                onPressed: _loadingMore ? null : () => _loadMore(following),
              ),
            );
          }
          final CommunityAuthor trader = traders[index];
          final bool isSelfRow = trader.id == currentUid;
          final bool isFollowingRow = widget.repository.isFollowing(trader.id);
          final bool isMutualRow = widget.repository.isMutualFollow(trader.id);

          return Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.sp(theme.spacing.md),
              vertical: context.sp(theme.spacing.xs),
            ),
            child: CommunityTraderRow(
              trader: trader.copyWith(isFollowing: isFollowingRow),
              showBio: true,
              hideFollowButton: isSelfRow,
              notifyPreference: isSelfRow
                  ? null
                  : widget.repository.traderNotifyPreferenceFor(
                      trader.id,
                      displayName: trader.displayName,
                      handle: trader.cleanHandle,
                      avatarUrl: trader.avatarUrl,
                    ),
              onNotifyTap: isSelfRow
                  ? null
                  : () async {
                      final loaded = await widget.repository
                          .loadTraderNotifyPreference(
                            trader.id,
                            displayName: trader.displayName,
                            handle: trader.cleanHandle,
                            avatarUrl: trader.avatarUrl,
                          );
                      if (!ctx.mounted) return;
                      await AppTraderNotifySheet.show(
                        ctx,
                        initial: loaded,
                        pushDisabledHint:
                            PushService.instance.isConfigured &&
                            PushService.instance.status != 'subscribed',
                        onEnablePush: PushService.instance.enable,
                        onSave: widget.repository.setTraderNotifyPreference,
                        onUnfollow: () async {
                          await widget.repository.toggleFollow(trader.id);
                        },
                        unfollowLabel: 'Unfollow @${trader.cleanHandle}',
                      );
                    },
              onTap: () => _openTraderProfile(trader),
              onFollow: isSelfRow
                  ? null
                  : () => unawaited(widget.repository.toggleFollow(trader.id)),
              mutualBadgeText: isMutualRow && !isSelfRow ? 'Mutual' : null,
            ),
          );
        },
      ),
    );
  }
}

class _MutualStatusRow extends StatelessWidget {
  const _MutualStatusRow({required this.label, required this.satisfied});

  final String label;
  final bool satisfied;

  @override
  Widget build(BuildContext context) {
    final colors = context.ui.colors;
    return Row(
      children: <Widget>[
        Icon(
          satisfied
              ? Icons.check_circle_rounded
              : Icons.radio_button_unchecked_rounded,
          size: context.sz(16),
          color: satisfied ? colors.bullish : colors.foregroundMuted,
        ),
        SizedBox(width: context.sp(context.ui.spacing.xs)),
        Expanded(
          child: Text(
            label,
            style: context.uiText.caption.copyWith(
              color: satisfied ? colors.foreground : colors.foregroundMuted,
              fontWeight: satisfied ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ],
    );
  }
}
