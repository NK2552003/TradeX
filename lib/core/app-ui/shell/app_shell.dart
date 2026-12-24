import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:quiet_dock/quiet_dock.dart';

import '../../flutter-ui/flutter_ui.dart';
import '../../../features/calculators/ui/calculators_screen.dart';
import '../brand/app_logo.dart';
import '../brand/app_theme_glyph.dart';
import '../models/app_models.dart';
import '../motion/app_motion.dart';
import '../motion/page_transition.dart';
import '../theme/app_theme_controller.dart';
import '../theme/app_tokens.dart';
import 'app_quiet_dock.dart';

bool get _isNativeAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Adaptive application shell.
///
/// - phone: bottom dock + top app bar
/// - tablet: icon rail + top app bar
/// - desktop: full sidebar with sections, collapsible to icons
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.sections,
    required this.selectedId,
    required this.onSelect,
    required this.child,
    this.onExternalSelect,
    this.trader,
    this.tier = AppTier.free,
    this.onSearch,
    this.searchQuery,
    this.searchHint,
    this.onSearchChanged,
    this.searchTargetKey,
    this.hideDesktopSearch = false,
    this.headerActions = const <Widget>[],
    this.onNotifications,
    this.onSettings,
    this.onAi,
    this.unreadNotifications = 0,
    this.primaryAction,
    this.primaryActionLabel,
    this.onPrimaryAction,
    this.onHelp,
    this.statusBadgeText = '',
    this.showStatusBadge = false,
    this.sidebarFooter,
    this.sidebarQuickLinks,
    this.mobilePrimaryItems,
    this.mobileMoreItems = const <AppNavItem>[],
    this.userMenuItems = const <AppNavItem>[],
    this.workspaceName,
    this.tierLabel,
    this.onLogout,
    this.onUpgrade,
    this.pageTitle,
    this.pageSectionTitle,
    this.pageIcon,
    this.onBack,
    this.pagePlaceholderBuilder,
    this.researchPanelBuilder,
    this.hideMobileTopBar = false,
    this.hideMobileDock = false,
  });

  final bool hideMobileTopBar;
  final bool hideMobileDock;

  final List<AppNavSection> sections;
  final String selectedId;
  final ValueChanged<String> onSelect;

  /// Handles navigation that leaves the current application before the dock
  /// starts a local page transition.
  final bool Function(String)? onExternalSelect;
  final Widget child;

  /// Full-height companion panel, outside the page and its header. The builder
  /// receives a close callback and an overlay flag, so navigation can dismiss
  /// a temporary drawer while leaving a docked pane open.
  final Widget Function(BuildContext context, VoidCallback close, bool overlay)?
  researchPanelBuilder;
  final AppTrader? trader;
  final AppTier tier;
  final VoidCallback? onSearch;
  final String? searchQuery;
  final String? searchHint;
  final ValueChanged<String>? onSearchChanged;
  final GlobalKey? searchTargetKey;
  final bool hideDesktopSearch;
  final List<Widget> headerActions;
  final VoidCallback? onNotifications;
  final VoidCallback? onSettings;
  final VoidCallback? onAi;
  final VoidCallback? onHelp;
  final int unreadNotifications;
  final Widget? primaryAction;
  final String? primaryActionLabel;
  final VoidCallback? onPrimaryAction;
  final String statusBadgeText;
  final bool showStatusBadge;
  final Widget? sidebarFooter;
  final Widget? sidebarQuickLinks;
  final List<AppNavItem>? mobilePrimaryItems;
  final List<AppNavItem> mobileMoreItems;
  final List<AppNavItem> userMenuItems;
  final String? workspaceName;
  final String? tierLabel;
  final VoidCallback? onLogout;
  final VoidCallback? onUpgrade;
  final IconData? pageIcon;
  final VoidCallback? onBack;

  /// Breadcrumb leaf for a [selectedId] that no [sections] entry declares. The
  /// shell owns a few surfaces the sidebar never lists — search and the inbox
  /// live behind the top bar — and without this the crumb would keep naming the
  /// dashboard while a different page is on screen.
  final String? pageTitle;

  /// Breadcrumb root that goes with [pageTitle].
  final String? pageSectionTitle;

  /// Loading stand-in for a phone destination that is not the live one.
  ///
  /// The phone shell lets the reader swipe between dock destinations, so the
  /// [PageView] asks for pages either side of the current one. Handing it the
  /// live page again would show a second copy of the screen being dragged away;
  /// building the neighbour for real would defeat lazy loading. A skeleton
  /// shaped like the destination answers both: the swipe reveals the next screen
  /// arriving, and its widget tree is only built once the swipe commits.
  ///
  /// Defaults to a generic page skeleton.
  final Widget Function(BuildContext context, AppNavItem item)?
  pagePlaceholderBuilder;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  bool _collapsed = false;
  bool _researchVisible = true;

  /// Two separate dock controllers: one for main workspace navigation, and
  /// one for the community sub-experience navigation. This prevents index
  /// cross-contamination and placeholder/skeleton flashes when toggling between
  /// the main dock and community dock.
  QuietDockController? _mainDockController;
  QuietDockController? _communityDockController;

  QuietDockController get _activeDockController {
    if (_isCommunityRoute) {
      return _communityDockController ??= QuietDockController(
        initialIndex: (_dockIndexFor(widget.selectedId) < 0)
            ? 0
            : _dockIndexFor(widget.selectedId),
      );
    }
    return _mainDockController ??= QuietDockController(
      initialIndex: (_dockIndexFor(widget.selectedId) < 0)
          ? 0
          : _dockIndexFor(widget.selectedId),
    );
  }

  bool _calculatorVisible = false;
  bool _hasEverOpenedCalculator = false;

  void _openCalculator() {
    if (widget.selectedId == 'calculators') return;
    setState(() {
      _calculatorVisible = true;
      _hasEverOpenedCalculator = true;
      _collapsed = true;
    });
  }

  void _closeCalculator() {
    setState(() {
      _calculatorVisible = false;
      _collapsed = false;
    });
  }

  void _toggleCalculator() {
    if (widget.selectedId == 'calculators') return;
    if (_calculatorVisible) {
      _closeCalculator();
    } else {
      _openCalculator();
    }
  }

  bool get _isCommunityRoute =>
      widget.selectedId == 'community' ||
      widget.selectedId.startsWith('community_');

  List<AppNavItem> get _flatItems =>
      widget.sections.expand((AppNavSection s) => s.items).toList();

  /// The (at most four) destinations the phone dock shows.
  List<AppNavItem> get _dockItems {
    if (_isCommunityRoute) {
      return const <AppNavItem>[
        AppNavItem(
          id: 'community_feed',
          label: 'Feed',
          icon: Icons.dynamic_feed_outlined,
          selectedIcon: Icons.dynamic_feed_rounded,
        ),
        AppNavItem(
          id: 'community_explore',
          label: 'Explore',
          icon: Icons.explore_outlined,
          selectedIcon: Icons.explore_rounded,
        ),
        AppNavItem(
          id: 'community_network',
          label: 'Network',
          icon: Icons.people_outline_rounded,
          selectedIcon: Icons.people_rounded,
        ),
        AppNavItem(
          id: 'community_profile',
          label: 'Profile',
          icon: Icons.person_outline_rounded,
          selectedIcon: Icons.person_rounded,
        ),
      ];
    }
    return (widget.mobilePrimaryItems ?? _flatItems.take(4).toList())
        .take(4)
        .toList();
  }

  /// Dock slot that owns [id], or -1 when no slot does.
  ///
  /// Every settings surface answers to the single `settings` slot: the sidebar
  /// lists them individually, the dock cannot.
  int _dockIndexFor(String id) {
    if (_isCommunityRoute) {
      if (id == 'community' || id == 'community_feed') return 0;
      if (id == 'community_explore') return 1;
      if (id == 'community_network') return 2;
      if (id == 'community_profile') return 3;
      return 0;
    }
    final List<AppNavItem> items = _dockItems;
    final int direct = items.indexWhere((AppNavItem item) => item.id == id);
    if (direct >= 0) return direct;
    if (id.startsWith('settings')) {
      return items.indexWhere((AppNavItem item) => item.id == 'settings');
    }
    return -1;
  }

  @override
  void initState() {
    super.initState();
    _initDockControllers();
  }

  void _initDockControllers() {
    final int mainIndex = !_isCommunityRoute
        ? _dockIndexFor(widget.selectedId)
        : 0;
    final int commIndex = _isCommunityRoute
        ? _dockIndexFor(widget.selectedId)
        : 0;
    _mainDockController ??= QuietDockController(
      initialIndex: mainIndex < 0 ? 0 : mainIndex,
    );
    _communityDockController ??= QuietDockController(
      initialIndex: commIndex < 0 ? 0 : commIndex,
    );
  }

  @override
  void reassemble() {
    super.reassemble();
    _initDockControllers();
  }

  @override
  void dispose() {
    _mainDockController?.dispose();
    _communityDockController?.dispose();
    super.dispose();
  }

  bool get _selectedHasSublist {
    for (final AppNavSection section in widget.sections) {
      for (final AppNavItem item in section.items) {
        if (item.id == widget.selectedId) {
          return item.subItems?.isNotEmpty ?? false;
        }
        if (item.subItems?.any(
              (AppNavItem sub) => sub.id == widget.selectedId,
            ) ??
            false) {
          return true;
        }
      }
    }
    return false;
  }

  void _toggleDesktopSidebar() {
    setState(() => _collapsed = !_collapsed);
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedId != widget.selectedId) {
      if (widget.selectedId == 'calculators' && _calculatorVisible) {
        _closeCalculator();
      }
      _syncDock();
    }
  }

  /// Slides the dock to whichever slot owns the new destination.
  void _syncDock() {
    final int index = _dockIndexFor(widget.selectedId);
    if (index < 0) return;
    if (_activeDockController.index != index) {
      _activeDockController.syncIndex(index);
    }
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (!mounted) return;
      _activeDockController.goToIndex(index);
    });
  }

  /// Loading stand-in for a dock slot that is not the live one.
  Widget _pagePlaceholder(BuildContext context, AppNavItem item) =>
      widget.pagePlaceholderBuilder?.call(context, item) ?? UiSkeleton.page();

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiResponsive r = context.uiRes;
    final MediaQueryData mediaQuery = MediaQuery.of(context);
    final bool keyboardVisible = mediaQuery.viewInsets.bottom > 0;

    // Phones and tablets (widths <= 1024px) render the floating QuietDock shell
    // instead of a side rail / sidebar; wider desktop viewports render the
    // collapsible desktop sidebar.
    final bool useDock = r.usesDockShell;

    // One page slot: the chrome around a screen, plus the transition between
    // whatever two things occupy it. On dock viewports every dock slot builds
    // its own, so a slot can cross-fade its skeleton into the real screen
    // independently of its neighbours.
    Widget surface({required Widget child, required String childKey}) {
      final BorderRadius borderRadius = context.radius(theme.radii.xl);
      final Widget switcher = UiStaggeredPageTransition(
        child: KeyedSubtree(key: ValueKey<String>(childKey), child: child),
      );

      return Container(
        key: const ValueKey<String>('app-content-surface'),
        margin: useDock
            ? EdgeInsets.zero
            : EdgeInsets.fromLTRB(
                0,
                0,
                context.sp(theme.spacing.xs + 3),
                context.sp(theme.spacing.xs + 3),
              ),
        decoration: useDock
            ? null
            : BoxDecoration(
                borderRadius: borderRadius,
                border: Border.all(
                  color: theme.colors.border,
                  width: theme.borders.hairline,
                ),
              ),
        child: useDock
            ? RepaintBoundary(child: switcher)
            : ClipRRect(
                borderRadius: borderRadius,
                clipBehavior: Clip.antiAlias,
                child: RepaintBoundary(child: switcher),
              ),
      );
    }

    final String surfaceKey = widget.child.key != null
        ? 'page_${widget.selectedId}_${widget.child.key}'
        : 'page_${widget.selectedId}';
    final Widget contentSurface = surface(
      child: widget.child,
      childKey: surfaceKey,
    );

    void openResearchOverlay() {
      UiDrawer.show<void>(
        context,
        title: 'Research desk',
        showHeader: false,
        contentPadding: EdgeInsets.zero,
        scrollable: false,
        child: Builder(
          builder: (overlayContext) => widget.researchPanelBuilder!(
            overlayContext,
            () => Navigator.of(overlayContext).pop(),
            true,
          ),
        ),
      );
    }

    Widget topBar({bool researchVisible = false, VoidCallback? onResearch}) =>
        AppTopBar(
          researchVisible: researchVisible,
          onResearch: onResearch,
          onCalculator: (useDock || widget.selectedId == 'calculators')
              ? null
              : _toggleCalculator,
          calculatorVisible: _calculatorVisible,
          trader: widget.trader,
          tier: widget.tier,
          onSearch: widget.onSearch,
          searchQuery: widget.searchQuery,
          searchHint: widget.searchHint,
          onSearchChanged: widget.onSearchChanged,
          searchTargetKey: widget.searchTargetKey,
          hideDesktopSearch: widget.hideDesktopSearch || _isCommunityRoute,
          headerActions: widget.headerActions,
          primaryAction: widget.primaryAction,
          primaryActionLabel: widget.primaryActionLabel,
          onPrimaryAction: widget.onPrimaryAction,
          onHelp: widget.onHelp,
          onLogout: widget.onLogout,
          statusBadgeText: widget.statusBadgeText,
          showStatusBadge: widget.showStatusBadge,
          onNotifications: widget.onNotifications,
          onSettings: widget.onSettings,
          onAi: widget.onAi,
          unread: widget.unreadNotifications,
          showLogo: false,
          title: widget.pageTitle,
          sectionTitle: widget.pageSectionTitle,
          selectedId: widget.selectedId,
          sections: widget.sections,
          mobilePrimaryItems: widget.mobilePrimaryItems,
          mobileMoreItems: widget.mobileMoreItems,
          pageIcon: widget.pageIcon,
          onBack: widget.onBack,
          leading: (useDock || !_selectedHasSublist)
              ? null
              : UiIconButton(
                  icon: _collapsed
                      ? Icons.view_sidebar_outlined
                      : Icons.view_sidebar_rounded,
                  size: UiSize.md,
                  iconSize: AppTopBar.headerIconSizeOf(context),
                  dimension: AppTopBar.headerButtonExtentOf(context),
                  tooltip: 'Toggle sidebar',
                  onPressed: _toggleDesktopSidebar,
                ),
        );

    if (useDock) {
      final AppMobileDockMetrics dockMetrics = AppMobileDockMetrics.of(context);
      final double dockHeight = dockMetrics.height;
      final double dockMargin = _isNativeAndroid ? 8 : 16;
      final bool hideDock = keyboardVisible || widget.hideMobileDock;
      final double mobileHeaderClearance = widget.hideMobileTopBar
          ? 0.0
          : (_isNativeAndroid ? 56.0 : 60.0);
      // Keep the real system bottom safe-area inset instead of inflating it
      // with the floating dock height so SafeArea pages never render a blank
      // dead band at the bottom of the screen. Provide top clearance for the
      // floating frosted-glass header so content starts cleanly beneath it and
      // scrolls smoothly behind it.
      final MediaQueryData dockSafeMedia = mediaQuery
          .removeViewInsets(removeBottom: true)
          .copyWith(
            padding: mediaQuery.padding.copyWith(
              top: mediaQuery.padding.top + mobileHeaderClearance,
              bottom: mediaQuery.padding.bottom,
            ),
          );
      final Widget dockSafeContent = AppDockChromeScope(
        dockVisible: !hideDock,
        dockBottomInset: hideDock ? 0.0 : dockHeight + dockMargin + 8.0,
        keyboardInset: mediaQuery.viewInsets.bottom,
        child: MediaQuery(
          data: dockSafeMedia,
          child: contentSurface,
        ),
      );
      final List<AppNavItem> destinations = _dockItems;
      final int selectedIndex = _dockIndexFor(widget.selectedId);
      // A destination reached from the quick grid or the top bar owns no dock
      // slot, so the page the dock is already showing hosts it.
      final int activeIndex = selectedIndex < 0
          ? _activeDockController.index
          : selectedIndex;
      if (_activeDockController.index != activeIndex) {
        _activeDockController.syncIndex(activeIndex);
      }
      AppNavItem? activeMoreItem;
      if (selectedIndex < 0) {
        for (final AppNavItem item in widget.mobileMoreItems) {
          if (item.id == widget.selectedId ||
              (item.subItems?.any((child) => child.id == widget.selectedId) ??
                  false)) {
            activeMoreItem = item;
            break;
          }
        }
      }
      final bool moreRouteSelected = activeMoreItem != null;
      final List<AppNavItem> quickGridNavItems =
          <AppNavItem>[
            if (_isCommunityRoute) ...<AppNavItem>[
              for (final AppNavItem item
                  in (widget.mobilePrimaryItems ?? const <AppNavItem>[]))
                if (item.id != 'community' && !item.id.startsWith('community_'))
                  item,
              const AppNavItem(
                id: 'community_discussions',
                label: 'Discussions',
                icon: Icons.forum_outlined,
              ),
              const AppNavItem(
                id: 'community_bookmarks',
                label: 'Bookmarks',
                icon: Icons.bookmark_outline_rounded,
              ),
            ],
            ...widget.mobileMoreItems,
          ].fold<List<AppNavItem>>(<AppNavItem>[], (
            List<AppNavItem> acc,
            AppNavItem item,
          ) {
            if (acc.every((AppNavItem existing) => existing.id != item.id)) {
              acc.add(item);
            }
            return acc;
          });
      final Set<int> lockedDestinationIndices = <int>{
        for (int i = 0; i < destinations.length; i++)
          if (destinations[i].tierLocked) i,
      };
      final Set<int> lockedCenterIndices = <int>{
        for (int i = 0; i < quickGridNavItems.length; i++)
          if (quickGridNavItems[i].tierLocked) i,
      };
      final Map<int, AppNavIconBuilder> destinationIconBuilders =
          <int, AppNavIconBuilder>{
            for (int i = 0; i < destinations.length; i++)
              if (destinations[i].iconBuilder != null)
                i: destinations[i].iconBuilder!,
          };
      final Map<int, AppNavIconBuilder> centerItemIconBuilders =
          <int, AppNavIconBuilder>{
            for (int i = 0; i < quickGridNavItems.length; i++)
              if (quickGridNavItems[i].iconBuilder != null)
                i: quickGridNavItems[i].iconBuilder!,
          };
      final Widget dockScaffold = AppQuietDockScaffold(
        key: ValueKey<String>(
          'quiet_dock_${_isCommunityRoute ? "community" : "main"}',
        ),
        activeDestination: surfaceKey,
        destinations: destinations
            .map(
              (AppNavItem item) => QuietDockDestination(
                icon: item.icon,
                selectedIcon: item.selectedIcon ?? item.icon,
                label: item.label,
                tooltip: item.label,
              ),
            )
            .toList(),
        initialIndex: activeIndex,
        controller: _activeDockController,
        onDestinationTap: (index) =>
            widget.onExternalSelect?.call(destinations[index].id) ?? false,
        onDestinationSelected: (int index) {
          if (index >= 0 && index < destinations.length) {
            widget.onSelect(destinations[index].id);
          }
        },
        lockedDestinationIndices: lockedDestinationIndices,
        lockedCenterIndices: lockedCenterIndices,
        destinationIconBuilders: destinationIconBuilders,
        centerItemIconBuilders: centerItemIconBuilders,
        centerActiveIconBuilder: moreRouteSelected
            ? activeMoreItem.iconBuilder
            : null,
        leftActionIcon: _isCommunityRoute
            ? Icons.edit_note_rounded
            : (widget.onSearch != null ? Icons.search_rounded : null),
        leftActionTooltip: _isCommunityRoute
            ? 'Writing Desk'
            : (widget.searchHint ?? 'Search'),
        onLeftActionPressed: _isCommunityRoute
            ? () => widget.onSelect('workspace')
            : widget.onSearch,
        centerAction: QuietDockCenterAction(
          semanticLabel: _isCommunityRoute ? 'Switch to App' : 'More tools',
          icon: _isCommunityRoute
              ? Icons.apps_rounded
              : Icons.grid_view_rounded,
          closeIcon: moreRouteSelected
              ? (activeMoreItem.selectedIcon ?? activeMoreItem.icon)
              : Icons.close_rounded,
          columns: 3,
          items: quickGridNavItems
              .map(
                (AppNavItem item) => QuickGridItem(
                  icon: item.selectedIcon ?? item.icon,
                  label: item.label,
                  onTap: () => widget.onSelect(item.id),
                ),
              )
              .toList(),
        ),
        centerActionActive: moreRouteSelected,
        primaryDestinationActive: selectedIndex >= 0,
        swipeEnabled: false,
        lazy: true,
        keepAlive: false,
        backgroundColor: theme.colors.background,
        pageBuilder: (BuildContext context, int index) {
          // Only the live destination gets the real page. Handing the same
          // content to every slot is what made a swipe reveal a second copy of
          // the screen being dragged away; a skeleton reads as the next screen
          // arriving, and keeps the neighbour's widget tree unbuilt until the
          // swipe actually commits.
          if (index == activeIndex) return dockSafeContent;
          final AppNavItem item = destinations[index];
          return MediaQuery(
            data: dockSafeMedia,
            child: surface(
              child: _pagePlaceholder(context, item),
              childKey: 'placeholder_${item.id}',
            ),
          );
        },
        theme: QuietDockTheme(
          background: hideDock
              ? Colors.transparent
              : theme.colors.surface.withValues(
                  alpha: theme.brightness == Brightness.dark ? 0.62 : 0.74,
                ),
          borderColor: hideDock
              ? Colors.transparent
              : theme.colors.borderStrong.withValues(
                  alpha: theme.brightness == Brightness.dark ? 0.65 : 0.75,
                ),
          selectedColor: theme.colors.primary,
          unselectedColor: theme.colors.foregroundMuted,
          indicatorColor: hideDock
              ? Colors.transparent
              : theme.colors.primary.withValues(alpha: 0.12),
          indicatorBorderColor: hideDock
              ? Colors.transparent
              : theme.colors.primary.withValues(alpha: 0.3),
          shadowColor: hideDock
              ? Colors.transparent
              : Colors.black.withValues(
                  alpha: theme.brightness == Brightness.dark ? 0.36 : 0.10,
                ),
          width: hideDock
              ? 0
              : dockMetrics.widthForSlots(destinations.length + 1),
          height: hideDock ? 0 : dockHeight,
          radius: hideDock ? 0 : dockMetrics.radius,
          indicatorRadius: hideDock ? 0 : dockMetrics.indicatorRadius,
          margin: hideDock ? 0 : dockMargin,
          iconSize: hideDock ? 0 : dockMetrics.iconSize,
          blur: 12,
          frosted: !hideDock,
          showLabels: false,
          pageDuration: theme.motion.normal,
        ),
      );
      // Float the mobile header above the full-bleed dock scaffold so page
      // content scrolls smoothly underneath its frosted-glass surface instead
      // of clipping against a solid opaque bar.
      final Widget mobileShell = Stack(
        children: <Widget>[
          Positioned.fill(child: dockScaffold),
          if (!widget.hideMobileTopBar)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: topBar(
                onResearch: widget.researchPanelBuilder == null
                    ? null
                    : openResearchOverlay,
              ),
            ),
        ],
      );
      // Let Scaffold resize the workspace and consume the IME inset for its
      // body. The dock and its pages then share the same usable viewport.
      return Scaffold(
        key: const ValueKey<String>('app-mobile-shell-background'),
        backgroundColor: theme.colors.background,
        body: mobileShell,
      );
    }

    final Widget adaptiveSidebar = RepaintBoundary(
      child: AppSidebar(
        sections: widget.sections,
        selectedId: widget.selectedId,
        onSelect: widget.onSelect,
        collapsed: _collapsed,
        onToggleCollapse: _toggleDesktopSidebar,
        onRequestExpandSubPanel: () {
          if (_collapsed) {
            setState(() => _collapsed = false);
          }
        },
        trader: widget.trader,
        workspaceName: widget.workspaceName,
        tierLabel: widget.tierLabel,
        quickLinks: widget.sidebarQuickLinks,
        footer: widget.sidebarFooter,
        onNavigate: widget.onSelect,
        onUserLogout: widget.onLogout,
        onUserUpgrade: widget.onUpgrade,
        userMenuItems: widget.userMenuItems,
      ),
    );

    return Scaffold(
      backgroundColor: theme.colors.background,
      body: Column(
        children: [
          Expanded(
            child: Row(
              children: <Widget>[
                adaptiveSidebar,
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final canDock = box.maxWidth >= 1080;
                      final hasResearch = widget.researchPanelBuilder != null;
                      final visible =
                          hasResearch && canDock && _researchVisible;
                      void closeResearch() =>
                          setState(() => _researchVisible = false);
                      final workspace = Column(
                        children: [
                          topBar(
                            researchVisible: visible,
                            onResearch: !hasResearch
                                ? null
                                : () {
                                    if (canDock) {
                                      setState(
                                        () => _researchVisible =
                                            !_researchVisible,
                                      );
                                    } else {
                                      openResearchOverlay();
                                    }
                                  },
                          ),
                          Expanded(
                            child: MediaQuery.removePadding(
                              context: context,
                              removeTop: true,
                              child: contentSurface,
                            ),
                          ),
                        ],
                      );
                      // Keep the primary branch mounted when Focus mode changes width.
                      return UiSplitPane(
                        key: const ValueKey('app-research-split'),
                        showDetail: visible,
                        initialRatio: .70,
                        minRatio: .64,
                        maxRatio: .74,
                        primary: workspace,
                        detail: visible
                            ? SafeArea(
                                left: false,
                                child: Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    0,
                                    context.sp(theme.spacing.xs),
                                    context.sp(theme.spacing.xs + 3),
                                    context.sp(theme.spacing.xs + 3),
                                  ),
                                  child: UiCard(
                                    key: const ValueKey('app-research-surface'),
                                    padding: EdgeInsets.zero,
                                    variant: UiCardVariant.elevated,
                                    child: ClipRRect(
                                      borderRadius: context.radius(
                                        theme.radii.xl,
                                      ),
                                      child: widget.researchPanelBuilder!(
                                        context,
                                        closeResearch,
                                        false,
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            : const SizedBox.shrink(),
                      );
                    },
                  ),
                ),
                if (!useDock && widget.selectedId != 'calculators')
                  ClipRect(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 320),
                      curve: Curves.easeInOutCubic,
                      width: _calculatorVisible
                          ? (context.sz(360) + context.sp(theme.spacing.xs + 3))
                          : 0,
                      child: OverflowBox(
                        alignment: Alignment.centerLeft,
                        minWidth:
                            context.sz(360) + context.sp(theme.spacing.xs + 3),
                        maxWidth:
                            context.sz(360) + context.sp(theme.spacing.xs + 3),
                        child: IgnorePointer(
                          ignoring: !_calculatorVisible,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              0,
                              context.sp(theme.spacing.xs),
                              context.sp(theme.spacing.xs + 3),
                              context.sp(theme.spacing.xs + 3),
                            ),
                            child: Container(
                              width: context.sz(360),
                              decoration: BoxDecoration(
                                color: theme.colors.surface,
                                borderRadius: context.radius(theme.radii.xl),
                                border: Border.all(
                                  color: theme.colors.border,
                                  width: theme.borders.hairline,
                                ),
                                boxShadow: <BoxShadow>[
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.16),
                                    blurRadius: 16,
                                    offset: const Offset(-2, 4),
                                  ),
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: context.radius(theme.radii.xl),
                                child: Column(
                                  children: <Widget>[
                                    Container(
                                      padding: EdgeInsets.symmetric(
                                        horizontal: context.sp(
                                          theme.spacing.md,
                                        ),
                                        vertical: context.sp(theme.spacing.xs),
                                      ),
                                      decoration: BoxDecoration(
                                        color: theme.colors.surface,
                                        border: Border(
                                          bottom: BorderSide(
                                            color: theme.colors.border,
                                            width: theme.borders.hairline,
                                          ),
                                        ),
                                      ),
                                      child: Row(
                                        children: <Widget>[
                                          Icon(
                                            Icons.calculate_rounded,
                                            size: context.sz(18),
                                            color: theme.colors.primary,
                                          ),
                                          SizedBox(
                                            width: context.sp(theme.spacing.xs),
                                          ),
                                          Text(
                                            'Trading Calculator',
                                            style: context.uiText.bodyStrong
                                                .copyWith(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                          const Spacer(),
                                          UiIconButton(
                                            icon: Icons.close_rounded,
                                            size: UiSize.xs,
                                            tooltip: 'Close Calculator',
                                            onPressed: _closeCalculator,
                                          ),
                                        ],
                                      ),
                                    ),
                                    Expanded(
                                      child: _hasEverOpenedCalculator
                                          ? const CalculatorsScreen(
                                              initiallyOpened: true,
                                            )
                                          : const SizedBox.shrink(),
                                    ),
                                  ],
                                ),
                              ),
                            ),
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
}

/// Header workspace/team switcher tile inside sidebar.
class AppWorkspaceTile extends StatelessWidget {
  const AppWorkspaceTile({
    super.key,
    required this.collapsed,
    this.workspaceName = 'Acme Inc',
    this.tierLabel = 'Enterprise',
    this.switchItems = const <AppNavItem>[],
    this.onSelectSwitch,
  });

  final bool collapsed;
  final String workspaceName;
  final String tierLabel;
  final List<AppNavItem> switchItems;
  final ValueChanged<String>? onSelectSwitch;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final Widget tile = Container(
      padding: EdgeInsets.symmetric(
        horizontal: collapsed
            ? context.sp(theme.spacing.xxs)
            : context.sp(theme.spacing.sm),
        vertical: context.sp(theme.spacing.xs + 1),
      ),
      decoration: collapsed
          ? null
          : BoxDecoration(
              color: theme.colors.surface.withValues(alpha: 0.6),
              borderRadius: context.radius(theme.radii.lg),
              border: Border.all(
                color: theme.colors.border.withValues(alpha: 0.6),
                width: theme.borders.hairline,
              ),
            ),
      child: Row(
        mainAxisAlignment: collapsed
            ? MainAxisAlignment.center
            : MainAxisAlignment.start,
        children: <Widget>[
          AppLogoMark(size: context.sz(20), rounded: false),
          if (!collapsed) ...<Widget>[
            SizedBox(width: context.sp(theme.spacing.sm)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    workspaceName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.uiText.bodyStrong.copyWith(
                      fontSize: context.fs(13.0),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    tierLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.uiText.caption.copyWith(
                      color: theme.colors.foregroundSubtle,
                      fontSize: context.fs(11.0),
                    ),
                  ),
                ],
              ),
            ),
            if (switchItems.isNotEmpty)
              Icon(
                Icons.swap_vert_rounded,
                size: context.sz(14),
                color: theme.colors.foregroundMuted,
              ),
          ],
        ],
      ),
    );

    final Widget interactiveTile =
        switchItems.isNotEmpty && onSelectSwitch != null
        ? UiDropdownMenu(
            actions: switchItems
                .map(
                  (AppNavItem item) => UiMenuItem(
                    label: item.label,
                    icon: item.selectedIcon ?? item.icon,
                    intent: item.label.contains('(Active)')
                        ? UiIntent.primary
                        : UiIntent.neutral,
                    onTap: () => onSelectSwitch!(item.id),
                  ),
                )
                .toList(),
            child: tile,
          )
        : tile;

    return collapsed
        ? UiTooltip(
            message: '$workspaceName ($tierLabel) · Switch Workspace',
            child: interactiveTile,
          )
        : interactiveTile;
  }
}

/// Two-tier desktop navigation sidebar:
/// - **Tier 1 (Primary Icon Rail)**: Minimal 54px icon-only rail matching the
///   outer canvas background (no extra surface fill or straight divider lines),
///   holding the workspace mark, top-level navigation icons with active
///   indicators, and user menu avatar.
/// - **Tier 2 (Animated Sublist Sidebar)**: Smoothly slides open beside the
///   rail on the same seamless canvas background, displaying the active
///   module title, sub-views, and optional quick links (notes & public notes).
class AppSidebar extends StatelessWidget {
  const AppSidebar({
    super.key,
    required this.sections,
    required this.selectedId,
    required this.onSelect,
    this.collapsed = false,
    this.onToggleCollapse,
    this.onRequestExpandSubPanel,
    this.trader,
    this.workspaceName,
    this.tierLabel,
    this.quickLinks,
    this.footer,
    this.onUserLogout,
    this.onUserUpgrade,
    this.onNavigate,
    this.userMenuItems = const <AppNavItem>[],
  });

  final List<AppNavSection> sections;
  final String selectedId;
  final ValueChanged<String> onSelect;
  final bool collapsed;
  final VoidCallback? onToggleCollapse;
  final VoidCallback? onRequestExpandSubPanel;
  final AppTrader? trader;
  final String? workspaceName;
  final String? tierLabel;
  final Widget? quickLinks;
  final Widget? footer;
  final VoidCallback? onUserLogout;
  final VoidCallback? onUserUpgrade;
  final ValueChanged<String>? onNavigate;
  final List<AppNavItem> userMenuItems;

  ({AppNavSection section, AppNavItem item})? _resolveActiveParent() {
    for (final AppNavSection section in sections) {
      for (final AppNavItem item in section.items) {
        if (item.id == selectedId) {
          return (section: section, item: item);
        }
        if (item.subItems != null) {
          for (final AppNavItem sub in item.subItems!) {
            if (sub.id == selectedId) {
              return (section: section, item: item);
            }
          }
        }
      }
    }
    return null;
  }

  bool _isPrimaryItemActive(AppNavItem item) {
    if (item.id == selectedId) return true;
    final List<AppNavItem>? subs = item.subItems;
    if (subs == null) return false;
    return subs.any((AppNavItem s) => s.id == selectedId);
  }

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;
    final bool isDark = theme.brightness == Brightness.dark;
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
    final double railWidth = 56.0;
    final double subPanelWidth = context.sz(252);

    final String effectiveWorkspaceName =
        workspaceName ??
        (trader?.tier == AppTier.enterprise
            ? 'Institutional Desk'
            : (trader?.tier == AppTier.premium
                  ? 'AlphaJournal Pro Terminal'
                  : 'AlphaJournal Desk'));
    final String effectiveTierLabel =
        tierLabel ??
        (trader?.tier == AppTier.enterprise
            ? 'Enterprise Admin'
            : (trader?.tier == AppTier.premium
                  ? 'Active Trader'
                  : 'Standard'));
    final List<AppNavItem> switchItems = userMenuItems
        .where(
          (AppNavItem i) =>
              i.id.startsWith('switch_role_') || i.id == 'toggle_profile_mode',
        )
        .toList(growable: false);

    final activeMatch = _resolveActiveParent();
    final AppNavItem? activeParent = activeMatch?.item;
    final List<AppNavItem> activeSubItems =
        activeParent?.subItems ?? const <AppNavItem>[];

    // Resolve the active sub-page so landing on a parent destination id (e.g.
    // `community` -> `community_feed`, `settings` -> `settings_profile`) still
    // highlights its active default sub-page in the secondary sidebar.
    String? effectiveActiveSubId;
    for (final AppNavItem sub in activeSubItems) {
      if (sub.id == selectedId) {
        effectiveActiveSubId = sub.id;
        break;
      }
    }
    if (effectiveActiveSubId == null &&
        activeParent != null &&
        activeParent.id == selectedId &&
        activeSubItems.isNotEmpty) {
      effectiveActiveSubId = activeSubItems.first.id;
    }

    // Auto-collapse the secondary sidebar whenever the active primary item has
    // no sublist (do not keep it open solely for quick notes/posts).
    final bool hasSublist = activeSubItems.isNotEmpty;
    final bool showSubPanel = !collapsed && hasSublist;

    final bool canUpgrade =
        onUserUpgrade != null && (trader?.tier ?? AppTier.free) == AppTier.free;

    // Separate bottom-docked utility section (e.g. Account / Settings) so the
    // primary icon rail breathes cleanly between workspace icons and bottom
    // utility controls + user avatar.
    final bool pinLastSectionBottom =
        sections.length > 1 &&
        (sections.last.title?.toLowerCase() == 'account' ||
            sections.last.items.every(
              (AppNavItem i) => i.id == 'settings' || i.id == 'markets',
            ));
    final List<AppNavSection> topRailSections = pinLastSectionBottom
        ? sections.sublist(0, sections.length - 1)
        : sections;
    final List<AppNavItem> bottomRailItems = pinLastSectionBottom
        ? sections.last.items
        : const <AppNavItem>[];

    void handleRailTap(AppNavItem item) {
      final bool wasActive = _isPrimaryItemActive(item);
      final bool itemHasSubs = item.subItems?.isNotEmpty ?? false;
      if (wasActive && itemHasSubs && collapsed) {
        onRequestExpandSubPanel?.call();
        return;
      }
      if (!wasActive && itemHasSubs && collapsed) {
        onRequestExpandSubPanel?.call();
      }
      onSelect(item.id);
    }

    // -------------------------------------------------------------------------
    // Tier 1: Spacious Primary Icon Rail with subtle right hairline separator
    // when the secondary sidebar is expanded.
    // -------------------------------------------------------------------------
    final Widget primaryRail = SafeArea(
      right: false,
      child: AnimatedContainer(
        key: const ValueKey<String>('app-sidebar-icon-rail'),
        duration: reduceMotion ? Duration.zero : theme.motion.fast,
        curve: Curves.easeOutCubic,
        width: railWidth,
        decoration: BoxDecoration(
          color: Colors.transparent,
          border: showSubPanel
              ? Border(
                  right: BorderSide(
                    color: colors.border.withValues(
                      alpha: isDark ? 0.65 : 0.78,
                    ),
                    width: theme.borders.hairline,
                  ),
                )
              : null,
        ),
        padding: EdgeInsets.symmetric(
          vertical: context.sp(theme.spacing.md),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            // Workspace / Brand Mark Switcher
            _RailBrandMarkButton(
              workspaceName: effectiveWorkspaceName,
              tierLabel: effectiveTierLabel,
              switchItems: switchItems,
              defaultDestinationId:
                  sections.isNotEmpty && sections.first.items.isNotEmpty
                  ? sections.first.items.first.id
                  : selectedId,
              onSelectSwitch: onNavigate ?? onSelect,
            ),
            SizedBox(height: context.sp(theme.spacing.md) + 2),
            // Primary workspace & community icon items
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    for (
                      int sIdx = 0;
                      sIdx < topRailSections.length;
                      sIdx++
                    ) ...<Widget>[
                      if (sIdx > 0 && topRailSections[sIdx].items.isNotEmpty)
                        SizedBox(height: context.sp(theme.spacing.xs)),
                      for (final AppNavItem item in topRailSections[sIdx].items)
                        _RailNavIconButton(
                          key: ValueKey<String>('rail-nav-${item.id}'),
                          item: item,
                          active: _isPrimaryItemActive(item),
                          onTap: () => handleRailTap(item),
                        ),
                    ],
                  ],
                ),
              ),
            ),
            if (bottomRailItems.isNotEmpty) ...<Widget>[
              SizedBox(height: context.sp(theme.spacing.xs)),
              for (final AppNavItem item in bottomRailItems)
                _RailNavIconButton(
                  key: ValueKey<String>('rail-nav-${item.id}'),
                  item: item,
                  active: _isPrimaryItemActive(item),
                  onTap: () => handleRailTap(item),
                ),
            ],
            SizedBox(height: context.sp(theme.spacing.sm)),
            // Circular User Avatar Menu anchored at bottom of rail
            if (trader case final AppTrader person)
              AppNavUserTile(
                trader: person,
                collapsed: true,
                onLogout: onUserLogout,
                onUpgrade: onUserUpgrade,
                onNavigate: onNavigate,
                menuItems: userMenuItems,
              ),
          ],
        ),
      ),
    );

    // -------------------------------------------------------------------------
    // Tier 2: Animated Secondary Sublist Sidebar (auto-collapses when the
    // selected primary item has no sublist)
    // -------------------------------------------------------------------------
    final Widget secondarySubPanel = ClipRect(
      child: AnimatedContainer(
        key: const ValueKey<String>('app-sidebar-sublist-panel'),
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        width: showSubPanel ? subPanelWidth : 0,
        child: OverflowBox(
          alignment: Alignment.centerLeft,
          minWidth: subPanelWidth,
          maxWidth: subPanelWidth,
          child: IgnorePointer(
            ignoring: !showSubPanel,
            child: SizedBox(
              width: subPanelWidth,
              child: SafeArea(
                left: false,
                right: false,
                child: AnimatedSwitcher(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder:
                      (Widget child, Animation<double> animation) {
                        if (reduceMotion) return child;
                        return FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: Tween<Offset>(
                              begin: const Offset(0.04, 0),
                              end: Offset.zero,
                            ).animate(animation),
                            child: child,
                          ),
                        );
                      },
                  child: KeyedSubtree(
                    key: ValueKey<String>(
                      'sublist-${activeParent?.id ?? 'workspace'}',
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        // Secondary Sidebar Module Header (Title + Plan + Upgrade pill)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            context.sp(20),
                            context.sp(18),
                            context.sp(16),
                            context.sp(14),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: <Widget>[
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Text(
                                      activeParent?.label ??
                                          effectiveWorkspaceName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: context.uiText.heading.copyWith(
                                        fontSize: context.fs(19.0),
                                        fontWeight: FontWeight.w700,
                                        color: colors.foreground,
                                        letterSpacing: -0.35,
                                        height: 1.2,
                                      ),
                                    ),
                                    SizedBox(height: context.sp(2)),
                                    Text(
                                      effectiveTierLabel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: context.uiText.caption.copyWith(
                                        fontSize: context.fs(12.5),
                                        color: colors.foregroundSubtle,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (canUpgrade) ...<Widget>[
                                SizedBox(width: context.sp(theme.spacing.xs)),
                                UiInteractive(
                                  key: const ValueKey<String>(
                                    'sidebar-header-upgrade-btn',
                                  ),
                                  onTap: onUserUpgrade,
                                  semanticLabel: 'Upgrade plan',
                                  builder:
                                      (BuildContext ctx, UiInteractiveState s) =>
                                          AnimatedContainer(
                                            duration: reduceMotion
                                                ? Duration.zero
                                                : theme.motion.fast,
                                            padding: EdgeInsets.symmetric(
                                              horizontal: ctx.sp(13),
                                              vertical: ctx.sp(7),
                                            ),
                                            decoration: BoxDecoration(
                                              color: s.hovered
                                                  ? colors.surfaceHover
                                                  : (isDark
                                                        ? colors.surface
                                                        : colors.surfaceMuted),
                                              borderRadius: BorderRadius.circular(
                                                ctx.sz(10),
                                              ),
                                              border: Border.all(
                                                color: colors.border.withValues(
                                                  alpha: s.hovered ? 0.95 : 0.78,
                                                ),
                                                width: theme.borders.hairline,
                                              ),
                                            ),
                                            child: Text(
                                              'Upgrade',
                                              style: ctx.uiText.caption.copyWith(
                                                fontSize: ctx.fs(12.5),
                                                fontWeight: FontWeight.w700,
                                                color: colors.foreground,
                                              ),
                                            ),
                                          ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        // Sub-items + Quick links / Popular posts (aligned on 20px left axis)
                        Expanded(
                          child: SingleChildScrollView(
                            padding: EdgeInsets.fromLTRB(
                              context.sp(12),
                              context.sp(4),
                              context.sp(12),
                              context.sp(18),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                if (activeMatch?.section.title != null)
                                  Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      context.sp(8),
                                      context.sp(2),
                                      context.sp(8),
                                      context.sp(10),
                                    ),
                                    child: Text(
                                      activeMatch!.section.title!.toUpperCase(),
                                      style: context.uiText.caption.copyWith(
                                        fontSize: context.fs(11.0),
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 1.0,
                                        color: colors.foregroundSubtle,
                                      ),
                                    ),
                                  ),
                                for (final AppNavItem sub in activeSubItems)
                                  _SublistNavRow(
                                    key: ValueKey<String>(
                                      'sublist-item-${sub.id}',
                                    ),
                                    item: sub,
                                    selected: sub.id == effectiveActiveSubId,
                                    onTap: () => onSelect(sub.id),
                                  ),
                                if (hasSublist && quickLinks != null) ...<Widget>[
                                  SizedBox(height: context.sp(22)),
                                  quickLinks!,
                                ],
                              ],
                            ),
                          ),
                        ),
                        if (hasSublist && footer != null)
                          Padding(
                            padding: EdgeInsets.fromLTRB(
                              context.sp(theme.spacing.xs) + 2,
                              0,
                              context.sp(theme.spacing.xs) + 2,
                              context.sp(theme.spacing.sm),
                            ),
                            child: footer!,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[primaryRail, secondarySubPanel],
    );
  }
}

class _RailBrandMarkButton extends StatelessWidget {
  const _RailBrandMarkButton({
    required this.workspaceName,
    required this.tierLabel,
    required this.switchItems,
    required this.defaultDestinationId,
    required this.onSelectSwitch,
  });

  final String workspaceName;
  final String tierLabel;
  final List<AppNavItem> switchItems;
  final String defaultDestinationId;
  final ValueChanged<String> onSelectSwitch;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;

    final bool isDark = theme.brightness == Brightness.dark;
    Widget trigger = UiInteractive(
      onTap: switchItems.isEmpty
          ? () => onSelectSwitch(defaultDestinationId)
          : null,
      builder: (BuildContext ctx, UiInteractiveState state) => AnimatedContainer(
        duration: theme.motion.fast,
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: state.hovered
              ? colors.surfaceHover
              : (isDark ? colors.surface : colors.surfaceMuted),
          borderRadius: BorderRadius.circular(ctx.sz(12)),
          border: Border.all(
            color: colors.border.withValues(alpha: isDark ? 0.72 : 0.85),
            width: theme.borders.hairline,
          ),
        ),
        child: const Center(child: AppLogoMark(size: 19, rounded: false)),
      ),
    );

    if (switchItems.isNotEmpty) {
      trigger = UiDropdownMenu(
        actions: switchItems
            .map(
              (AppNavItem item) => UiMenuItem(
                label: item.label,
                icon: item.selectedIcon ?? item.icon,
                intent: item.label.contains('(Active)')
                    ? UiIntent.primary
                    : UiIntent.neutral,
                onTap: () => onSelectSwitch(item.id),
              ),
            )
            .toList(),
        child: trigger,
      );
    }

    return UiTooltip(
      message: switchItems.isNotEmpty
          ? '$workspaceName ($tierLabel) · Switch workspace'
          : '$workspaceName · $tierLabel',
      child: trigger,
    );
  }
}

class _RailNavIconButton extends StatelessWidget {
  const _RailNavIconButton({
    super.key,
    required this.item,
    required this.active,
    required this.onTap,
  });

  final AppNavItem item;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;
    final bool isDark = theme.brightness == Brightness.dark;
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
    final int subCount = item.subItems?.length ?? 0;
    final String tooltip = item.tierLocked
        ? '${item.label} (Upgrade required)'
        : (subCount > 0 ? '${item.label} · $subCount views' : item.label);

    return Padding(
      padding: EdgeInsets.symmetric(vertical: context.sp(3)),
      child: UiTooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          selected: active,
          label: item.label,
          child: SizedBox(
            width: 56,
            height: 42,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                if (active)
                  Positioned(
                    left: 0,
                    child: Container(
                      key: ValueKey<String>('rail-nav-indicator-${item.id}'),
                      width: 3,
                      height: 20,
                      decoration: BoxDecoration(
                        color: colors.foreground,
                        borderRadius: const BorderRadius.horizontal(
                          right: Radius.circular(3),
                        ),
                      ),
                    ),
                  ),
                UiInteractive(
                  onTap: onTap,
                  builder: (BuildContext ctx, UiInteractiveState state) {
                    final Color fill = active
                        ? (isDark ? colors.surfaceMuted : colors.surfaceMuted)
                        : (state.hovered
                              ? colors.surfaceHover
                              : Colors.transparent);
                    final Color borderColor = active
                        ? colors.border.withValues(alpha: isDark ? 0.62 : 0.78)
                        : Colors.transparent;
                    final Color iconColor = active
                        ? colors.foreground
                        : (state.hovered
                              ? colors.foreground
                              : colors.foregroundMuted);

                    return AnimatedContainer(
                      key: ValueKey<String>('rail-nav-pill-${item.id}'),
                      duration: reduceMotion
                          ? Duration.zero
                          : theme.motion.fast,
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: fill,
                        borderRadius: BorderRadius.circular(ctx.sz(11)),
                        border: Border.all(
                          color: borderColor,
                          width: theme.borders.hairline,
                        ),
                      ),
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: <Widget>[
                          item.buildIcon(
                            ctx,
                            selected: active,
                            size: ctx.sz(19),
                            color: iconColor,
                          ),
                          if (item.badgeCount != null &&
                              item.badgeCount! > 0)
                            Positioned(
                              top: 4,
                              right: 4,
                              child: Container(
                                constraints: const BoxConstraints(
                                  minWidth: 14,
                                  minHeight: 14,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.destructive,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  item.badgeCount! > 9
                                      ? '9+'
                                      : '${item.badgeCount}',
                                  style: TextStyle(
                                    fontSize: ctx.fs(9),
                                    fontWeight: FontWeight.w700,
                                    color: colors.onDestructive,
                                    height: 1.0,
                                  ),
                                ),
                              ),
                            )
                          else if (item.tierLocked)
                            Positioned(
                              bottom: 4,
                              right: 4,
                              child: Container(
                                width: 13,
                                height: 13,
                                decoration: BoxDecoration(
                                  color: colors.surface,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: colors.border,
                                    width: theme.borders.hairline,
                                  ),
                                ),
                                child: Icon(
                                  Icons.lock_rounded,
                                  size: 8,
                                  color: colors.foregroundSubtle,
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SublistNavRow extends StatelessWidget {
  const _SublistNavRow({
    super.key,
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final AppNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;
    final bool isDark = theme.brightness == Brightness.dark;
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Padding(
      padding: EdgeInsets.only(bottom: context.sp(4)),
      child: Semantics(
        button: true,
        selected: selected,
        label: item.label,
        child: UiInteractive(
          onTap: onTap,
          builder: (BuildContext ctx, UiInteractiveState state) {
            final Color fill = selected
                ? (isDark ? colors.surfaceMuted : colors.surfaceMuted)
                : (state.hovered
                      ? colors.surfaceHover.withValues(alpha: 0.72)
                      : Colors.transparent);
            final Color border = selected
                ? colors.border.withValues(alpha: isDark ? 0.78 : 0.88)
                : Colors.transparent;
            final Color fg = selected
                ? colors.foreground
                : (state.hovered ? colors.foreground : colors.foregroundMuted);

            return AnimatedContainer(
              key: ValueKey<String>('sublist-row-box-${item.id}'),
              duration: reduceMotion ? Duration.zero : theme.motion.fast,
              constraints: const BoxConstraints(minHeight: 42),
              padding: EdgeInsets.symmetric(
                horizontal: ctx.sp(10),
                vertical: ctx.sp(9),
              ),
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(ctx.sz(12)),
                border: Border.all(
                  color: border,
                  width: theme.borders.hairline,
                ),
              ),
              child: Row(
                children: <Widget>[
                  item.buildIcon(
                    ctx,
                    selected: selected,
                    size: ctx.sz(18.5),
                    color: selected ? colors.foreground : fg,
                  ),
                  SizedBox(width: ctx.sp(13)),
                  Expanded(
                    child: Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ctx.uiText.body.copyWith(
                        fontSize: ctx.fs(14.0),
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: fg,
                      ),
                    ),
                  ),
                  if (item.badgeCount != null && item.badgeCount! > 0)
                    UiBadge(
                      label: '${item.badgeCount}',
                      intent: UiIntent.primary,
                      variant: UiBadgeVariant.soft,
                      size: UiSize.xs,
                    )
                  else if (item.tierLocked)
                    Icon(
                      Icons.lock_outline_rounded,
                      size: ctx.sz(14),
                      color: colors.foregroundSubtle,
                    )
                  else if (selected)
                    Container(
                      key: ValueKey<String>('sublist-active-dot-${item.id}'),
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: colors.foreground,
                        shape: BoxShape.circle,
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// User menu tile at sidebar bottom (NavUser equivalent).
class AppNavUserTile extends StatelessWidget {
  const AppNavUserTile({
    super.key,
    required this.trader,
    required this.collapsed,
    this.onLogout,
    this.onUpgrade,
    this.onNavigate,
    this.menuItems = const <AppNavItem>[],
  });

  final AppTrader trader;
  final bool collapsed;
  final VoidCallback? onLogout;
  final VoidCallback? onUpgrade;
  final ValueChanged<String>? onNavigate;
  final List<AppNavItem> menuItems;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    // Nothing is invented here. A profile that has not filled in a display name
    // is shown by the local part of its handle, and an account whose handle is
    // not an address simply has no secondary line.
    final String handle = trader.handle.trim();
    final String displayName = trader.displayName?.trim() ?? '';
    final String name = displayName.isNotEmpty
        ? displayName
        : (handle.contains('@') ? handle.split('@').first : handle);
    final String email = handle.contains('@') ? handle : '';

    /// The plan directly above the current one, or null on the top plan — which
    /// is how the upgrade entry knows both its label and whether to exist.
    final AppTier? nextTier = switch (trader.tier) {
      AppTier.free => AppTier.premium,
      AppTier.premium => AppTier.enterprise,
      AppTier.enterprise => null,
    };

    final Widget trigger = UiInteractive(
      builder: (BuildContext ctx, UiInteractiveState s) => AnimatedContainer(
        duration: theme.motion.fast,
        padding: EdgeInsets.symmetric(
          horizontal: collapsed ? 0 : ctx.sp(theme.spacing.sm),
          vertical: collapsed ? ctx.sp(2) : ctx.sp(theme.spacing.xs),
        ),
        decoration: collapsed
            ? null
            : BoxDecoration(
                color: s.hovered
                    ? theme.colors.surfaceHover
                    : theme.colors.surface.withValues(alpha: 0.5),
                borderRadius: ctx.radius(theme.radii.lg),
                border: Border.all(
                  color: theme.colors.border.withValues(alpha: 0.5),
                  width: theme.borders.hairline,
                ),
              ),
        child: Row(
          mainAxisAlignment: collapsed
              ? MainAxisAlignment.center
              : MainAxisAlignment.start,
          children: <Widget>[
            if (collapsed)
              Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  Container(
                    width: ctx.sz(36),
                    height: ctx.sz(36),
                    decoration: BoxDecoration(
                      color: s.hovered
                          ? theme.colors.surfaceHover
                          : theme.colors.surfaceMuted,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: theme.colors.border.withValues(alpha: 0.72),
                        width: theme.borders.hairline,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: UiAvatar(
                      imageUrl: trader.avatarUrl,
                      name: name,
                      size: UiSize.sm,
                      diameter: ctx.sz(32),
                    ),
                  ),
                  if (trader.verified)
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Container(
                        key: const ValueKey<String>(
                          'sidebar-rail-avatar-verified-tick',
                        ),
                        padding: const EdgeInsets.all(1.5),
                        decoration: BoxDecoration(
                          color: theme.colors.background,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.verified_rounded,
                          size: ctx.sz(13.5),
                          color: trader.verifiedTickColor(theme),
                        ),
                      ),
                    ),
                ],
              )
            else
              UiAvatar(
                imageUrl: trader.avatarUrl,
                name: name,
                size: UiSize.md,
              ),
            if (!collapsed) ...<Widget>[
              SizedBox(width: ctx.sp(theme.spacing.sm)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ctx.uiText.bodyStrong.copyWith(
                              fontSize: ctx.fs(13.0),
                            ),
                          ),
                        ),
                        if (trader.verified) ...<Widget>[
                          SizedBox(width: ctx.sp(theme.spacing.xxs)),
                          Icon(
                            Icons.verified_rounded,
                            size: ctx.sz(14),
                            color: trader.verifiedTickColor(theme),
                          ),
                        ],
                      ],
                    ),
                    if (email.isNotEmpty)
                      Text(
                        email,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ctx.uiText.caption.copyWith(
                          color: theme.colors.foregroundSubtle,
                          fontSize: ctx.fs(11.0),
                        ),
                      ),
                  ],
                ),
              ),
              Icon(
                Icons.unfold_more_rounded,
                size: ctx.sz(14),
                color: theme.colors.foregroundMuted,
              ),
            ],
          ],
        ),
      ),
    );

    final Widget menu = UiDropdownMenu(
      actions: <UiMenuItem>[
        if (onUpgrade != null &&
            nextTier != null &&
            trader.tier == AppTier.free)
          UiMenuItem(
            label: 'Upgrade to ${AppTokens.tierLabel(nextTier)}',
            icon: Icons.auto_awesome,
            intent: UiIntent.primary,
            onTap: onUpgrade,
          ),
        ...menuItems.map(
          (AppNavItem item) => UiMenuItem(
            label: item.label,
            icon: item.icon,
            onTap: () => onNavigate?.call(item.id),
          ),
        ),
        UiMenuItem(
          label: 'Log out',
          icon: Icons.logout_rounded,
          intent: UiIntent.danger,
          onTap: onLogout,
        ),
      ],
      child: trigger,
    );

    return collapsed
        ? UiTooltip(
            message: email.isEmpty ? name : '$name ($email)',
            child: menu,
          )
        : menu;
  }
}

/// A sidebar entry with sub-items (NavMain) and context menu (NavProjects) support.
class AppNavTile extends StatefulWidget {
  const AppNavTile({
    super.key,
    required this.item,
    required this.selectedId,
    required this.onSelect,
    this.collapsed = false,
  });

  final AppNavItem item;
  final String selectedId;
  final ValueChanged<String> onSelect;
  final bool collapsed;

  @override
  State<AppNavTile> createState() => _AppNavTileState();
}

class _AppNavTileState extends State<AppNavTile> {
  bool _expanded = false;

  bool get _isSelected =>
      widget.item.id == widget.selectedId ||
      (widget.item.subItems?.any((sub) => sub.id == widget.selectedId) ??
          false);

  @override
  void initState() {
    super.initState();
    if (_isSelected && widget.item.subItems != null) {
      _expanded = true;
    }
  }

  @override
  void didUpdateWidget(AppNavTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedId != widget.selectedId) {
      final bool selectedSubItem =
          widget.item.subItems?.any(
            (AppNavItem item) => item.id == widget.selectedId,
          ) ??
          false;
      final bool selectedParentWithSubs =
          widget.item.id == widget.selectedId &&
          (widget.item.subItems?.isNotEmpty ?? false);
      if ((selectedSubItem || selectedParentWithSubs) && !_expanded) {
        _expanded = true;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final bool hasSubItems =
        widget.item.subItems != null && widget.item.subItems!.isNotEmpty;
    final bool hasActions =
        widget.item.actionItems != null && widget.item.actionItems!.isNotEmpty;

    final Widget mainTile = UiInteractive(
      onTap: () {
        if (hasSubItems && !widget.collapsed && !widget.item.tierLocked) {
          setState(() => _expanded = !_expanded);
        }
        widget.onSelect(widget.item.id);
      },
      builder: (BuildContext ctx, UiInteractiveState s) => AnimatedContainer(
        duration: theme.motion.fast,
        margin: EdgeInsets.only(bottom: ctx.sp(theme.spacing.xxs)),
        padding: EdgeInsets.symmetric(
          horizontal: widget.collapsed
              ? ctx.sp(theme.spacing.xs)
              : ctx.sp(theme.spacing.sm),
          vertical: ctx.sp(theme.spacing.xs + 0.5),
        ),
        decoration: BoxDecoration(
          color: _isSelected
              ? theme.colors.primary.withValues(alpha: 0.12)
              : (s.hovered
                    ? theme.colors.surfaceHover
                    : theme.colors.surfaceHover.withValues(alpha: 0.0)),
          borderRadius: ctx.radius(theme.radii.md),
          border: _isSelected
              ? Border.all(
                  color: theme.colors.primary.withValues(alpha: 0.25),
                  width: theme.borders.hairline,
                )
              : null,
        ),
        child: Row(
          mainAxisAlignment: widget.collapsed
              ? MainAxisAlignment.center
              : MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                widget.item.buildIcon(
                  ctx,
                  selected: _isSelected,
                  size: ctx.sz(17),
                  color: _isSelected
                      ? theme.colors.primary
                      : theme.colors.foregroundMuted,
                ),
                if (widget.collapsed && widget.item.tierLocked)
                  Positioned(
                    top: -4,
                    right: -5,
                    child: Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: theme.colors.surface,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: theme.colors.borderStrong,
                          width: theme.borders.hairline,
                        ),
                      ),
                      child: Icon(
                        Icons.lock_rounded,
                        size: ctx.sz(8),
                        color: theme.colors.foregroundMuted,
                      ),
                    ),
                  ),
              ],
            ),
            if (!widget.collapsed) ...<Widget>[
              SizedBox(width: ctx.sp(theme.spacing.sm + 1)),
              Expanded(
                child: Text(
                  widget.item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ctx.uiText.body.copyWith(
                    fontSize: ctx.fs(13.0),
                    color: _isSelected
                        ? theme.colors.foreground
                        : theme.colors.foregroundMuted,
                    fontWeight: _isSelected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              if (widget.item.tierLocked)
                Icon(
                  Icons.lock_outline_rounded,
                  size: ctx.sz(14),
                  color: theme.colors.foregroundSubtle,
                )
              else if (widget.item.badgeCount != null &&
                  widget.item.badgeCount! > 0)
                UiBadge(
                  label: '${widget.item.badgeCount}',
                  intent: UiIntent.primary,
                  filled: true,
                )
              else if (hasActions)
                UiDropdownMenu(
                  actions: widget.item.actionItems!
                      .map(
                        (act) => UiMenuItem(
                          label: act.label,
                          icon: act.icon,
                          intent: act.destructive
                              ? UiIntent.danger
                              : UiIntent.neutral,
                          onTap: act.onPressed,
                        ),
                      )
                      .toList(),
                  child: Padding(
                    padding: EdgeInsets.all(ctx.sp(theme.spacing.xxs)),
                    child: Icon(
                      Icons.more_horiz_rounded,
                      size: ctx.sz(14),
                      color: theme.colors.foregroundSubtle,
                    ),
                  ),
                )
              else if (hasSubItems)
                AnimatedRotation(
                  turns: _expanded ? 0.25 : 0.0,
                  duration: theme.motion.fast,
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: ctx.sz(14),
                    color: theme.colors.foregroundSubtle,
                  ),
                ),
            ],
          ],
        ),
      ),
    );

    final Widget wrappedTile = widget.collapsed
        ? UiTooltip(message: widget.item.label, child: mainTile)
        : mainTile;

    if (!hasSubItems || widget.collapsed) {
      return wrappedTile;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        wrappedTile,
        if (_expanded)
          Padding(
            padding: EdgeInsets.only(
              left: context.sp(theme.spacing.sm),
              top: context.sp(theme.spacing.xxs),
              bottom: context.sp(theme.spacing.xxs),
            ),
            child: IntrinsicHeight(
              child: Row(
                children: <Widget>[
                  Container(
                    width: theme.borders.thick,
                    margin: EdgeInsets.only(left: context.sp(theme.spacing.xs)),
                    color: theme.colors.border.withValues(alpha: 0.5),
                  ),
                  SizedBox(width: context.sp(theme.spacing.xs)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        for (final sub in widget.item.subItems!)
                          UiInteractive(
                            onTap: () => widget.onSelect(sub.id),
                            builder: (BuildContext ctx, UiInteractiveState s) {
                              final bool subSelected =
                                  sub.id == widget.selectedId ||
                                  (widget.item.id == widget.selectedId &&
                                      sub == widget.item.subItems!.first);
                              return AnimatedContainer(
                                duration: theme.motion.fast,
                                margin: EdgeInsets.only(
                                  bottom: ctx.sp(theme.spacing.xxs),
                                ),
                                padding: EdgeInsets.symmetric(
                                  horizontal: ctx.sp(theme.spacing.sm),
                                  vertical: ctx.sp(theme.spacing.xs),
                                ),
                                decoration: BoxDecoration(
                                  color: subSelected
                                      ? theme.colors.primary.withValues(
                                          alpha: 0.12,
                                        )
                                      : (s.hovered
                                            ? theme.colors.surfaceHover
                                            : Colors.transparent),
                                  borderRadius: ctx.radius(theme.radii.md),
                                  border: subSelected
                                      ? Border.all(
                                          color: theme.colors.primary
                                              .withValues(alpha: 0.25),
                                          width: theme.borders.hairline,
                                        )
                                      : null,
                                ),
                                child: Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Text(
                                        sub.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: ctx.uiText.body.copyWith(
                                          fontSize: ctx.fs(13.0),
                                          color: subSelected
                                              ? theme.colors.foreground
                                              : theme.colors.foregroundMuted,
                                          fontWeight: subSelected
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    if (sub.tierLocked) ...<Widget>[
                                      SizedBox(
                                        width: ctx.sp(theme.spacing.xs),
                                      ),
                                      Icon(
                                        Icons.lock_outline_rounded,
                                        size: ctx.sz(13),
                                        color: theme.colors.foregroundSubtle,
                                      ),
                                    ],
                                  ],
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Top app bar: breadcrumb with Live badge, centered wide search, primary action, notifications, help and user avatar.
class AppTopBar extends StatelessWidget {
  const AppTopBar({
    super.key,
    this.trader,
    this.tier = AppTier.free,
    this.onSearch,
    this.searchQuery,
    this.searchHint,
    this.onSearchChanged,
    this.searchTargetKey,
    this.hideDesktopSearch = false,
    this.headerActions = const <Widget>[],
    this.primaryAction,
    this.primaryActionLabel,
    this.onPrimaryAction,
    this.onNotifications,
    this.onSettings,
    this.onAi,
    this.onHelp,
    this.onLogout,
    this.unread = 0,
    this.leading,
    this.showLogo = false,
    this.title,
    this.sectionTitle,
    this.selectedId,
    this.sections,
    this.mobilePrimaryItems,
    this.mobileMoreItems,
    this.pageIcon,
    this.onBack,
    this.onResearch,
    this.researchVisible = false,
    this.onCalculator,
    this.calculatorVisible = false,
    this.statusBadgeText = '',
    this.showStatusBadge = false,
  });

  final AppTrader? trader;
  final AppTier tier;
  final VoidCallback? onSearch;
  final String? searchQuery;
  final String? searchHint;
  final ValueChanged<String>? onSearchChanged;
  final GlobalKey? searchTargetKey;
  final bool hideDesktopSearch;
  final List<Widget> headerActions;
  final Widget? primaryAction;
  final String? primaryActionLabel;
  final VoidCallback? onPrimaryAction;
  final VoidCallback? onNotifications;
  final VoidCallback? onSettings;
  final VoidCallback? onAi;
  final VoidCallback? onHelp;
  final VoidCallback? onLogout;
  final int unread;
  final Widget? leading;
  final bool showLogo;
  final String? title;
  final String? sectionTitle;
  final String? selectedId;
  final List<AppNavSection>? sections;
  final List<AppNavItem>? mobilePrimaryItems;
  final List<AppNavItem>? mobileMoreItems;
  final IconData? pageIcon;
  final VoidCallback? onBack;
  final VoidCallback? onResearch;
  final bool researchVisible;
  final VoidCallback? onCalculator;
  final bool calculatorVisible;
  final String statusBadgeText;
  final bool showStatusBadge;

  /// Unified icon size for global header actions so every header icon matches
  /// the left sidebar rail (`19px`) on desktop and the floating bottom dock
  /// (`AppMobileDockMetrics.iconSize`) on mobile and tablet screens.
  static double headerIconSizeOf(BuildContext context) {
    if (context.uiRes.usesDockShell) {
      return AppMobileDockMetrics.of(context).iconSize;
    }
    return context.sz(19);
  }

  /// Square hit-box extent for global header icon actions across desktop,
  /// tablet, and compact phone widths.
  static double headerButtonExtentOf(BuildContext context) {
    final double width = MediaQuery.sizeOf(context).width;
    if (!context.uiRes.usesDockShell) return context.sz(36);
    if (width < 360) return 32;
    if (width < 600) return 34;
    return 36;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) =>
        _buildHeader(context, constraints.maxWidth),
  );

  Widget _buildHeader(BuildContext context, double availableWidth) {
    final UiTheme theme = context.ui;
    final bool isMobile = context.uiRes.isMobile;
    final bool useDock = context.uiRes.usesDockShell;
    final double actionIconSize = headerIconSizeOf(context);
    final double actionExtent = headerButtonExtentOf(context);
    final bool compactAndroid = isMobile && _isNativeAndroid;
    final bool isCompactHeader =
        useDock || availableWidth < context.sz(860);

    String sectionTitle = this.sectionTitle ?? 'Terminal';
    String pageTitle = title ?? 'Dashboard';

    if (title == null && sections != null && selectedId != null) {
      for (final s in sections!) {
        for (final item in s.items) {
          if (item.id == selectedId) {
            if (!useDock &&
                item.id == 'settings' &&
                item.subItems != null &&
                item.subItems!.isNotEmpty) {
              sectionTitle = item.label;
              pageTitle = item.subItems!.first.label;
            } else {
              sectionTitle = s.title ?? 'Terminal';
              pageTitle = item.label;
            }
          } else if (item.subItems != null) {
            for (final sub in item.subItems!) {
              if (sub.id == selectedId) {
                sectionTitle = item.label;
                pageTitle = sub.label;
              }
            }
          }
        }
      }
    }

    final bool showSearchInput =
        !isCompactHeader && !hideDesktopSearch && onSearchChanged != null;
    final bool isDark = theme.brightness == Brightness.dark;
    final UiColors colors = theme.colors;
    final AppThemeController? themeController = AppThemeController.maybeOf(
      context,
    );

    final Widget titleWidget = useDock
        ? Text(
            pageTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.uiText.bodyStrong.copyWith(
              inherit: false,
              color: colors.foreground,
              decoration: TextDecoration.none,
            ),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (sectionTitle.isNotEmpty &&
                  availableWidth >= context.sz(720)) ...<Widget>[
                Flexible(
                  flex: 2,
                  child: Text(
                    sectionTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.uiText.body.copyWith(
                      inherit: false,
                      fontSize: context.fs(13.0),
                      color: colors.foregroundMuted,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: context.sp(theme.spacing.xxs),
                  ),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: context.sz(15),
                    color: colors.foregroundSubtle,
                  ),
                ),
              ],
              Flexible(
                flex: 3,
                child: Text(
                  pageTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.uiText.bodyStrong.copyWith(
                    inherit: false,
                    fontSize: context.fs(14.0),
                    fontWeight: FontWeight.w700,
                    color: colors.foreground,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ],
          );

    final Widget headerRow = Row(
      children: <Widget>[
        if (leading != null) ...<Widget>[leading!, UiGap.h(theme.spacing.xs)],
        if (onBack != null) ...<Widget>[
          UiIconButton(
            icon: Icons.arrow_back_rounded,
            tooltip: 'Back',
            size: UiSize.md,
            iconSize: actionIconSize,
            dimension: actionExtent,
            onPressed: onBack,
          ),
          UiGap.h(theme.spacing.xs),
        ],
        Expanded(flex: 2, child: titleWidget),
        if (showStatusBadge && statusBadgeText.isNotEmpty) ...<Widget>[
          SizedBox(width: context.sp(theme.spacing.xs)),
          UiBadge(label: statusBadgeText, size: UiSize.xs),
        ],
        if (showSearchInput) ...<Widget>[
          UiGap.h(theme.spacing.md),
          Expanded(
            flex: 3,
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: context.sz(420)),
                child: UiInput.search(
                  key: searchTargetKey,
                  value: searchQuery ?? '',
                  hintText: searchHint ?? 'Search...',
                  size: UiSize.sm,
                  onChanged: onSearchChanged,
                  onClear: () => onSearchChanged?.call(''),
                ),
              ),
            ),
          ),
          UiGap.h(theme.spacing.sm),
        ] else if (onSearch != null && !useDock && !hideDesktopSearch)
          availableWidth >= context.sz(960)
              ? Padding(
                  padding: EdgeInsets.only(right: context.sp(theme.spacing.xs)),
                  child: UiInteractive(
                    onTap: onSearch,
                    builder: (BuildContext ctx, UiInteractiveState state) =>
                        AnimatedContainer(
                          duration: theme.motion.fast,
                          height: ctx.sz(34),
                          padding: EdgeInsets.symmetric(
                            horizontal: ctx.sp(theme.spacing.sm) + 2,
                          ),
                          decoration: BoxDecoration(
                            color: state.hovered
                                ? colors.surfaceHover
                                : colors.surfaceMuted.withValues(
                                    alpha: isDark ? 0.72 : 0.85,
                                  ),
                            borderRadius: ctx.radius(theme.radii.md),
                            border: Border.all(
                              color: state.hovered
                                  ? colors.borderStrong
                                  : colors.border.withValues(alpha: 0.8),
                              width: theme.borders.hairline,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                Icons.search_rounded,
                                size: ctx.sz(17),
                                color: colors.foregroundMuted,
                              ),
                              SizedBox(width: ctx.sp(theme.spacing.xs)),
                              Text(
                                'Search',
                                style: ctx.uiText.caption.copyWith(
                                  inherit: false,
                                  color: colors.foregroundMuted,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ],
                          ),
                        ),
                  ),
                )
              : UiIconButton(
                  icon: Icons.search_rounded,
                  tooltip: 'Search',
                  size: UiSize.md,
                  iconSize: actionIconSize,
                  dimension: actionExtent,
                  onPressed: onSearch,
                ),
        if (onResearch != null)
          UiIconButton(
            icon: Icons.travel_explore_rounded,
            variant: researchVisible ? UiVariant.soft : UiVariant.ghost,
            tooltip: 'Research desk',
            size: UiSize.md,
            iconSize: actionIconSize,
            dimension: actionExtent,
            onPressed: onResearch,
          ),
        if (onCalculator != null)
          UiIconButton(
            icon: Icons.calculate_outlined,
            variant: calculatorVisible ? UiVariant.soft : UiVariant.ghost,
            tooltip: 'Calculators',
            size: UiSize.md,
            iconSize: actionIconSize,
            dimension: actionExtent,
            onPressed: onCalculator,
          ),
        ...headerActions,
        if (primaryAction != null)
          primaryAction!
        else if (onPrimaryAction != null && primaryActionLabel != null)
          UiButton(
            label: primaryActionLabel!,
            size: UiSize.sm,
            onPressed: onPrimaryAction,
          ),
        if (themeController != null)
          UiIconButton(
            key: const ValueKey<String>('app-header-theme-toggle'),
            iconWidget: AppThemeGlyph(isDark: isDark, matchMaterialIcon: true),
            tooltip: isDark ? 'Switch to light theme' : 'Switch to dark theme',
            size: UiSize.md,
            iconSize: actionIconSize,
            dimension: actionExtent,
            onPressed: () => themeController.setMode(
              isDark ? ThemeMode.light : ThemeMode.dark,
            ),
          ),
        if (onNotifications != null)
          UiIconButton(
            icon: Icons.notifications_none_rounded,
            tooltip: 'Notifications',
            badgeCount: unread > 0 ? unread : null,
            size: UiSize.md,
            iconSize: actionIconSize,
            dimension: actionExtent,
            onPressed: onNotifications,
          ),
        if (onHelp != null || onAi != null)
          UiIconButton(
            icon: Icons.help_outline_rounded,
            tooltip: 'Help & Guides',
            size: UiSize.md,
            iconSize: actionIconSize,
            dimension: actionExtent,
            onPressed: onHelp ?? onAi,
          ),
      ],
    );

    final EdgeInsets headerPadding = useDock
        ? const EdgeInsets.symmetric(horizontal: 14)
        : EdgeInsets.symmetric(
            horizontal: context.sp(theme.spacing.md),
            vertical: context.sp(theme.spacing.xs),
          );
    final BorderRadius headerRadius = useDock
        ? BorderRadius.circular(22)
        : BorderRadius.zero;

    return SafeArea(
      bottom: false,
      child: Padding(
        padding: useDock
            ? EdgeInsets.fromLTRB(
                isMobile ? 12 : 20,
                compactAndroid ? 6 : 8,
                isMobile ? 12 : 20,
                0,
              )
            : EdgeInsets.zero,
        child: useDock
            ? RepaintBoundary(
                child: Container(
                  key: const ValueKey<String>('app-header-surface'),
                  constraints: const BoxConstraints(minHeight: 44),
                  decoration: BoxDecoration(
                    borderRadius: headerRadius,
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.36 : 0.10,
                        ),
                        blurRadius: 18,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: headerRadius,
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surface.withValues(
                            alpha: isDark ? 0.62 : 0.74,
                          ),
                          borderRadius: headerRadius,
                          border: Border.all(
                            color: colors.borderStrong.withValues(
                              alpha: isDark ? 0.65 : 0.75,
                            ),
                            width: 1.2,
                          ),
                        ),
                        child: Padding(
                          padding: headerPadding,
                          child: headerRow,
                        ),
                      ),
                    ),
                  ),
                ),
              )
            : Container(
                key: const ValueKey<String>('app-header-surface'),
                constraints: BoxConstraints(minHeight: context.sz(50)),
                color: Colors.transparent,
                padding: headerPadding,
                child: headerRow,
              ),
      ),
    );
  }
}

/// Command palette overlay (desktop ⌘K, mobile full-screen search).
class AppCommandPalette extends StatelessWidget {
  const AppCommandPalette({
    super.key,
    required this.items,
    required this.query,
    this.onQueryChanged,
    this.onSelect,
  });

  final List<AppCommandItem> items;
  final String query;
  final ValueChanged<String>? onQueryChanged;
  final ValueChanged<AppCommandItem>? onSelect;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final List<AppCommandItem> filtered = query.isEmpty
        ? items
        : items
              .where(
                (AppCommandItem i) =>
                    i.label.toLowerCase().contains(query.toLowerCase()),
              )
              .toList();

    return AppFadeIn(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: context.sz(560)),
        child: UiCard(
          elevated: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              UiInput.search(
                value: query,
                autofocus: true,
                hintText: 'Search trades, strategies, traders…',
                onChanged: onQueryChanged,
              ),
              SizedBox(height: context.sp(theme.spacing.md)),
              if (filtered.isEmpty)
                const UiEmptyState(title: 'No matches', icon: Icons.search_off)
              else
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: context.sz(320)),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: filtered.length,
                    itemBuilder: (BuildContext _, int i) => UiInteractive(
                      onTap: () => onSelect?.call(filtered[i]),
                      builder: (BuildContext ctx, UiInteractiveState s) =>
                          Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: ctx.sp(theme.spacing.md),
                              vertical: ctx.sp(theme.spacing.sm),
                            ),
                            decoration: BoxDecoration(
                              color: s.hovered
                                  ? theme.colors.surfaceHover
                                  : Colors.transparent,
                              borderRadius: ctx.radius(theme.radii.md),
                            ),
                            child: Row(
                              children: <Widget>[
                                Icon(
                                  filtered[i].icon,
                                  size: ctx.sz(theme.sizes.iconSm),
                                  color: theme.colors.foregroundMuted,
                                ),
                                SizedBox(width: ctx.sp(theme.spacing.md)),
                                Expanded(
                                  child: Text(
                                    filtered[i].label,
                                    style: ctx.uiText.body,
                                  ),
                                ),
                                if (filtered[i].hint != null)
                                  Text(
                                    filtered[i].hint!,
                                    style: ctx.uiText.caption.copyWith(
                                      color: theme.colors.foregroundSubtle,
                                    ),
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
    );
  }
}

/// Page scaffold used inside the shell: title, actions, responsive padding.
class AppPageBlock extends StatelessWidget {
  const AppPageBlock({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.actions = const <Widget>[],
    this.scrollable = true,
  });

  final String title;
  final String? subtitle;
  final Widget child;
  final List<Widget> actions;
  final bool scrollable;

  @override
  Widget build(BuildContext context) => UiPage(
    scrollable: scrollable,
    header: UiHeader(title: title, subtitle: subtitle, actions: actions),
    child: child,
  );
}
