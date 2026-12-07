import 'dart:async';

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/data/account_access_repository.dart';
import 'package:alphajournal/core/navigation/customer_routes.dart';
import 'package:alphajournal/core/navigation/role_navigation_config.dart';
import 'package:alphajournal/core/widgets/account_access_gate.dart';
import 'package:alphajournal/core/widgets/app_scaffold.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/data/community_discussions_repository.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/views/community_discussions_board_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quiet_dock/quiet_dock.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PendingAccessRepository extends AccountAccessRepository {
  _PendingAccessRepository(this._completer);
  final Completer<AccountAccess> _completer;

  @override
  Future<AccountAccess> load() => _completer.future;

  @override
  Future<void> recordDestination(String destination) async {}
}

void main() {
  group('Global shell, Search, Upgrade & Discussions polish regressions', () {
    testWidgets(
      'AppTopBar icon sizes match sidebar rail on desktop and QuietDock on mobile & tablet',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final themeController = AppThemeController();
        addTearDown(themeController.dispose);

        for (final Size sz in const <Size>[
          Size(1280, 900),
          Size(768, 1024),
          Size(390, 844),
          Size(320, 640),
        ]) {
          tester.view.physicalSize = sz;
          double? expectedIconSize;

          await tester.pumpWidget(
            AppThemeScope(
              controller: themeController,
              child: UiApp(
                theme: UiTheme.dark(),
                builder: (_) => MaterialApp(
                  home: Builder(
                    builder: (BuildContext ctx) {
                      expectedIconSize = ctx.uiRes.usesDockShell
                          ? AppMobileDockMetrics.of(ctx).iconSize
                          : ctx.sz(19);
                      return Scaffold(
                        body: AppTopBar(
                          key: ValueKey<String>('topbar-${sz.width}'),
                          title: 'Discussions',
                          onCalculator: () {},
                          onNotifications: () {},
                          onHelp: () {},
                          unread: 2,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          final bellIcon = tester.widget<Icon>(
            find.byIcon(Icons.notifications_none_rounded),
          );
          final helpIcon = tester.widget<Icon>(
            find.byIcon(Icons.help_outline_rounded),
          );
          expect(bellIcon.size, expectedIconSize);
          expect(helpIcon.size, expectedIconSize);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets('Sidebar Upgrade button renders ONLY for Free tier users', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const sections = <AppNavSection>[
        AppNavSection(
          title: 'Connect',
          items: <AppNavItem>[
            AppNavItem(
              id: 'community',
              label: 'Community',
              icon: Icons.forum_outlined,
              subItems: <AppNavItem>[
                AppNavItem(
                  id: 'community_feed',
                  label: 'Feed',
                  icon: Icons.dynamic_feed_outlined,
                ),
              ],
            ),
          ],
        ),
      ];

      Future<void> pumpTier(AppTier tier) async {
        await tester.pumpWidget(
          UiApp(
            theme: UiTheme.dark(),
            builder: (_) => MaterialApp(
              home: AppShell(
                key: ValueKey<String>('shell-${tier.name}'),
                sections: sections,
                selectedId: 'community_feed',
                onSelect: (_) {},
                onUpgrade: () {},
                trader: AppTrader(
                  id: 'u1',
                  handle: 'trader',
                  displayName: 'Trader',
                  tier: tier,
                ),
                tier: tier,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );
        await tester.pump();
      }

      await pumpTier(AppTier.free);
      expect(
        find.byKey(const ValueKey<String>('sidebar-header-upgrade-btn')),
        findsOneWidget,
      );

      await pumpTier(AppTier.premium);
      expect(
        find.byKey(const ValueKey<String>('sidebar-header-upgrade-btn')),
        findsNothing,
      );

      await pumpTier(AppTier.enterprise);
      expect(
        find.byKey(const ValueKey<String>('sidebar-header-upgrade-btn')),
        findsNothing,
      );
    });

    testWidgets(
      'Left sidebar avatar shows verified tick for Basic (blue), Pro (orange), and Admin (red), and hides it for Free',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final UiTheme dark = UiTheme.dark();
        const sections = <AppNavSection>[
          AppNavSection(
            title: 'Connect',
            items: <AppNavItem>[
              AppNavItem(
                id: 'community',
                label: 'Community',
                icon: Icons.forum_outlined,
              ),
            ],
          ),
        ];

        Future<void> pumpUser(AppTier tier, {bool isAdmin = false}) async {
          await tester.pumpWidget(
            UiApp(
              theme: dark,
              builder: (_) => MaterialApp(
                home: AppShell(
                  key: ValueKey<String>('tick-${tier.name}-$isAdmin'),
                  sections: sections,
                  selectedId: 'community',
                  onSelect: (_) {},
                  trader: AppTrader(
                    id: 'u1',
                    handle: 'trader',
                    displayName: 'Trader',
                    tier: tier,
                    isAdmin: isAdmin,
                  ),
                  tier: tier,
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          );
          await tester.pump();
        }

        const tickKey = ValueKey<String>('sidebar-rail-avatar-verified-tick');

        await pumpUser(AppTier.free);
        expect(find.byKey(tickKey), findsNothing);

        await pumpUser(AppTier.premium);
        expect(find.byKey(tickKey), findsOneWidget);
        expect(
          tester
              .widget<Icon>(
                find.descendant(
                  of: find.byKey(tickKey),
                  matching: find.byIcon(Icons.verified_rounded),
                ),
              )
              .color,
          AppTokens.verifiedBasicBlue,
        );

        await pumpUser(AppTier.enterprise);
        expect(find.byKey(tickKey), findsOneWidget);
        expect(
          tester
              .widget<Icon>(
                find.descendant(
                  of: find.byKey(tickKey),
                  matching: find.byIcon(Icons.verified_rounded),
                ),
              )
              .color,
          AppTokens.verifiedProOrange,
        );

        await pumpUser(AppTier.free, isAdmin: true);
        expect(find.byKey(tickKey), findsOneWidget);
        expect(
          tester
              .widget<Icon>(
                find.descendant(
                  of: find.byKey(tickKey),
                  matching: find.byIcon(Icons.verified_rounded),
                ),
              )
              .color,
          dark.colors.destructive,
        );
      },
    );

    test('CustomerRoute resolves /search cleanly on every subdomain', () {
      final parsed = CustomerRoute.parse(
        Uri.parse('https://app.alphajournal.in/search'),
      );
      expect(parsed.valid, isTrue);
      expect(parsed.destination, 'search');

      final commRedirect = CustomerRoute.crossOriginRedirectUri(
        Uri.parse('/search'),
        currentHost: 'community.alphajournal.in',
        activeRole: UserRole.customer,
      );
      expect(commRedirect, isNull);
    });

    testWidgets(
      'Clicking Search on Settings desktop opens interactive AppCommandPalette instead of 404 or skeleton',
      (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const MaterialApp(home: AppScaffold(initialDestination: 'settings')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        await tester.tap(find.byIcon(Icons.search_rounded).first);
        await tester.pumpAndSettle();

        expect(find.byType(AppCommandPalette), findsOneWidget);
        expect(find.byType(UiSkeleton), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'CommunityDiscussionsBoardView uses responsive Mobile/Tablet/Desktop toolbars and clears floating top header inset',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final communityRepo = CommunityRepository(autoFetch: false);
        final discRepo = CommunityDiscussionsRepository(autoFetch: false);
        addTearDown(communityRepo.dispose);
        addTearDown(discRepo.dispose);

        const author = CommunityAuthor(
          id: 'u-1',
          handle: 'alpha',
          displayName: 'Alpha Trader',
          userRole: UserRole.customer,
        );

        for (final ({Size size, double topPad, String toolbarKey}) cfg
            in const [
              (
                size: Size(320, 640),
                topPad: 68.0,
                toolbarKey: 'discussions-toolbar-mobile',
              ),
              (
                size: Size(390, 844),
                topPad: 72.0,
                toolbarKey: 'discussions-toolbar-mobile',
              ),
              (
                size: Size(768, 1024),
                topPad: 68.0,
                toolbarKey: 'discussions-toolbar-tablet',
              ),
              (
                size: Size(1280, 900),
                topPad: 0.0,
                toolbarKey: 'discussions-toolbar-desktop',
              ),
            ]) {
          tester.view.physicalSize = cfg.size;
          await tester.pumpWidget(
            UiApp(
              theme: UiTheme.dark(),
              builder: (_) => MaterialApp(
                home: MediaQuery(
                  data: MediaQueryData(
                    size: cfg.size,
                    padding: EdgeInsets.only(top: cfg.topPad),
                  ),
                  child: Scaffold(
                    body: CommunityDiscussionsBoardView(
                      key: ValueKey<String>('board-${cfg.size.width}'),
                      discussionsRepo: discRepo,
                      communityRepo: communityRepo,
                      currentUser: author,
                      onOpenDiscussion: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final toolbarFinder = find.byKey(ValueKey<String>(cfg.toolbarKey));
          expect(toolbarFinder, findsOneWidget);
          expect(
            tester.getTopLeft(toolbarFinder).dy,
            greaterThanOrEqualTo(cfg.topPad),
          );
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'AccountAccessGate never flashes "Loading workspace" while loading Community on desktop or mobile',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        for (final Size sz in const <Size>[Size(1280, 900), Size(390, 844)]) {
          tester.view.physicalSize = sz;
          final completer = Completer<AccountAccess>();
          await tester.pumpWidget(
            UiApp(
              theme: UiTheme.dark(),
              builder: (_) => MaterialApp(
                home: AccountAccessGate(
                  key: ValueKey<String>('gate-${sz.width}'),
                  repository: _PendingAccessRepository(completer),
                  destination: 'community_discussions',
                  onAccess: (_) {},
                  builder: (_) => const Text('Loaded'),
                ),
              ),
            ),
          );
          await tester.pump();

          expect(find.text('Loading workspace'), findsNothing);
          expect(find.text('Verifying your account access'), findsNothing);
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(const SizedBox.shrink());
          completer.completeError(StateError('cancelled-by-test'));
          await tester.pump();
        }
      },
    );

    testWidgets(
      'Community SVG icon renders outline/filled states on desktop rail and mobile/tablet QuietDock in light & dark themes',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final RoleNavigationConfig nav = RoleNavigationConfig.forRole(
          UserRole.customer,
        );

        // 1. Desktop rail: outline when unselected, filled when active.
        tester.view.physicalSize = const Size(1280, 900);
        for (final ({String selectedId, bool expectedActive, UiTheme theme}) cfg
            in <({String selectedId, bool expectedActive, UiTheme theme})>[
              (
                selectedId: 'workspace',
                expectedActive: false,
                theme: UiTheme.dark(),
              ),
              (
                selectedId: 'community_feed',
                expectedActive: true,
                theme: UiTheme.dark(),
              ),
              (
                selectedId: 'community_discussions',
                expectedActive: true,
                theme: UiTheme.light(),
              ),
            ]) {
          await tester.pumpWidget(
            UiApp(
              theme: cfg.theme,
              builder: (_) => MaterialApp(
                home: AppShell(
                  sections: nav.sections,
                  mobilePrimaryItems: nav.mobilePrimaryItems,
                  mobileMoreItems: nav.mobileMoreItems,
                  selectedId: cfg.selectedId,
                  onSelect: (_) {},
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final Finder railPill = find.byKey(
            const ValueKey<String>('rail-nav-pill-community'),
          );
          final Finder iconFinder = find.descendant(
            of: railPill,
            matching: find.byType(AppCommunityIcon),
          );
          expect(iconFinder, findsOneWidget);
          final AppCommunityIcon icon = tester.widget<AppCommunityIcon>(
            iconFinder,
          );
          final Icon siblingRailIcon = tester.widget<Icon>(
            find.descendant(
              of: find.byKey(
                const ValueKey<String>('rail-nav-pill-calculators'),
              ),
              matching: find.byType(Icon),
            ),
          );
          expect(icon.active, cfg.expectedActive);
          expect(icon.size, siblingRailIcon.size);
          expect(
            icon.color,
            cfg.expectedActive
                ? cfg.theme.colors.foreground
                : cfg.theme.colors.foregroundMuted,
          );
          // Discussions sub-item continues to use Icons.forum_* rather than replacing it.
          expect(
            find.descendant(
              of: railPill,
              matching: find.byIcon(Icons.forum_outlined),
            ),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
        }

        // 2. Mobile (390x844) and Tablet (768x1024) QuietDock: outline when unselected,
        //    no duplicate Icons.grid_view_rounded, taps still route to 'community'.
        for (final Size viewport in const <Size>[
          Size(390, 844),
          Size(768, 1024),
        ]) {
          tester.view.physicalSize = viewport;
          final List<String> tapped = <String>[];
          late double expectedDockIconSize;
          await tester.pumpWidget(
            UiApp(
              theme: UiTheme.dark(),
              builder: (_) => MaterialApp(
                home: Builder(
                  builder: (BuildContext ctx) {
                    expectedDockIconSize = AppMobileDockMetrics.of(
                      ctx,
                    ).iconSize;
                    return AppShell(
                      key: ValueKey<String>('dock-shell-${viewport.width}'),
                      sections: nav.sections,
                      mobilePrimaryItems: nav.mobilePrimaryItems,
                      mobileMoreItems: nav.mobileMoreItems,
                      selectedId: 'workspace',
                      onSelect: tapped.add,
                      child: const SizedBox.expand(),
                    );
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(AppQuietDockIconOverlay), findsOneWidget);
          final Finder dockCommunity = find.descendant(
            of: find.byType(AppQuietDockIconOverlay),
            matching: find.byType(AppCommunityIcon),
          );
          expect(dockCommunity, findsOneWidget);
          final AppCommunityIcon dockIcon = tester.widget<AppCommunityIcon>(
            dockCommunity,
          );
          expect(dockIcon.active, isFalse);
          expect(dockIcon.size, expectedDockIconSize);
          expect(dockIcon.color, UiTheme.dark().colors.foregroundMuted);
          // Overlay never duplicates standard Material Icon widgets.
          expect(find.byIcon(Icons.grid_view_rounded), findsOneWidget);

          await tester.tap(find.bySemanticsLabel('Community'));
          await tester.pumpAndSettle();
          expect(tapped, contains('community'));
          expect(
            tester.widget<AppCommunityIcon>(dockCommunity).active,
            isTrue,
          );
          expect(tester.takeException(), isNull);
        }

        // 3. Selected state directly inside AppQuietDockScaffold renders filled node icon.
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpWidget(
          UiApp(
            theme: UiTheme.light(),
            builder: (_) => MaterialApp(
              home: AppQuietDockScaffold(
                activeDestination: 'community',
                initialIndex: 1,
                destinations: const <QuietDockDestination>[
                  QuietDockDestination(
                    icon: Icons.edit_note_outlined,
                    label: 'Desk',
                  ),
                  QuietDockDestination(
                    icon: Icons.forum_outlined,
                    selectedIcon: Icons.forum_rounded,
                    label: 'Community',
                  ),
                ],
                destinationIconBuilders: const <int, AppNavIconBuilder>{
                  1: AppCommunityIcon.buildNavIcon,
                },
                pageBuilder: (_, _) => const SizedBox.expand(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final AppCommunityIcon selectedDockIcon = tester
            .widget<AppCommunityIcon>(find.byType(AppCommunityIcon));
        expect(selectedDockIcon.active, isTrue);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}
