import 'dart:async';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:alphajournal/core/config/customer_limitations.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/linking/link_graph.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:alphajournal/features/community/presentation/widgets/public_record_detail_modal.dart';
import 'package:alphajournal/core/ads/ad_config.dart';
import 'package:alphajournal/core/ads/ad_slot.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/data/community_discussions_repository.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/views/community_bookmarks_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_discussion_detail_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_discussions_board_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_explore_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_feed_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_follow_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_hashtag_page.dart';
import 'package:alphajournal/features/community/presentation/views/community_inbox_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_moderation_list_page.dart';
import 'package:alphajournal/features/community/presentation/views/community_post_detail_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_profile_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_search_page.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_copilot_launcher.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_composer_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_design.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_sidebar_widgets.dart';
import 'package:alphajournal/features/journal/data/journal_repository.dart';
import 'package:alphajournal/features/settings/data/repositories/profile_settings_repository.dart';
import 'package:alphajournal/features/settings/presentation/pages/shared/profile_settings_page.dart';
import 'package:alphajournal/features/settings/presentation/widgets/settings_side_sheet.dart';

/// The signed-in community shell — three-tier responsive Twitter/X layout.
///
/// **Mobile** (< 600 px):
///   - Persistent bottom [NavigationBar] with 5 destinations (Feed, Explore,
///     Network, Notifications, Profile).
///   - Full-width feed column; swipe-to-switch disabled.
///   - FAB compose button on the Feed tab.
///
/// **Tablet** (600–904 px):
///   - Scrollable top tab bar with icon + label.
///   - Feed (flex 3) alongside a narrow 260 px sidebar (no Who-to-Follow).
///
/// **Desktop** (≥ 905 px):
///   - Text-only top tab bar with 6 tabs (includes Bookmarks).
///   - Centred feed column capped at 680 px.
///   - Sticky independently-scrollable 320 px sidebar on the right.
class CommunityRootScreen extends StatefulWidget {
  const CommunityRootScreen({
    super.key,
    this.userRole = UserRole.customer,
    this.currentTrader,
    this.onSubpageChanged,
    this.onOpenRecord,
    this.onCloseRecord,
    this.onNavigateToMessages,
    this.onOpenThread,
    this.onStartDirectMessage,
    this.onOpenRef,
    this.onOpenWriting,
    this.initialTabIndex = 0,
    this.onTabChanged,
    this.embedInScaffold = true,
    this.repository,
    this.discussionsRepository,
    this.searchQuery,
    this.openRequest,
  });

  final UserRole userRole;
  final AppTrader? currentTrader;
  final void Function(String? title, IconData? icon, VoidCallback? onBack)?
  onSubpageChanged;
  final VoidCallback? onNavigateToMessages;
  final void Function(String)? onOpenThread;
  final void Function(AppTrader)? onStartDirectMessage;

  /// Handles links outside Community. Shared records open locally in a reader.
  final void Function(AppLinkRef ref)? onOpenRef;

  /// Opens an owned shared record in its real Workspace editor.
  final ValueChanged<AppLinkRef>? onOpenWriting;

  /// Which tab to show on first render. Driven by the global sidebar sub-item
  /// selection (0 = Feed, 1 = Explore, 2 = Network, 3 = My Profile, 4 = Bookmarks).
  final int initialTabIndex;
  final ValueChanged<int>? onTabChanged;

  /// When true, CommunityRootScreen is embedded inside AppShell, so it avoids
  /// rendering duplicate app bars and bottom navigation bars on mobile.
  final bool embedInScaffold;

  /// Optional shared reactive repository. If not provided, an internal
  /// repository will be created and managed by this screen.
  final CommunityRepository? repository;

  /// Optional shared Topic Discussions repository owned by an ancestor shell so
  /// tab-key remounts never dispose a repository held by a live view or overlay.
  final CommunityDiscussionsRepository? discussionsRepository;

  /// Search query passed down from the global top header.
  final String? searchQuery;

  /// Link request callbacks when a specific post or discussion opens/closes.
  final ValueChanged<AppLinkRef>? onOpenRecord;
  final ValueChanged<AppLinkRef>? onCloseRecord;
  final AppLinkOpenRequest? openRequest;

  @override
  State<CommunityRootScreen> createState() => CommunityRootScreenState();
}

class CommunityRootScreenState extends State<CommunityRootScreen>
    with SingleTickerProviderStateMixin {
  // -------------------------------------------------------------------------
  // Tab definitions
  // -------------------------------------------------------------------------

  /// All five hub tabs — shared by tablet + desktop top tab bar.
  static const List<_CommunityTab> _hubTabs = <_CommunityTab>[
    _CommunityTab(label: 'Feed', icon: Icons.dynamic_feed_outlined),
    _CommunityTab(label: 'Explore', icon: Icons.explore_outlined),
    _CommunityTab(label: 'Network', icon: Icons.group_outlined),
    _CommunityTab(label: 'My Profile', icon: Icons.person_outline_rounded),
    _CommunityTab(label: 'Bookmarks', icon: Icons.bookmark_border_rounded),
    _CommunityTab(label: 'Discussions', icon: Icons.forum_outlined),
  ];

  /// Four bottom-nav destinations on mobile — maps to tab indices 0–3.
  static const List<_CommunityTab> _mobileNavTabs = <_CommunityTab>[
    _CommunityTab(label: 'Feed', icon: Icons.dynamic_feed_outlined),
    _CommunityTab(label: 'Explore', icon: Icons.explore_outlined),
    _CommunityTab(label: 'Network', icon: Icons.group_outlined),
    _CommunityTab(label: 'Profile', icon: Icons.person_outline_rounded),
  ];

  // -------------------------------------------------------------------------
  // State
  // -------------------------------------------------------------------------

  late final CommunityRepository _repo;
  late final bool _ownsRepo;
  late final CommunityDiscussionsRepository _discussionsRepo;
  late final bool _ownsDiscussionsRepo;
  late TabController _tabController;

  /// Selected bottom-nav index on mobile (0–3), kept in sync with
  /// [_tabController] so [_buildTabPages] is the single source of truth.
  int _mobileNavIndex = 0;
  int _lastTabIndex = 0;

  /// Active drill-in sub-page (post thread, profile, network page).
  Widget? _activeSubpage;
  final List<_CommunitySubpageEntry> _subpageStack = [];
  String? _activePostId;
  String? _activeDiscussionId;
  int? _lastHandledRequestSeq;
  int _desktopPanelDepth = 0;
  final _panelPost = ValueNotifier<CommunityPost?>(null);
  Route<void>? _postPanelRoute;
  bool _postPanelOpen = false;
  int _postPanelToken = 0;
  Route<void>? _discussionPanelRoute;
  bool _discussionPanelOpen = false;
  int _discussionPanelToken = 0;
  int _postRequestVersion = 0;
  String? _pendingPostId;
  String? _pendingDiscussionId;
  String? _localEchoPostId;
  String? _localEchoDiscussionId;
  bool _feedScrolledPastHeader = false;

  final ScrollController _desktopSidebarController = ScrollController();
  final ScrollController _tabletSidebarController = ScrollController();

  // -------------------------------------------------------------------------
  // Lifecycle
  // -------------------------------------------------------------------------

  @override
  void initState() {
    super.initState();
    final scoped = widget.repository ?? CommunityRepositoryScope.active;
    _ownsRepo = scoped == null;
    _repo = scoped ?? CommunityRepository();
    if (_ownsRepo) {
      CommunityRepositoryScope.register(_repo);
    }
    final explicitDisc = widget.discussionsRepository;
    final scopedDisc =
        (explicitDisc != null && !explicitDisc.isDisposed)
            ? explicitDisc
            : CommunityDiscussionsRepositoryScope.active;
    _ownsDiscussionsRepo = scopedDisc == null;
    _discussionsRepo = scopedDisc ?? CommunityDiscussionsRepository();
    if (_ownsDiscussionsRepo) {
      CommunityDiscussionsRepositoryScope.register(_discussionsRepo);
    } else if (SupabaseConfig.isConfigured &&
        _discussionsRepo.allDiscussions.isEmpty) {
      unawaited(_discussionsRepo.loadDiscussions());
    }
    _repo.addListener(_onRepoChanged);
    _repo.updateCurrentAuthor(_currentAuthor);
    unawaited(_repo.loadMarketData());
    _tabController = TabController(
      length: _hubTabs.length,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, _hubTabs.length - 1),
    );
    _mobileNavIndex = _tabController.index.clamp(0, _mobileNavTabs.length - 1);
    _lastTabIndex = _tabController.index;
    // Rebuild on tab change so FAB / badges stay current.
    _tabController.addListener(_onTabChanged);

    if (widget.openRequest != null) {
      _applyRequest(widget.openRequest!);
    }
  }

  @override
  void didUpdateWidget(covariant CommunityRootScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _repo.updateCurrentAuthor(_currentAuthor);
    if (widget.initialTabIndex != oldWidget.initialTabIndex) {
      final int idx = widget.initialTabIndex.clamp(0, _hubTabs.length - 1);
      _postRequestVersion++;
      _pendingPostId = null;
      _pendingDiscussionId = null;
      _localEchoPostId = null;
      _localEchoDiscussionId = null;
      _lastTabIndex = idx;
      _subpageStack.clear();
      _activeSubpage = null;
      _activePostId = null;
      _activeDiscussionId = null;
      if (_tabController.index != idx) {
        _tabController.animateTo(idx);
      }
      _mobileNavIndex = idx.clamp(0, _mobileNavTabs.length - 1);
    }
    final req = widget.openRequest;
    final prevReq = oldWidget.openRequest;
    if (req == null && prevReq != null) {
      if (prevReq.kind == AppLinkKind.communityDiscussion &&
          _discussionPanelOpen &&
          _activeDiscussionId == prevReq.id) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              widget.openRequest == null &&
              _discussionPanelOpen &&
              _activeDiscussionId == prevReq.id) {
            _dismissDiscussionPanel();
          }
        });
      } else if (prevReq.kind == AppLinkKind.communityPost &&
          _postPanelOpen &&
          _activePostId == prevReq.id) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              widget.openRequest == null &&
              _postPanelOpen &&
              _activePostId == prevReq.id) {
            _dismissPostPanel();
          }
        });
      }
    } else if (req != null &&
        req != prevReq &&
        req.seq != _lastHandledRequestSeq) {
      if (req.kind == AppLinkKind.communityDiscussion) {
        final bool isAlreadyOpen =
            req.id == _activeDiscussionId &&
            (_discussionPanelOpen ||
                _activeSubpage is CommunityDiscussionDetailView);
        if (req.id == _localEchoDiscussionId || isAlreadyOpen) {
          _lastHandledRequestSeq = req.seq;
          if (req.id == _localEchoDiscussionId) {
            _localEchoDiscussionId = null;
          }
        } else {
          _localEchoDiscussionId = null;
          _applyRequest(req);
        }
      } else if (req.id == _localEchoPostId || req.id == _activePostId) {
        _lastHandledRequestSeq = req.seq;
        if (req.id == _localEchoPostId) {
          _localEchoPostId = null;
        }
      } else {
        _localEchoPostId = null;
        _applyRequest(req);
      }
    }
  }

  void _applyRequest(AppLinkOpenRequest request) {
    _lastHandledRequestSeq = request.seq;
    if (request.kind == AppLinkKind.communityDiscussion) {
      if (_pendingDiscussionId == request.id ||
          (_activeDiscussionId == request.id &&
              (_discussionPanelOpen ||
                  _activeSubpage is CommunityDiscussionDetailView))) {
        return;
      }
      final version = ++_postRequestVersion;
      _pendingDiscussionId = request.id;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted ||
            _discussionsRepo.isDisposed ||
            version != _postRequestVersion) {
          return;
        }
        final disc = await _discussionsRepo.fetchDiscussionById(request.id);
        if (!mounted ||
            _discussionsRepo.isDisposed ||
            version != _postRequestVersion) {
          return;
        }
        _pendingDiscussionId = null;
        if (disc != null) {
          _openDiscussionDetail(disc);
        } else {
          _openDiscussionById(request.id);
        }
      });
      return;
    }
    if (_pendingPostId == request.id ||
        (_activePostId == request.id &&
            (_postPanelOpen || _activeSubpage is CommunityPostDetailView))) {
      return;
    }
    final version = ++_postRequestVersion;
    _pendingPostId = request.id;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || version != _postRequestVersion) return;
      CommunityPost? post = _repo.loadPostById(request.id);
      post ??= await _repo.fetchPostById(request.id);
      if (!mounted || version != _postRequestVersion) return;
      _pendingPostId = null;
      if (post != null) _openPostDetail(post);
    });
  }

  void _onTabChanged() {
    if (_tabController.indexIsChanging ||
        _tabController.index == _lastTabIndex) {
      return;
    }
    _lastTabIndex = _tabController.index;
    _postRequestVersion++;
    _pendingPostId = null;
    _pendingDiscussionId = null;
    _localEchoPostId = null;
    _localEchoDiscussionId = null;
    if (_tabController.index != widget.initialTabIndex) {
      widget.onTabChanged?.call(_tabController.index);
    }
    if (mounted) {
      setState(() {
        _subpageStack.clear();
        _activeSubpage = null;
        _activePostId = null;
        _activeDiscussionId = null;
        _mobileNavIndex = _tabController.index.clamp(
          0,
          _mobileNavTabs.length - 1,
        );
      });
    }
  }

  void _onRepoChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void deactivate() {
    // Unregister owned repositories during deactivate so a same-frame keyed
    // replacement never borrows a repository that finalizeTree() will dispose.
    if (_ownsRepo) {
      CommunityRepositoryScope.unregister(_repo);
    }
    if (_ownsDiscussionsRepo) {
      CommunityDiscussionsRepositoryScope.unregister(_discussionsRepo);
    }
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    if (_ownsRepo) {
      CommunityRepositoryScope.register(_repo);
    }
    if (_ownsDiscussionsRepo && !_discussionsRepo.isDisposed) {
      CommunityDiscussionsRepositoryScope.register(_discussionsRepo);
    }
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    _desktopSidebarController.dispose();
    _tabletSidebarController.dispose();
    _postRequestVersion++;
    _postPanelToken++;
    _discussionPanelToken++;
    final route = _postPanelRoute;
    _postPanelRoute = null;
    _postPanelOpen = false;
    if (route != null && route.isActive) {
      final postNotifier = _panelPost;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          postNotifier.dispose();
        });
      });
    } else {
      _panelPost.dispose();
    }
    final discussionRoute = _discussionPanelRoute;
    _discussionPanelRoute = null;
    _discussionPanelOpen = false;
    if (discussionRoute != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (discussionRoute.isActive) {
          discussionRoute.navigator?.removeRoute(discussionRoute);
        }
      });
    }
    _repo.removeListener(_onRepoChanged);
    if (_ownsRepo) {
      _repo.dispose();
    }
    if (_ownsDiscussionsRepo) {
      _discussionsRepo.dispose();
    }
    super.dispose();
  }

  // -------------------------------------------------------------------------
  // Current-user helper
  // -------------------------------------------------------------------------

  static String _monthName(int month) {
    const months = <String>[
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    if (month >= 1 && month <= 12) return months[month - 1];
    return '';
  }

  CommunityAuthor get _currentAuthor {
    final trader = widget.currentTrader;
    final int myPosts = _repo.postsForAuthor(trader?.id ?? '').length;
    final String? joined = trader?.createdAt != null
        ? 'Joined ${_monthName(trader!.createdAt!.month)} ${trader.createdAt!.year}'
        : null;

    final bool statsPublic =
        ProfileSettingsRepositoryImpl.instance.cachedProfile.publicStats;
    double? winRate = statsPublic ? trader?.winRate : null;
    if (statsPublic && winRate == null) {
      try {
        final journalStats = JournalRepositoryScope.repository.stats;
        if (journalStats.total > 0) {
          winRate = journalStats.winRate * 100;
        }
      } catch (_) {}
    }

    final AppTier activeTier = trader?.tier ?? AppTier.free;
    return CommunityAuthor(
      id: trader?.id ?? '',
      handle: trader?.handle ?? '',
      displayName: (trader?.displayName?.isNotEmpty ?? false)
          ? trader!.displayName!
          : (trader?.handle ?? ''),
      userRole: widget.userRole,
      avatarUrl: trader?.avatarUrl,
      bio: trader?.bio,
      verified: trader?.verified ?? false,
      tier: activeTier,
      subscriptionTier: activeTier.name,
      followers: trader?.followers ?? 0,
      following: trader?.following ?? 0,
      winRate: winRate,
      tradingStyle: trader?.tradingStyle ?? trader?.topStrategy,
      primaryMarket: trader?.primaryMarket,
      location: trader?.location,
      website: trader?.website,
      avgHoldDuration: trader?.avgHoldDuration,
      riskMantra: trader?.riskMantra,
      joinedDate: joined,
      postsCount: myPosts > 0 ? myPosts : (trader?.postsCount ?? 0),
    );
  }

  // -------------------------------------------------------------------------
  // Navigation helpers
  // -------------------------------------------------------------------------

  void _openSubpage({required Widget page, required String title}) {
    if (context.uiRes.isDesktop && _activeSubpage == null) {
      _desktopPanelDepth++;
      unawaited(
        showSettingsSideSheet<void>(
          context,
          title: title,
          desktopWidthRatio: 0.48,
          minDesktopWidth: 540,
          maxWidth: 760,
          child: LayoutBuilder(
            builder: (panelContext, constraints) => MediaQuery(
              data: MediaQuery.of(panelContext).copyWith(
                size: Size(constraints.maxWidth, constraints.maxHeight),
              ),
              child: page,
            ),
          ),
        ).whenComplete(() {
          _desktopPanelDepth--;
          if (page is CommunityPostDetailView &&
              _activePostId == page.post.id) {
            _activePostId = null;
            _notifyRecordClosed(AppLinkKind.communityPost, page.post.id);
          }
          if (page is CommunityDiscussionDetailView &&
              _activeDiscussionId == page.discussionId) {
            _activeDiscussionId = null;
            _notifyRecordClosed(
              AppLinkKind.communityDiscussion,
              page.discussionId,
            );
          }
        }),
      );
      return;
    }
    _subpageStack.add(_CommunitySubpageEntry(page: page, title: title));
    setState(() => _activeSubpage = page);
    widget.onSubpageChanged?.call(title, null, _closeSubpage);
  }

  void _closeSubpage() {
    if (_desktopPanelDepth > 0) {
      Navigator.of(context, rootNavigator: true).maybePop();
      return;
    }
    final popped =
        _subpageStack.isNotEmpty ? _subpageStack.removeLast() : null;
    if (_subpageStack.isNotEmpty) {
      final prev = _subpageStack.last;
      final prevPost = prev.page is CommunityPostDetailView
          ? (prev.page as CommunityPostDetailView).post
          : null;
      final prevDiscId = prev.page is CommunityDiscussionDetailView
          ? (prev.page as CommunityDiscussionDetailView).discussionId
          : null;
      _activePostId = prevPost?.id;
      _activeDiscussionId = prevDiscId;
      setState(() => _activeSubpage = prev.page);
      widget.onSubpageChanged?.call(prev.title, null, _closeSubpage);
      if (prevPost != null) {
        _localEchoPostId = widget.onOpenRecord != null ? prevPost.id : null;
        widget.onOpenRecord?.call(
          AppLinkRef(
            kind: AppLinkKind.communityPost,
            id: prevPost.id,
            title: 'Post',
            isPublicContext: true,
          ),
        );
      } else if (prevDiscId != null) {
        final prevDisc = _discussionsRepo.isDisposed
            ? null
            : _discussionsRepo.findById(prevDiscId);
        _localEchoDiscussionId =
            widget.onOpenRecord != null ? prevDiscId : null;
        widget.onOpenRecord?.call(
          AppLinkRef(
            kind: AppLinkKind.communityDiscussion,
            id: prevDiscId,
            title: prevDisc?.title ?? 'Topic Discussion',
            isPublicContext: true,
          ),
        );
      } else if (popped?.page is CommunityPostDetailView) {
        _notifyRecordClosed(
          AppLinkKind.communityPost,
          (popped!.page as CommunityPostDetailView).post.id,
        );
      } else if (popped?.page is CommunityDiscussionDetailView) {
        _notifyRecordClosed(
          AppLinkKind.communityDiscussion,
          (popped!.page as CommunityDiscussionDetailView).discussionId,
        );
      }
    } else {
      _activePostId = null;
      _activeDiscussionId = null;
      setState(() => _activeSubpage = null);
      if (popped?.page is CommunityPostDetailView) {
        _notifyRecordClosed(
          AppLinkKind.communityPost,
          (popped!.page as CommunityPostDetailView).post.id,
        );
      } else if (popped?.page is CommunityDiscussionDetailView) {
        _notifyRecordClosed(
          AppLinkKind.communityDiscussion,
          (popped!.page as CommunityDiscussionDetailView).discussionId,
        );
      }
      widget.onSubpageChanged?.call(null, null, null);
    }
  }

  void _notifyRecordClosed(AppLinkKind kind, String id) {
    if (!mounted) return;
    if (kind == AppLinkKind.communityDiscussion &&
        _postPanelOpen &&
        _activePostId != null) {
      final activePostId = _activePostId!;
      _localEchoPostId = widget.onOpenRecord != null ? activePostId : null;
      widget.onOpenRecord?.call(
        AppLinkRef(
          kind: AppLinkKind.communityPost,
          id: activePostId,
          title: 'Post',
          isPublicContext: true,
        ),
      );
      return;
    }
    if (kind == AppLinkKind.communityPost &&
        _discussionPanelOpen &&
        _activeDiscussionId != null) {
      final activeDiscId = _activeDiscussionId!;
      final activeDisc = _discussionsRepo.isDisposed
          ? null
          : _discussionsRepo.findById(activeDiscId);
      _localEchoDiscussionId =
          widget.onOpenRecord != null ? activeDiscId : null;
      widget.onOpenRecord?.call(
        AppLinkRef(
          kind: AppLinkKind.communityDiscussion,
          id: activeDiscId,
          title: activeDisc?.title ?? 'Topic Discussion',
          isPublicContext: true,
        ),
      );
      return;
    }
    widget.onCloseRecord?.call(
      AppLinkRef(
        kind: kind,
        id: id,
        title: kind == AppLinkKind.communityDiscussion
            ? 'Topic Discussion'
            : 'Post',
        isPublicContext: true,
      ),
    );
  }

  void _handleTagTap(String tag) {
    final String trimmed = tag.trim();
    if (trimmed.startsWith(r'$')) {
      final String symbol = trimmed.substring(1).trim().toUpperCase();
      if (symbol.isNotEmpty && widget.onOpenRef != null) {
        _openLinkedFeature(
          AppLinkRef(kind: AppLinkKind.ticker, id: symbol, title: symbol),
        );
        return;
      }
    }
    if (trimmed.startsWith('alphajournal://') ||
        trimmed.startsWith('http://') ||
        trimmed.startsWith('https://')) {
      final AppLinkRef? target = AppDeepLink.tryParseUrl(trimmed);
      if (target != null) {
        if (target.kind == AppLinkKind.communityPost) {
          final CommunityPost? post = _repo.loadPostById(target.id);
          if (post != null) {
            _openPostDetail(post);
            return;
          }
        }
        if (target.kind == AppLinkKind.communityDiscussion) {
          _openDiscussionById(target.id);
          return;
        }
        if (widget.onOpenRef != null) {
          _openLinkedFeature(target.copyWith(isPublicContext: true));
          return;
        }
      }
      final Uri? externalUri = Uri.tryParse(trimmed);
      if (externalUri != null &&
          (externalUri.scheme == 'https' || externalUri.scheme == 'http')) {
        unawaited(() async {
          try {
            final bool opened = await launchUrl(
              externalUri,
              mode: LaunchMode.externalApplication,
            );
            if (opened) return;
          } catch (_) {}
          await Clipboard.setData(ClipboardData(text: trimmed));
          if (!mounted) return;
          UiToast.info(context, title: 'Link Copied', message: trimmed);
        }());
        return;
      }
      Clipboard.setData(ClipboardData(text: trimmed));
      UiToast.info(context, title: 'Link Copied', message: trimmed);
      return;
    }
    if (trimmed.startsWith('@')) {
      final String cleanHandle = trimmed.substring(1).trim().toLowerCase();
      if (cleanHandle.isEmpty) return;
      for (final CommunityAuthor a in <CommunityAuthor>[
        ..._repo.suggestedTraders,
        ..._repo.allKnownAuthors,
      ]) {
        if (a.cleanHandle.toLowerCase() == cleanHandle ||
            a.handle.toLowerCase().replaceFirst('@', '') == cleanHandle) {
          _openAuthorProfile(a);
          return;
        }
      }
      if (_currentAuthor.cleanHandle.toLowerCase() == cleanHandle) {
        _openAuthorProfile(_currentAuthor);
        return;
      }
      final List<CommunityPost> matchingPosts = _repo.postsForAuthor(
        cleanHandle,
      );
      if (matchingPosts.isNotEmpty) {
        _openAuthorProfile(matchingPosts.first.author);
        return;
      }
      // Resolve non-cached @mentions via Supabase instead of opening a topic page.
      unawaited(() async {
        final CommunityAuthor? resolved = await _repo.fetchAuthorByHandle(
          cleanHandle,
        );
        if (!mounted) return;
        if (resolved != null) {
          _openAuthorProfile(resolved);
        } else {
          UiToast.info(
            context,
            title: 'Trader not found',
            message: 'No active profile found for @$cleanHandle.',
          );
        }
      }());
      return;
    }
    _openHashtagPage(trimmed);
  }

  void _openPostDetail(CommunityPost post) {
    if (!post.isPublic && post.author.id != _currentAuthor.id) {
      UiToast.error(
        context,
        title: 'Post unavailable',
        message: 'The post is private or was removed.',
      );
      return;
    }
    final existingRoute = _postPanelRoute;
    if (existingRoute != null &&
        existingRoute.isActive &&
        !existingRoute.isCurrent) {
      existingRoute.navigator?.popUntil((route) => route == existingRoute);
    }
    if (_activePostId == post.id &&
        (_postPanelOpen || _activeSubpage is CommunityPostDetailView)) {
      return;
    }
    _postRequestVersion++;
    _pendingPostId = null;
    _activePostId = post.id;
    if (widget.openRequest?.id == post.id) {
      _lastHandledRequestSeq = widget.openRequest!.seq;
    }

    // Establish the open state before the app echoes a deep-link route update.
    final desktop = context.uiRes.isDesktop;
    final alreadyOpen = _postPanelOpen;
    if (desktop) {
      _postPanelOpen = true;
      _panelPost.value = post;
    }
    _localEchoPostId = widget.onOpenRecord != null ? post.id : null;
    widget.onOpenRecord?.call(
      AppLinkRef(
        kind: AppLinkKind.communityPost,
        id: post.id,
        title: 'Post',
        isPublicContext: true,
      ),
    );
    if (!desktop) {
      _openSubpage(title: 'Post', page: _postDetail(post));
      return;
    }
    if (alreadyOpen) {
      return; // Change the current panel's content, never stack the same route.
    }
    final int token = ++_postPanelToken;
    _desktopPanelDepth++;
    unawaited(
      showSettingsSideSheet<void>(
        context,
        title: 'Post',
        desktopWidthRatio: .48,
        minDesktopWidth: 540,
        maxWidth: 760,
        child: Builder(
          builder: (panelContext) {
            if (_postPanelToken == token) {
              _postPanelRoute = ModalRoute.of(panelContext);
            }
            return LayoutBuilder(
              builder: (context, constraints) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(size: constraints.biggest),
                child: ValueListenableBuilder<CommunityPost?>(
                  valueListenable: _panelPost,
                  builder: (context, post, _) => !mounted || post == null
                      ? const SizedBox.shrink()
                      : _postDetail(post),
                ),
              ),
            );
          },
        ),
      ).whenComplete(() {
        _desktopPanelDepth--;
        if (_postPanelToken == token) {
          final closedId = _activePostId ?? post.id;
          _postPanelOpen = false;
          _postPanelRoute = null;
          _activePostId = null;
          if (mounted) {
            _panelPost.value = null;
            _notifyRecordClosed(AppLinkKind.communityPost, closedId);
          }
        }
      }),
    );
  }

  Widget _postDetail(CommunityPost post) => CommunityPostDetailView(
    key: ValueKey(post.id),
    post: post,
    repository: _repo,
    currentUser: _currentAuthor,
    onAuthorTap: _openAuthorProfile,
    onStartDirectMessage: widget.onStartDirectMessage == null
        ? null
        : _startDirectMessage,
    onBack: _closeSubpage,
    showHeader: !widget.embedInScaffold,
    onOpenRef: _openLinkedFeature,
    onTagTap: _handleTagTap,
    onPostTap: _openPostDetail,
  );

  void _dismissPostPanel() {
    _postPanelToken++;
    _postPanelOpen = false;
    _activePostId = null;
    final route = _postPanelRoute;
    _postPanelRoute = null;
    if (route == null || !route.isActive) return;
    final navigator = route.navigator;
    navigator?.popUntil((candidate) => candidate == route);
    navigator?.removeRoute(route);
  }

  void _dismissDiscussionPanel() {
    _discussionPanelToken++;
    _discussionPanelOpen = false;
    _activeDiscussionId = null;
    final route = _discussionPanelRoute;
    _discussionPanelRoute = null;
    if (route == null || !route.isActive) return;
    final navigator = route.navigator;
    navigator?.popUntil((candidate) => candidate == route);
    navigator?.removeRoute(route);
  }

  void _openLinkedFeature(AppLinkRef ref) {
    if (ref.kind == AppLinkKind.communityDiscussion) {
      _openDiscussionById(ref.id);
      return;
    }
    if (ref.kind == AppLinkKind.note ||
        ref.kind == AppLinkKind.journal ||
        ref.kind == AppLinkKind.strategy) {
      final String? originPostId = ref.originPostId;
      final CommunityPost? originPost = originPostId == null
          ? null
          : _repo.loadPostById(originPostId);
      unawaited(
        PublicRecordDetailModal.show(
          context,
          ref: ref.copyWith(isPublicContext: true),
          onOpenRef: _openLinkedFeature,
          onOpenEditor: widget.onOpenWriting == null
              ? null
              : () =>
                    widget.onOpenWriting!(ref.copyWith(isPublicContext: false)),
          initiallySaved: originPost?.bookmarked ?? false,
          onSaveChanged: originPostId == null
              ? null
              : (bool saved) async {
                  final CommunityPost? current = _repo.loadPostById(
                    originPostId,
                  );
                  if (current?.bookmarked != saved) {
                    await _repo.setBookmark(originPostId, saved);
                  }
                },
        ),
      );
      return;
    }
    _dismissDiscussionPanel();
    _dismissPostPanel();
    widget.onOpenRef?.call(ref);
  }

  void _startDirectMessage(AppTrader trader) {
    _dismissDiscussionPanel();
    _dismissPostPanel();
    widget.onStartDirectMessage?.call(trader);
  }

  bool _isMe(CommunityAuthor author) {
    final ownIds = <String>{_currentAuthor.id, _repo.currentAuthor.id}
      ..remove('');
    if (author.id.isNotEmpty && ownIds.contains(author.id)) return true;
    final handle = author.handle.toLowerCase().replaceFirst('@', '').trim();
    if (handle.isEmpty) return false;
    return <String>{_currentAuthor.handle, _repo.currentAuthor.handle}
        .map((value) => value.toLowerCase().replaceFirst('@', '').trim())
        .where((value) => value.isNotEmpty)
        .contains(handle);
  }

  void _openAuthorProfile(CommunityAuthor author) {
    final bool isMe = _isMe(author);
    if (context.uiRes.isDesktop && _activeSubpage == null) {
      _desktopPanelDepth++;
      unawaited(
        CommunityProfileView.showOverlay(
          context,
          author: author,
          repository: _repo,
          isCurrentUser: isMe,
          onPostTap: _openPostDetail,
          onOpenRef: _openLinkedFeature,
          onDirectMessage: widget.onStartDirectMessage == null
              ? null
              : _startDirectMessage,
        ).whenComplete(() {
          _desktopPanelDepth--;
        }),
      );
      return;
    }
    _openSubpage(
      title: author.displayName,
      page: CommunityProfileView(
        author: author,
        repository: _repo,
        isCurrentUser: isMe,
        showHeader: !widget.embedInScaffold,
        onBack: _closeSubpage,
        onPostTap: _openPostDetail,
        onOpenRef: _openLinkedFeature,
        onDirectMessage: widget.onStartDirectMessage == null
            ? null
            : _startDirectMessage,
      ),
    );
  }

  void _openNetworkPage() {
    _openSubpage(
      title: 'Network',
      page: CommunityFollowView(
        repository: _repo,
        onAuthorTap: _openAuthorProfile,
      ),
    );
  }

  void _openNewsPage() {
    _openSubpage(
      title: 'Market Wire',
      page: CommunityMarketWirePage(
        category: 'Market Wire',
        items: _repo.news,
        snapshot: _repo.marketSnapshot,
        showHeader: false,
      ),
    );
  }

  void _openHashtagPage(String tag) {
    final displayTitle = tag.trim().toLowerCase().startsWith('topic:')
        ? tag.trim().substring(6).trim()
        : tag.trim();
    _openSubpage(
      title: displayTitle,
      page: CommunityHashtagPage(
        tag: tag,
        repository: _repo,
        discussionsRepo: _discussionsRepo,
        currentUser: _currentAuthor,
        onPostTap: _openPostDetail,
        onOpenDiscussion: _openDiscussionDetail,
        onShareDiscussionToFeed: _openShareDiscussionToFeed,
        onAuthorTap: _openAuthorProfile,
        onBack: _closeSubpage,
        onOpenRef: _openLinkedFeature,
        onTagTap: _handleTagTap,
      ),
    );
  }

  void _openSearchPage() {
    _openSubpage(
      title: 'Search',
      page: CommunitySearchPage(
        repository: _repo,
        currentUser: _currentAuthor,
        onPostTap: _openPostDetail,
        onAuthorTap: _openAuthorProfile,
        onHashtagTap: _handleTagTap,
        onBack: _closeSubpage,
        onOpenRef: _openLinkedFeature,
      ),
    );
  }

  void _openInboxView() {
    _openSubpage(
      title: 'Messages',
      page: CommunityInboxView(
        repository: _repo,
        currentUser: _currentAuthor,
        onBack: _closeSubpage,
      ),
    );
  }

  void _openDiscussionDetail(CommunityDiscussion disc) {
    _openDiscussionById(disc.id, initialDiscussion: disc);
  }

  void _openDiscussionById(
    String discussionId, {
    CommunityDiscussion? initialDiscussion,
  }) {
    if (!mounted || _discussionsRepo.isDisposed) return;
    final bool desktop = MediaQuery.sizeOf(context).width >= 905;
    final existingRoute = _discussionPanelRoute;
    if (desktop &&
        _activeDiscussionId == discussionId &&
        existingRoute != null &&
        existingRoute.isActive &&
        !existingRoute.isCurrent) {
      existingRoute.navigator?.popUntil((route) => route == existingRoute);
      return;
    }
    if (_activeDiscussionId == discussionId &&
        (_discussionPanelOpen ||
            _activeSubpage is CommunityDiscussionDetailView)) {
      return;
    }
    _postRequestVersion++;
    _pendingDiscussionId = null;
    if (desktop && _discussionPanelOpen) {
      _dismissDiscussionPanel();
    }
    _activeDiscussionId = discussionId;
    if (widget.openRequest?.kind == AppLinkKind.communityDiscussion &&
        widget.openRequest?.id == discussionId) {
      _lastHandledRequestSeq = widget.openRequest!.seq;
    }
    if (desktop) {
      _discussionPanelOpen = true;
    }
    final resolved =
        initialDiscussion ?? _discussionsRepo.findById(discussionId);
    _localEchoDiscussionId = widget.onOpenRecord != null ? discussionId : null;
    widget.onOpenRecord?.call(
      AppLinkRef(
        kind: AppLinkKind.communityDiscussion,
        id: discussionId,
        title: resolved?.title ?? 'Topic Discussion',
        isPublicContext: true,
      ),
    );
    Widget buildDetail(BuildContext detailContext) =>
        CommunityDiscussionDetailView(
          key: ValueKey<String>('disc-detail-$discussionId'),
          discussionId: discussionId,
          initialDiscussion: resolved,
          discussionsRepo: _discussionsRepo,
          communityRepo: _repo,
          currentUser: _currentAuthor,
          onShareToFeed: _openShareDiscussionToFeed,
          onAuthorTap: _openAuthorProfile,
          onTagTap: _handleTagTap,
          onTopicTap: (topic) => _handleTagTap('topic:$topic'),
          onOpenRef: _openLinkedFeature,
          onDeleted: () {
            if (!desktop) {
              _closeSubpage();
            } else {
              Navigator.of(detailContext).maybePop();
            }
          },
        );
    if (!desktop) {
      _openSubpage(
        title: resolved != null
            ? 'Discussion #${resolved.discussionNumber}'
            : 'Discussion',
        page: buildDetail(context),
      );
      return;
    }
    final int token = ++_discussionPanelToken;
    _desktopPanelDepth++;
    unawaited(
      showSettingsSideSheet<void>(
        context,
        title: resolved != null
            ? 'Discussion #${resolved.discussionNumber}'
            : 'Topic Discussion',
        subtitle: resolved != null
            ? '${resolved.topicEmoji} ${resolved.topicName} · ${resolved.category.label}'
            : null,
        desktopWidthRatio: .52,
        minDesktopWidth: 560,
        maxWidth: 820,
        child: Builder(
          builder: (panelContext) {
            if (_discussionPanelToken == token) {
              _discussionPanelRoute = ModalRoute.of(panelContext);
            }
            if (!mounted || _discussionsRepo.isDisposed) {
              return const SizedBox.shrink();
            }
            return LayoutBuilder(
              builder: (ctx, constraints) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(size: constraints.biggest),
                child: buildDetail(panelContext),
              ),
            );
          },
        ),
      ).whenComplete(() {
        _desktopPanelDepth--;
        if (_discussionPanelToken == token) {
          _discussionPanelOpen = false;
          _discussionPanelRoute = null;
          _activeDiscussionId = null;
          if (mounted) {
            _notifyRecordClosed(AppLinkKind.communityDiscussion, discussionId);
          }
        }
      }),
    );
  }

  void _openShareDiscussionToFeed(CommunityDiscussionSummary summary) {
    if (context.uiRes.isMobile) {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: context.ui.colors.overlay,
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
                    author: _currentAuthor,
                    repository: _repo,
                    initialSharedDiscussion: summary,
                    isDrawerTile: true,
                    onPostCreated: () => Navigator.of(ctx).pop(),
                    onClose: () => Navigator.of(ctx).pop(),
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
        title: 'Share Discussion to Feed',
        subtitle:
            'Bring traders from the feed into ${summary.topicEmoji} ${summary.topicName}',
        desktopWidthRatio: 0.52,
        maxWidth: 720,
        minDesktopWidth: 540,
        scrollable: true,
        child: CommunityComposerCard(
          author: _currentAuthor,
          repository: _repo,
          initialSharedDiscussion: summary,
          onPostCreated: () => Navigator.of(context).pop(),
          onClose: () => Navigator.of(context).pop(),
        ),
      );
    }
  }

  void _openModerationListPage() {
    showSettingsSideSheet<void>(
      context,
      title: 'Muted & Blocked Accounts',
      subtitle: 'Review restricted and muted trader profiles',
      desktopWidthRatio: 0.44,
      maxWidth: 620,
      minDesktopWidth: 460,
      child: CommunityModerationListPage(repository: _repo, isEmbedded: true),
    );
  }

  // -------------------------------------------------------------------------
  // Mobile compose
  // -------------------------------------------------------------------------

  Future<void> _showComposer({
    ComposerMode initialMode = ComposerMode.post,
  }) async {
    final allowed = await CustomerLimitations.checkCanCreateCommunityPost(
      context,
      todayPostCount: _repo.todayPostCountForAuthor(_currentAuthor.id),
    );
    if (!allowed || !mounted) return;
    if (context.uiRes.isMobile) {
      _showMobileComposer(initialMode: initialMode);
    } else {
      showSettingsSideSheet<void>(
        context,
        title: 'Create Post',
        subtitle: 'Share your thesis, trade setup, or questions with traders',
        desktopWidthRatio: 0.52,
        maxWidth: 720,
        minDesktopWidth: 540,
        scrollable: true,
        child: CommunityComposerCard(
          author: _currentAuthor,
          repository: _repo,
          initialMode: initialMode,
          onPostCreated: () => Navigator.of(context).pop(),
        ),
      );
    }
  }

  void _showMobileComposer({ComposerMode initialMode = ComposerMode.post}) {
    final UiTheme theme = context.ui;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: theme.colors.overlay,
      builder: (BuildContext ctx) => CommunityDensityScope(
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.90,
              ),
              child: SingleChildScrollView(
                child: CommunityComposerCard(
                  author: _currentAuthor,
                  repository: _repo,
                  initialMode: initialMode,
                  isDrawerTile: true,
                  onPostCreated: () => Navigator.of(ctx).pop(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // Root build
  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // One density scope rescales the entire section (embedded views + every
    // `setState`-swapped subpage). The [Builder] re-resolves `context` beneath
    // the scope so the shell's own chrome is compacted too.
    return CommunityDensityScope(
      child: Builder(
        builder: (BuildContext context) {
          if (_activeSubpage != null) return _activeSubpage!;

          final UiTheme theme = context.ui;
          final UiResponsive r = context.uiRes;
          final Widget layout = r.isMobile
              ? _buildMobileLayout(context)
              : (r.isTablet
                    ? _buildTabletLayout(context)
                    : _buildDesktopLayout(context));

          final bool isMobile = r.isMobile;
          final bool useDock = r.usesDockShell;
          final bool onFeedTab = _tabController.index == 0;
          final double safeBottom = MediaQuery.paddingOf(context).bottom;
          final bool compactAndroid =
              !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
          final double dockMargin = compactAndroid ? 8.0 : 16.0;
          // Align phone & tablet floating buttons flush with the bottom dock baseline.
          final double floatingBottom = useDock
              ? (widget.embedInScaffold
                    ? (safeBottom + dockMargin)
                    : (context.sz(74) + safeBottom))
              : context.sp(theme.spacing.lg);
          final double floatingRight = useDock
              ? AppMobileDockMetrics.of(context).edgeInset
              : context.sp(theme.spacing.lg);

          return Stack(
            children: <Widget>[
              if (!isMobile && !widget.embedInScaffold)
                Column(
                  children: [
                    _buildTopTabBar(context, showIcons: r.isTablet),
                    Expanded(child: layout),
                  ],
                )
              else
                layout,
              Positioned(
                right: floatingRight,
                bottom: floatingBottom,
                child: CommunityCopilotLauncher(
                  onCompose: _showComposer,
                  showCompose: onFeedTab && (useDock || _feedScrolledPastHeader),
                  syncWithMobileDock: useDock,
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // -------------------------------------------------------------------------
  // Tab page list
  // -------------------------------------------------------------------------

  List<Widget> _buildTabPages() => <Widget>[
    // 0 — Feed
    CommunityFeedView(
      repository: _repo,
      currentUser: _currentAuthor,
      onPostTap: _openPostDetail,
      onAuthorTap: _openAuthorProfile,
      onCompose: _showComposer,
      onOpenRef: _openLinkedFeature,
      onTagTap: _handleTagTap,
      onScrolledPastHeaderChanged: (bool scrolled) {
        if (_feedScrolledPastHeader != scrolled && mounted) {
          setState(() => _feedScrolledPastHeader = scrolled);
        }
      },
      searchQuery: widget.searchQuery,
    ),
    // 1 — Explore
    CommunityExploreView(
      repository: _repo,
      onPostTap: _openPostDetail,
      onAuthorTap: _openAuthorProfile,
      onOpenRef: _openLinkedFeature,
      onTagTap: _handleTagTap,
      onSearchTap: _openSearchPage,
      searchQuery: widget.searchQuery,
    ),
    // 2 — Network
    CommunityFollowView(
      repository: _repo,
      onAuthorTap: _openAuthorProfile,
      searchQuery: widget.searchQuery,
    ),
    // 3 — My Profile
    CommunityProfileView(
      author: _currentAuthor,
      repository: _repo,
      isCurrentUser: true,
      onBack: null,
      onPostTap: _openPostDetail,
      onOpenRef: _openLinkedFeature,
      onExploreNetwork: () => _tabController.animateTo(2),
      onCreatePost: () => _showComposer(),
      onEditProfile: () {
        showSettingsSideSheet<void>(
          context,
          title: 'Edit Profile',
          subtitle: 'Update your trader photo, handle, and bio',
          child: ProfileSettingsPage(communityRepository: _repo),
        );
      },
    ),
    // 4 — Bookmarks (tablet/desktop only; not in mobile bottom nav)
    CommunityBookmarksView(
      repository: _repo,
      currentUser: _currentAuthor,
      onPostTap: _openPostDetail,
      onAuthorTap: _openAuthorProfile,
      onOpenRef: _openLinkedFeature,
      onTagTap: _handleTagTap,
    ),
    // 5 — Discussions (GitHub Discussions-style Topic Forums)
    CommunityDiscussionsBoardView(
      discussionsRepo: _discussionsRepo,
      communityRepo: _repo,
      currentUser: _currentAuthor,
      onOpenDiscussion: _openDiscussionDetail,
      onShareDiscussionToFeed: _openShareDiscussionToFeed,
      onTopicTap: (topic) => _handleTagTap('topic:$topic'),
      onTagTap: _handleTagTap,
    ),
  ];

  // =========================================================================
  // MOBILE LAYOUT  (< 600 px)
  // =========================================================================

  Widget _buildMobileLayout(BuildContext context) {
    final UiTheme theme = context.ui;

    if (widget.embedInScaffold) {
      return TabBarView(
        controller: _tabController,
        physics: const NeverScrollableScrollPhysics(),
        children: _buildTabPages(),
      );
    }

    return Scaffold(
      backgroundColor: theme.colors.background,
      appBar: AppBar(
        backgroundColor: theme.colors.surface,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: context.sp(theme.spacing.md),
        title: Row(
          children: <Widget>[
            UiAvatar(
              name: _currentAuthor.displayName,
              imageUrl: _currentAuthor.avatarUrl,
              size: UiSize.xs,
            ),
            SizedBox(width: context.sp(theme.spacing.sm)),
            Text(
              _mobileNavTabs[_mobileNavIndex].label,
              style: context.uiText.heading.copyWith(
                fontSize: context.fs(16),
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        actions: <Widget>[
          UiIconButton(
            icon: Icons.search_rounded,
            size: UiSize.xs,
            tooltip: 'Search',
            onPressed: _openSearchPage,
          ),
          UiIconButton(
            icon: Icons.mail_outline_rounded,
            size: UiSize.xs,
            tooltip: 'Messages',
            onPressed: _openInboxView,
          ),
          UiIconButton(
            icon: Icons.shield_outlined,
            size: UiSize.xs,
            tooltip: 'Moderation',
            onPressed: _openModerationListPage,
          ),
          SizedBox(width: context.sp(theme.spacing.xs)),
        ],
        bottom: PreferredSize(
          preferredSize: Size.fromHeight(theme.borders.hairline),
          child: Container(
            color: theme.colors.border.withValues(alpha: 0.6),
            height: theme.borders.hairline,
          ),
        ),
      ),
      // Combined dock in root stack handles both AI and Compose
      floatingActionButton: null,
      bottomNavigationBar: _buildBottomNavBar(theme),
      body: SafeArea(
        bottom: false, // bottom nav handles its own safe-area inset
        child: TabBarView(
          controller: _tabController,
          // Disable swipe — bottom nav is the primary gesture on mobile.
          physics: const NeverScrollableScrollPhysics(),
          children: _buildTabPages(),
        ),
      ),
    );
  }

  Widget _buildBottomNavBar(UiTheme theme) {
    return NavigationBar(
      selectedIndex: _mobileNavIndex,
      onDestinationSelected: (int i) {
        setState(() {
          _mobileNavIndex = i;
          _tabController.index = i;
        });
      },
      backgroundColor: theme.colors.surface,
      indicatorColor: theme.colors.primary.withValues(alpha: 0.12),
      labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
      destinations: _mobileNavTabs.map((_CommunityTab tab) {
        return NavigationDestination(icon: Icon(tab.icon), label: tab.label);
      }).toList(),
    );
  }

  // =========================================================================
  // TABLET LAYOUT  (600–904 px)
  // =========================================================================

  Widget _buildTabletLayout(BuildContext context) {
    final UiTheme theme = context.ui;
    final double safeTop = MediaQuery.paddingOf(context).top;
    final double dockClearance = AppMobileDockMetrics.bottomClearance(context);
    final double sidePad = context.sp(theme.spacing.md);

    return Scaffold(
      backgroundColor: theme.colors.background,
      body: Column(
        children: <Widget>[
          if (!widget.embedInScaffold) _buildTopTabBar(context, showIcons: true),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // Feed column (Twitter/X style: max 700px).
                Expanded(
                  flex: 3,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: context.sz(700)),
                      child: TabBarView(
                        controller: _tabController,
                        physics: const NeverScrollableScrollPhysics(),
                        children: _buildTabPages(),
                      ),
                    ),
                  ),
                ),
                // Narrow sidebar — no Who-to-Follow to save horizontal space.
                SizedBox(
                  width: context.sz(260),
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(
                          color: theme.colors.border,
                          width: theme.borders.hairline,
                        ),
                      ),
                    ),
                    child: Scrollbar(
                      controller: _tabletSidebarController,
                      child: SingleChildScrollView(
                        controller: _tabletSidebarController,
                        padding: EdgeInsets.fromLTRB(
                          sidePad,
                          safeTop + sidePad,
                          sidePad,
                          sidePad + dockClearance,
                        ),
                        child: CommunitySidebar(
                          repository: _repo,
                          discussionsRepo: _discussionsRepo,
                          onDiscussionTap: _openDiscussionDetail,
                          onViewAllDiscussions: () =>
                              _tabController.animateTo(5),
                          onFollow: (author) => _repo.toggleFollow(author.id),
                          onAuthorTap: _openAuthorProfile,
                          onShowMore: _openNetworkPage,
                          onNewsShowMore: _openNewsPage,
                          onExplore: () => _tabController.animateTo(1),
                          onPostTap: _openPostDetail,
                          onSearchTap: _openSearchPage,
                          onSearchSubmitted: (q) => _openHashtagPage(
                            q.startsWith('\$') || q.startsWith('#')
                                ? q
                                : '\$$q',
                          ),
                          showWhoToFollow: false,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // DESKTOP LAYOUT  (≥ 905 px)
  // =========================================================================

  Widget _buildDesktopLayout(BuildContext context) {
    final UiTheme theme = context.ui;

    return Scaffold(
      backgroundColor: theme.colors.background,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // Panel 1: Centered Panel (takes all remaining space, hosting full-width top bar and centered 700px cards)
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
              child: TabBarView(
                controller: _tabController,
                physics: const NeverScrollableScrollPhysics(),
                children: _buildTabPages(),
              ),
            ),
          ),

          // Panel 2: Right-side Container (docked firmly to the right side of the screen)
          SizedBox(
            width: context.sz(340),
            child: Scrollbar(
              controller: _desktopSidebarController,
              child: SingleChildScrollView(
                controller: _desktopSidebarController,
                padding: EdgeInsets.fromLTRB(
                  context.sp(theme.spacing.md),
                  MediaQuery.paddingOf(context).top +
                      context.sp(theme.spacing.md),
                  context.sp(theme.spacing.md),
                  context.sp(theme.spacing.md) +
                      AppMobileDockMetrics.bottomClearance(context),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    CommunitySidebar(
                      repository: _repo,
                      discussionsRepo: _discussionsRepo,
                      onDiscussionTap: _openDiscussionDetail,
                      onViewAllDiscussions: () => _tabController.animateTo(5),
                      onFollow: (author) => _repo.toggleFollow(author.id),
                      onAuthorTap: _openAuthorProfile,
                      onShowMore: _openNetworkPage,
                      onNewsShowMore: _openNewsPage,
                      onExplore: () => _tabController.animateTo(1),
                      onPostTap: _openPostDetail,
                      onSearchTap: _openSearchPage,
                      onSearchSubmitted: (q) => _openHashtagPage(
                        q.startsWith('\$') || q.startsWith('#') ? q : '\$$q',
                      ),
                      showWhoToFollow: true,
                    ),
                    if (_tabController.index <= 1) ...<Widget>[
                      SizedBox(height: context.sp(theme.spacing.md)),
                      AdSlot(
                        placement: AdPlacement.communityRail,
                        contentReady:
                            _repo.forYouPosts
                                .where(
                                  (p) =>
                                      p.isPublic &&
                                      p.moderationStatus.trim().toLowerCase() ==
                                          'approved',
                                )
                                .length >=
                            5,
                        previewContentReady: true,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // Shared top tab bar  (tablet + desktop)
  // =========================================================================

  /// [showIcons] — true on tablet (icon + label), false on desktop (text only).
  Widget _buildTopTabBar(BuildContext context, {required bool showIcons}) =>
      UiTabs(
        items: [
          for (final tab in _hubTabs)
            UiTabItem(label: tab.label, icon: showIcons ? tab.icon : null),
        ],
        index: _tabController.index,
        onChanged: _tabController.animateTo,
        scrollable: true,
        showPanel: false,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            UiIconButton(
              icon: Icons.search_rounded,
              size: UiSize.xs,
              tooltip: 'Search AlphaJournal',
              onPressed: _openSearchPage,
            ),
            UiIconButton(
              icon: Icons.mail_outline_rounded,
              size: UiSize.xs,
              tooltip: 'Direct Messages',
              onPressed: _openInboxView,
            ),
            UiIconButton(
              icon: Icons.shield_outlined,
              size: UiSize.xs,
              tooltip: 'Moderation & Safety',
              onPressed: _openModerationListPage,
            ),
          ],
        ),
      );
}

// ---------------------------------------------------------------------------
// Data class
// ---------------------------------------------------------------------------

class _CommunityTab {
  const _CommunityTab({required this.label, required this.icon});
  final String label;
  final IconData icon;
}

class _CommunitySubpageEntry {
  const _CommunitySubpageEntry({required this.page, required this.title});
  final Widget page;
  final String title;
}
