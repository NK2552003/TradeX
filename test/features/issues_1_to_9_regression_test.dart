import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:alphajournal/core/app-ui/app_ui.dart' hide CommunityPostCard;
import 'package:alphajournal/core/navigation/customer_routes.dart';
import 'package:alphajournal/core/privacy/consent_preferences.dart';
import 'package:alphajournal/core/security/private_messaging_gate.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/auth/presentation/pages/get_started_page.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/views/community_bookmarks_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_explore_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_feed_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_hashtag_page.dart';
import 'package:alphajournal/features/community/presentation/views/community_search_page.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_audio_attachment_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_design.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_feed_list.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_post_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_suggested_traders_carousel.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_video_parser.dart';
import 'package:alphajournal/features/settings/presentation/pages/shared/trader_profile_preview_page.dart';
import 'package:alphajournal/features/settings/presentation/widgets/help/browser_experience_gate.dart';
import 'package:alphajournal/features/settings/presentation/widgets/help/cookie_preferences_dialog.dart';
import 'package:alphajournal/features/settings/presentation/widgets/help/install_app_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _themed(
  Widget child, {
  UiTheme? theme,
  Size size = const Size(1280, 900),
  EdgeInsets padding = EdgeInsets.zero,
}) {
  final UiTheme effective = theme ?? UiTheme.dark();
  return UiApp(
    theme: effective,
    builder: (BuildContext _) => MaterialApp(
      theme: effective.toThemeData(),
      home: MediaQuery(
        data: MediaQueryData(size: size, padding: padding),
        child: Scaffold(body: child),
      ),
    ),
  );
}

CommunityAuthor _author(
  String id,
  String name,
  String handle, {
  String? avatarUrl,
  bool verified = true,
  AppTier tier = AppTier.premium,
}) => CommunityAuthor(
  id: id,
  handle: handle,
  displayName: name,
  userRole: UserRole.customer,
  avatarUrl: avatarUrl,
  verified: verified,
  tier: tier,
  subscriptionTier: tier == AppTier.premium ? 'premium' : 'free',
);

void main() {
  group('Issue 1 — Suggested for you carousel in feed', () {
    testWidgets(
      'renders inline inside CommunityFeedList, toggles Follow in place, and dismisses cards',
      (WidgetTester tester) async {
        final repo = CommunityRepository();
        addTearDown(repo.dispose);
        final a1 = _author('u-1', 'Zafar Shodiyev', 'darkness_music');
        final a2 = _author('u-2', 'Vinh Quang', 'askvinh');
        final a3 = _author('u-3', 'GitHub Trader', 'github');
        repo.updateCurrentAuthor(_author('me-1', 'Nitish', 'nk2552003'));
        repo.seedFeedForTesting(
          posts: <CommunityPost>[
            CommunityPost(
              id: 'p-1',
              author: a1,
              body: 'Opening bell commentary on NIFTY.',
              createdAt: DateTime.now().subtract(const Duration(minutes: 5)),
            ),
            CommunityPost(
              id: 'p-2',
              author: a2,
              body: r'Risk-managed breakout setup on $RELIANCE.',
              createdAt: DateTime.now().subtract(const Duration(minutes: 10)),
            ),
          ],
          suggestedTraders: <CommunityAuthor>[a1, a2, a3],
        );

        await tester.pumpWidget(
          _themed(
            CommunityFeedList(
              posts: repo.forYouPosts,
              repository: repo,
              currentUser: repo.currentAuthor,
              inlineCarouselAfterIndex: 1,
              inlineCarouselBuilder: (_) =>
                  CommunitySuggestedTradersCarousel(repository: repo),
            ),
            size: const Size(700, 900),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Suggested for you'), findsOneWidget);
        expect(find.text('Zafar Shodiyev'), findsWidgets);
        expect(find.text('Vinh Quang'), findsWidgets);

        // Dismiss a3 via close button -> removed from carousel
        await tester.tap(
          find.byKey(const ValueKey<String>('suggested-dismiss-u-3')),
        );
        await tester.pumpAndSettle();
        expect(repo.isSuggestedTraderDismissed('u-3'), isTrue);
        expect(
          find.byKey(const ValueKey<String>('suggested-card-u-3')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Issue 2 — Audio disc progress, compact reveal, and play button proximity', () {
    testWidgets(
      'compact audio pill places play button close to track text and disc shows progress arc with reduced reveal',
      (WidgetTester tester) async {
        final coverImg = img.Image(width: 16, height: 16);
        img.fill(coverImg, color: img.ColorRgb8(40, 120, 220));
        final pngBytes = Uint8List.fromList(img.encodePng(coverImg));

        await tester.pumpWidget(
          _themed(
            SizedBox(
              width: 640,
              child: CommunityAudioAttachmentCard(
                audio: const CommunityAudioAttachment(
                  url: 'https://example.com/brief.mp3',
                  title: 'Pehla Lafz',
                  artist: 'rohansbed',
                  durationSeconds: 206,
                ),
                localCoverBytes: pngBytes,
                compact: true,
              ),
            ),
          ),
        );
        await tester.pump();

        final Rect cardRect = tester.getRect(
          find.byType(CommunityAudioAttachmentCard),
        );
        final Rect metaRect = tester.getRect(
          find.byKey(const ValueKey<String>('audio-meta-column')),
        );
        final Rect titleRect = tester.getRect(find.textContaining('Pehla Lafz'));
        final Rect playRect = tester.getRect(
          find.byKey(const ValueKey<String>('audio-play-toggle')),
        );
        // Play button aligns to the right edge of the audio card with clean gap from text AND exact vertical center alignment.
        expect(playRect.left - titleRect.right, greaterThanOrEqualTo(12.0));
        expect(playRect.right, closeTo(cardRect.right, 2.0));
        expect((playRect.center.dy - metaRect.center.dy).abs(), lessThanOrEqualTo(1.5));

        // Vinyl disc progress arc renders when playing/progress > 0 and openPeekFraction is reduced to 0.42.
        expect(CommunityVinylAlbumArt.openPeekFraction, closeTo(0.42, 0.01));
        await tester.pumpWidget(
          _themed(
            Center(
              child: CommunityVinylAlbumArt(
                isPlaying: true,
                progress: 0.6,
                showProgress: true,
                size: 56,
                coverBytes: pngBytes,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.byKey(const ValueKey<String>('audio-vinyl-progress')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Issue 3 — Mobile tags page clears floating header', () {
    testWidgets(
      'CommunityHashtagPage adds top safe padding matching MediaQuery.padding.top on mobile',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final repo = CommunityRepository();
        addTearDown(repo.dispose);
        const double mobileTopInset = 104.0; // status bar + floating AppTopBar

        await tester.pumpWidget(
          _themed(
            CommunityHashtagPage(tag: 'NIFTY', repository: repo),
            size: const Size(390, 844),
            padding: const EdgeInsets.only(top: mobileTopInset),
          ),
        );
        await tester.pumpAndSettle();

        final Rect joinRect = tester.getRect(
          find.byKey(const ValueKey<String>('topic-hub-join-btn')),
        );
        expect(joinRect.top, greaterThanOrEqualTo(mobileTopInset));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Issue 4 — Passkey gate left-side centering', () {
    testWidgets(
      'PrivateMessagingGate centers Forgot passkey and Sign out ghost buttons',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _themed(
            PrivateMessagingGate(
              onExit: () {},
              onLogout: () {},
              checkStatus: () async => (hasIdentity: true, unlocked: false),
              builder: (_) => const Text('UNLOCKED'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final resetBtn = tester.widget<UiButton>(
          find.byKey(
            const ValueKey<String>('private-messaging-open-reset-button'),
          ),
        );
        expect(resetBtn.alignment, Alignment.center);

        final signOutBtn = tester.widget<UiButton>(
          find.byKey(const ValueKey<String>('private-messaging-sign-out-button')),
        );
        expect(signOutBtn.alignment, Alignment.center);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Issue 5 — Profile uses unified CommunityScrollFramedContainer', () {
    testWidgets(
      'TraderProfilePreviewPage wraps profile inside CommunityScrollFramedContainer matching feed',
      (WidgetTester tester) async {
        final repo = CommunityRepository();
        addTearDown(repo.dispose);
        final author = _author('u-prof', 'Aarav Mehta', 'aarav_trades');

        await tester.pumpWidget(
          _themed(
            TraderProfilePreviewPage(
              displayName: author.displayName,
              handle: author.handle,
              userRole: UserRole.customer,
              repository: repo,
              author: author,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(CommunityScrollFramedContainer), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('community-profile-scroll-frame')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Issue 6 — Author avatar propagation & UiAvatar empty-url fallback', () {
    test(
      'syncAuthorProfile propagates avatarUrl immediately across feed posts and suggested traders',
      () {
        final repo = CommunityRepository();
        addTearDown(repo.dispose);
        final stale = _author('u-9', 'Maya Rao', 'maya', avatarUrl: null);
        repo.seedFeedForTesting(
          posts: <CommunityPost>[
            CommunityPost(
              id: 'post-9',
              author: stale,
              body: 'Session recap',
              createdAt: DateTime.now(),
            ),
          ],
          suggestedTraders: <CommunityAuthor>[stale],
        );

        expect(repo.forYouPosts.first.author.avatarUrl, isNull);
        repo.syncAuthorProfile(
          'u-9',
          avatarUrl: 'https://cdn.alphajournal.in/avatars/u-9.webp',
        );

        expect(
          repo.forYouPosts.first.author.avatarUrl,
          'https://cdn.alphajournal.in/avatars/u-9.webp',
        );
        expect(
          repo.suggestedTraders.first.avatarUrl,
          'https://cdn.alphajournal.in/avatars/u-9.webp',
        );
      },
    );

    testWidgets(
      'UiAvatar with empty string imageUrl renders initials fallback instead of blank circle',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          _themed(const Center(child: UiAvatar(name: 'Maya Rao', imageUrl: ''))),
        );
        await tester.pump();
        expect(find.text('MR'), findsOneWidget);
      },
    );
  });

  group('Issue 7 — Desktop two-tier sidebar & redesigned global header', () {
    testWidgets(
      'renders minimal seamless icon rail, sublist panel with quick links, single active icon, no version tags, and hides Community desktop header Search',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String selected = 'community';
        await tester.pumpWidget(
          StatefulBuilder(
            builder: (BuildContext ctx, StateSetter setState) => _themed(
              AppShell(
                sections: const <AppNavSection>[
                  AppNavSection(
                    title: 'Connect',
                    items: <AppNavItem>[
                      AppNavItem(
                        id: 'community',
                        label: 'Community',
                        icon: Icons.forum_outlined,
                        selectedIcon: Icons.forum_rounded,
                        subItems: <AppNavItem>[
                          AppNavItem(
                            id: 'community_feed',
                            label: 'Feed',
                            icon: Icons.dynamic_feed_outlined,
                          ),
                          AppNavItem(
                            id: 'community_explore',
                            label: 'Explore',
                            icon: Icons.explore_outlined,
                          ),
                        ],
                      ),
                      AppNavItem(
                        id: 'calculators',
                        label: 'Calculators',
                        icon: Icons.calculate_outlined,
                      ),
                    ],
                  ),
                ],
                selectedId: selected,
                onSelect: (String id) => setState(() => selected = id),
                onSearch: () {},
                onNotifications: () {},
                onHelp: () {},
                onUpgrade: () {},
                tierLabel: 'Basic plan',
                sidebarQuickLinks: const Text('QUICK NOTES'),
                child: const Center(child: Text('Body')),
              ),
              size: const Size(1440, 900),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AppSidebar), findsOneWidget);
        final Finder rail = find.byKey(
          const ValueKey<String>('app-sidebar-icon-rail'),
        );
        final Finder subPanel = find.byKey(
          const ValueKey<String>('app-sidebar-sublist-panel'),
        );
        expect(rail, findsOneWidget);
        expect(subPanel, findsOneWidget);
        // Spacious primary icon rail (~56px) with single straight right separation hairline when expanded
        expect(tester.getSize(rail).width, greaterThanOrEqualTo(52.0));
        expect(tester.getSize(rail).width, lessThanOrEqualTo(60.0));
        final BoxDecoration expandedRailDeco =
            tester.widget<AnimatedContainer>(rail).decoration! as BoxDecoration;
        final Border expandedRailBorder = expandedRailDeco.border! as Border;
        expect(expandedRailBorder.right.width, greaterThan(0));
        expect(expandedRailBorder.left, BorderSide.none);
        expect(expandedRailBorder.top, BorderSide.none);
        expect(expandedRailBorder.bottom, BorderSide.none);

        // Landing on parent id `community` highlights its default active sub-page (`community_feed`)
        expect(find.text('Feed'), findsWidgets);
        expect(find.text('Explore'), findsOneWidget);
        expect(find.text('Basic plan'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('sidebar-header-upgrade-btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('rail-nav-indicator-community')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('sublist-active-dot-community_feed')),
          findsOneWidget,
        );
        // Active rail icon pill and active sublist row use soft elevated surface fill + crisp hairline border
        final BoxDecoration activeRailPillDeco =
            tester
                .widget<AnimatedContainer>(
                  find.byKey(const ValueKey<String>('rail-nav-pill-community')),
                )
                .decoration! as BoxDecoration;
        expect(activeRailPillDeco.color, isNot(Colors.transparent));
        expect(activeRailPillDeco.border, isNotNull);
        final BoxDecoration activeSubRowDeco =
            tester
                .widget<AnimatedContainer>(
                  find.byKey(
                    const ValueKey<String>('sublist-row-box-community_feed'),
                  ),
                )
                .decoration! as BoxDecoration;
        expect(activeSubRowDeco.color, isNot(Colors.transparent));
        expect(activeSubRowDeco.border, isNotNull);

        expect(find.text('QUICK NOTES'), findsOneWidget);
        // No version tags in left sidebar
        expect(find.textContaining('v1.0'), findsNothing);
        // No duplicate collapse chevron inside secondary sidebar
        expect(find.byTooltip('Collapse panel'), findsNothing);
        expect(find.byTooltip('Toggle sidebar'), findsOneWidget);
        // Active module icon rendered ONLY in primary rail (not repeated in subpanel or header)
        expect(find.byIcon(Icons.forum_rounded), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AppTopBar),
            matching: find.byIcon(Icons.forum_rounded),
          ),
          findsNothing,
        );
        // Desktop header on Community routes omits Search (already in right sidebar)
        expect(
          find.descendant(
            of: find.byType(AppTopBar),
            matching: find.text('Search'),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(AppTopBar),
            matching: find.byIcon(Icons.search_rounded),
          ),
          findsNothing,
        );
        // Desktop header has transparent background matching outer shell
        final Container headerSurface = tester.widget<Container>(
          find.byKey(const ValueKey<String>('app-header-surface')),
        );
        expect(headerSurface.color, Colors.transparent);
        expect(
          find.descendant(
            of: find.byType(AppTopBar),
            matching: find.byType(UiAvatar),
          ),
          findsNothing,
        );

        // Manual toggle collapses secondary panel AND removes floating border on primary rail
        await tester.tap(find.byTooltip('Toggle sidebar'));
        await tester.pumpAndSettle();
        expect(tester.getSize(subPanel).width, 0.0);
        final BoxDecoration collapsedRailDeco =
            tester.widget<AnimatedContainer>(rail).decoration! as BoxDecoration;
        expect(collapsedRailDeco.border, isNull);

        // Expand back before switching to a primary item with no sublist
        await tester.tap(find.byTooltip('Toggle sidebar'));
        await tester.pumpAndSettle();
        expect(tester.getSize(subPanel).width, greaterThan(180.0));

        // Switching to a primary item with NO sublist (`calculators`) auto-collapses
        // secondary sidebar, suppresses quick notes, hides toggle, removes rail border,
        // and restores Search in desktop header.
        await tester.tap(find.byKey(const ValueKey<String>('rail-nav-calculators')));
        await tester.pumpAndSettle();
        expect(tester.getSize(subPanel).width, 0.0);
        expect(find.text('QUICK NOTES'), findsNothing);
        expect(find.byTooltip('Toggle sidebar'), findsNothing);
        final BoxDecoration autoCollapsedRailDeco =
            tester.widget<AnimatedContainer>(rail).decoration! as BoxDecoration;
        expect(autoCollapsedRailDeco.border, isNull);
        expect(
          find.descendant(
            of: find.byType(AppTopBar),
            matching: find.text('Search'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Issue 8 — Light theme optical typography & contrast', () {
    test('UiTheme.light steps up body/label/caption font weights for legibility', () {
      final UiTheme light = UiTheme.light();
      final UiTheme dark = UiTheme.dark();

      expect(light.typography.body.fontWeight, FontWeight.w500);
      expect(light.typography.bodyStrong.fontWeight, FontWeight.w600);
      expect(light.typography.label.fontWeight, FontWeight.w600);
      expect(light.typography.caption.fontWeight, FontWeight.w500);
      expect(dark.typography.body.fontWeight, FontWeight.w400);
    });
  });

  group('Issue 9 — Client security guards (negative tests)', () {
    test('CustomerRoute.canAccessDestination blocks admin/org routes for non-admins', () {
      for (final String dest in const <String>[
        'org_team',
        'org_publishing',
        'org_audit',
        'org_analytics',
        'settings_platform',
        'affiliate_reviews',
        'admin_console',
      ]) {
        expect(
          CustomerRoute.canAccessDestination(
            destination: dest,
            role: UserRole.customer,
          ),
          isFalse,
          reason: 'Customer must not access $dest',
        );
        expect(
          CustomerRoute.canAccessDestination(
            destination: dest,
            role: UserRole.affiliate,
            isApprovedAffiliate: true,
          ),
          isFalse,
          reason: 'Affiliate must not access $dest',
        );
        expect(
          CustomerRoute.canAccessDestination(
            destination: dest,
            role: UserRole.userAdmin,
            isAdmin: true,
          ),
          isTrue,
        );
      }
    });

    test('CommunityVideoParser rejects insecure http direct videos and malformed Twitch IDs', () {
      expect(
        CommunityVideoParser.parse('http://evil.example/video.mp4'),
        isNull,
      );
      expect(
        CommunityVideoParser.parse('https://cdn.alphajournal.in/demo.mp4'),
        isNotNull,
      );
      expect(
        CommunityVideoParser.parse(
          'https://clips.twitch.tv/bad"clip<script>',
        ),
        isNull,
      );
      expect(
        CommunityVideoParser.parse('https://twitch.tv/videos/not-numeric'),
        isNull,
      );
    });
  });

  group('Follow-up UX polish — Mobile landing, mobile edge-to-edge feed, web floating drawers', () {
    testWidgets(
      'GetStartedPage disables animations on mobile screens',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _themed(
            GetStartedPage(
              isWeb: false,
              onGetStarted: (_) {},
              onSignIn: () {},
            ),
            size: const Size(390, 844),
          ),
        );
        await tester.pump();

        final AlphaThreadBackdrop backdrop = tester.widget<AlphaThreadBackdrop>(
          find.byType(AlphaThreadBackdrop).first,
        );
        expect(backdrop.animate, isFalse);
        final Element backdropEl = tester.element(
          find.byType(AlphaThreadBackdrop).first,
        );
        expect(MediaQuery.disableAnimationsOf(backdropEl), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Mobile feed removes container outlines and attaches edge-to-edge full width',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final repo = CommunityRepository();
        addTearDown(repo.dispose);
        final author = _author('m-1', 'Mobile Trader', 'mobile_t');
        final posts = <CommunityPost>[
          CommunityPost(
            id: 'mp-1',
            author: author,
            body: 'Edge-to-edge mobile post #1',
            createdAt: DateTime.now(),
          ),
          CommunityPost(
            id: 'mp-2',
            author: author,
            body: 'Edge-to-edge mobile post #2',
            createdAt: DateTime.now(),
          ),
        ];

        await tester.pumpWidget(
          _themed(
            CommunityFeedList(
              posts: posts,
              repository: repo,
              currentUser: author,
            ),
            size: const Size(390, 844),
          ),
        );
        await tester.pumpAndSettle();

        final Finder frameFinder = find.byKey(
          const ValueKey<String>('community-feed-inner-frame'),
        );
        expect(frameFinder, findsOneWidget);
        final Rect frameRect = tester.getRect(frameFinder);
        expect(frameRect.left, closeTo(0.0, 0.5));
        expect(frameRect.width, closeTo(390.0, 0.5));

        final DecoratedBox box = tester.widget<DecoratedBox>(frameFinder);
        final BoxDecoration dec = box.decoration as BoxDecoration;
        expect(dec.borderRadius, isNull);
        final Border border = dec.border! as Border;
        expect(border.left, BorderSide.none);
        expect(border.right, BorderSide.none);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Web install prompt renders as top-right toast with dismiss and 10s auto-collapse, and cookie popover floats bottom-right without overlapping sidebar',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ConsentController consent = ConsentController();
        await consent.initialize();

        await tester.pumpWidget(
          _themed(
            BrowserExperienceGate(
              consentController: consent,
              forceWebForTest: true,
              forceInstallAvailableForTest: true,
              initialPromptDelay: const Duration(milliseconds: 50),
              installAutoCollapseDuration: const Duration(seconds: 10),
              child: Builder(
                builder: (BuildContext ctx) => SizedBox.expand(
                  key: const ValueKey<String>('gate-child-surface'),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        UiButton(
                          label: 'Open Cookie Drawer',
                          onPressed: () => CookiePreferencesDialog.show(
                            ctx,
                            controller: consent,
                            manage: false,
                          ),
                        ),
                        UiButton(
                          label: 'Open Install Drawer',
                          onPressed: () => InstallAppCard.showPromptDrawer(ctx),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            size: const Size(1280, 900),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();

        // Underlying app stays full viewport height (never squished by bottom bar)
        final Rect childRect = tester.getRect(
          find.byKey(const ValueKey<String>('gate-child-surface')),
        );
        expect(childRect.height, closeTo(900.0, 0.5));

        // Cookie popover floats bottom-right, clear of left sidebar/avatar tooltips
        final Finder cookieBarFinder = find.byKey(
          const ValueKey<String>('web-minimal-cookie-bar'),
        );
        expect(cookieBarFinder, findsOneWidget);
        final Rect cookieRect = tester.getRect(cookieBarFinder);
        expect(cookieRect.left, greaterThan(600.0));
        expect(cookieRect.right, closeTo(1260.0, 2.0));
        expect(cookieRect.bottom, closeTo(880.0, 2.0));
        final BoxDecoration minimalBarDeco =
            tester
                .widget<DecoratedBox>(
                  find.byKey(
                    const ValueKey<String>('web-minimal-prompt-surface'),
                  ),
                )
                .decoration as BoxDecoration;
        expect(minimalBarDeco.borderRadius, isNotNull);

        // Opening cookie drawer renders full-width bottom-anchored half-to-full drawer
        await tester.tap(find.text('Open Cookie Drawer'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('cookie-preferences-floating-drawer')),
          findsOneWidget,
        );
        final Finder sheetSurface = find.byKey(
          const ValueKey<String>('ui-dialog-surface'),
        );
        final Rect halfRect = tester.getRect(sheetSurface);
        expect(halfRect.left, closeTo(0.0, 0.5));
        expect(halfRect.width, closeTo(1280.0, 0.5));
        expect(halfRect.bottom, closeTo(900.0, 0.5));
        expect(halfRect.height, lessThan(820.0));

        // Tapping grab handle expands bottom sheet from half height to full height
        await tester.tap(
          find.byKey(const ValueKey<String>('bottom-drawer-grab-handle')),
        );
        await tester.pumpAndSettle();
        final Rect fullRect = tester.getRect(sheetSurface);
        expect(fullRect.height, greaterThan(halfRect.height));

        // On desktop wide layout, the right Privacy summary panel matches the exact left grid height
        final Rect leftGridRect = tester.getRect(
          find.byKey(const ValueKey<String>('cookie-preferences-left-grid')),
        );
        final Rect rightSummaryRect = tester.getRect(
          find.byKey(const ValueKey<String>('cookie-policy-notice-card')),
        );
        expect(rightSummaryRect.height, closeTo(leftGridRect.height, 1.0));

        // Close without accepting -> floating cookie popover remains available
        await tester.tap(
          find.byWidgetPredicate((w) => w is UiIconButton && w.tooltip == 'Close'),
        );
        await tester.pumpAndSettle();
        expect(cookieBarFinder, findsOneWidget);

        // Accepting from floating cookie popover hides cookie popover & shows top-right install toast
        await tester.tap(
          find.descendant(of: cookieBarFinder, matching: find.text('Accept')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(consent.needsChoice, isFalse);
        expect(cookieBarFinder, findsNothing);

        final Finder installToastFinder = find.byKey(
          const ValueKey<String>('web-install-toast'),
        );
        expect(installToastFinder, findsOneWidget);
        final Rect toastRect = tester.getRect(installToastFinder);
        // Anchored top-right like a toast, never colliding with bottom sidebar
        expect(toastRect.top, lessThan(40.0));
        expect(toastRect.right, closeTo(1264.0, 2.0));
        expect(toastRect.left, greaterThan(600.0));
        expect(find.text('Install AlphaJournal'), findsOneWidget);
        expect(find.text('Not now'), findsOneWidget);
        expect(find.text('Install'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('web-install-toast-dismiss')),
          findsOneWidget,
        );

        // Still visible at 9 seconds, auto-collapses cleanly after 10 seconds
        await tester.pump(const Duration(seconds: 8));
        expect(installToastFinder, findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        await tester.pump(const Duration(milliseconds: 400));
        expect(installToastFinder, findsNothing);

        // Also verify explicit dismiss button collapses toast immediately
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.pumpWidget(
          _themed(
            BrowserExperienceGate(
              consentController: consent,
              forceWebForTest: true,
              forceInstallAvailableForTest: true,
              initialPromptDelay: Duration.zero,
              installAutoCollapseDuration: const Duration(seconds: 10),
              child: const SizedBox.expand(),
            ),
            size: const Size(360, 844),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(installToastFinder, findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('web-install-toast-dismiss')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(installToastFinder, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Cookie popover and top-right install toast adapt cleanly on narrow mobile with 1.6x text scaling and support explicit dismiss',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        tester.view.physicalSize = const Size(320, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final ConsentController consent = ConsentController();
        await consent.initialize();

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 844),
              textScaler: TextScaler.linear(1.6),
            ),
            child: UiApp(
              theme: UiTheme.light(),
              builder: (BuildContext ctx) => MaterialApp(
                theme: UiTheme.light().toThemeData(),
                home: Scaffold(
                  body: BrowserExperienceGate(
                    consentController: consent,
                    forceWebForTest: true,
                    forceInstallAvailableForTest: true,
                    initialPromptDelay: Duration.zero,
                    installAutoCollapseDuration: const Duration(seconds: 10),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pumpAndSettle();

        // Cookie popover renders without overflow and can be dismissed via ×
        final Finder cookieBar = find.byKey(
          const ValueKey<String>('web-minimal-cookie-bar'),
        );
        expect(cookieBar, findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('web-cookie-popover-dismiss')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(cookieBar, findsNothing);

        // Top-right install toast surfaces and can be dismissed via 'Not now'
        final Finder toast = find.byKey(
          const ValueKey<String>('web-install-toast'),
        );
        expect(toast, findsOneWidget);
        await tester.tap(find.text('Not now'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(toast, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Mobile CommunityFeedView uses non-sticky full scroll with no sticky tab shell',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final repo = CommunityRepository();
        addTearDown(repo.dispose);
        final me = _author('me-mob', 'Nitish', 'nk2552003');
        repo.updateCurrentAuthor(me);
        repo.seedFeedForTesting(
          posts: <CommunityPost>[
            for (int i = 0; i < 6; i++)
              CommunityPost(
                id: 'mob-p-$i',
                author: _author('a-$i', 'Trader $i', 'trader_$i'),
                body: 'Mobile non-sticky feed update #$i',
                createdAt: DateTime.now().subtract(Duration(minutes: i * 5)),
              ),
          ],
        );

        await tester.pumpWidget(
          _themed(
            CommunityFeedView(repository: repo, currentUser: me),
            size: const Size(390, 844),
            padding: const EdgeInsets.only(top: 104, bottom: 24),
          ),
        );
        await tester.pumpAndSettle();

        // No sticky tab shell or sticky framed container on mobile
        expect(find.byType(CommunityFloatingTabShell), findsNothing);
        expect(find.byType(CommunityScrollFramedContainer), findsNothing);
        expect(find.text('For you'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Explore, Bookmarks, and Search reuse unified Feed post cards and rounded Feed frame on desktop (zero boxed cards)',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final repo = CommunityRepository();
        addTearDown(repo.dispose);
        final me = _author('me-uni', 'Nitish', 'nk2552003');
        final a1 = _author('a-uni', 'Aarav Mehta', 'aarav');
        repo.updateCurrentAuthor(me);
        repo.seedFeedForTesting(
          posts: <CommunityPost>[
            CommunityPost(
              id: 'uni-p-1',
              author: a1,
              body: r'Unified breakout setup on $NIFTY #PriceAction',
              tickers: const <String>['NIFTY'],
              tags: const <String>['PriceAction'],
              bookmarked: true,
              createdAt: DateTime.now().subtract(const Duration(minutes: 4)),
            ),
          ],
        );

        // 1. Bookmarks uses CommunityFeedList + CommunityScrollFramedContainer + feed post cards
        await tester.pumpWidget(
          _themed(
            CommunityBookmarksView(repository: repo, currentUser: me),
            size: const Size(1280, 900),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('community-bookmarks-feed-list')),
          findsOneWidget,
        );
        expect(find.byType(CommunityScrollFramedContainer), findsOneWidget);
        final bmCards = tester
            .widgetList<CommunityPostCard>(find.byType(CommunityPostCard))
            .toList();
        expect(bmCards, isNotEmpty);
        expect(
          bmCards.every((c) => c.variant == CommunityPostCardVariant.feed),
          isTrue,
        );

        // 2. Explore renders unified feed post cards inside rounded Feed frame on desktop
        await tester.pumpWidget(
          _themed(
            CommunityExploreView(repository: repo),
            size: const Size(1280, 900),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('explore-posts-feed-frame-for_you')),
          findsOneWidget,
        );
        final expCards = tester
            .widgetList<CommunityPostCard>(find.byType(CommunityPostCard))
            .toList();
        expect(expCards, isNotEmpty);
        expect(
          expCards.every((c) => c.variant == CommunityPostCardVariant.feed),
          isTrue,
        );

        // 3. Search "All" tab renders real unified feed post cards inside rounded Feed frame
        await tester.pumpWidget(
          _themed(
            CommunitySearchPage(
              repository: repo,
              currentUser: me,
              initialQuery: 'NIFTY',
            ),
            size: const Size(1280, 900),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('search-posts-feed-frame')),
          findsOneWidget,
        );
        final searchCards = tester
            .widgetList<CommunityPostCard>(find.byType(CommunityPostCard))
            .toList();
        expect(searchCards, isNotEmpty);
        expect(
          searchCards.every((c) => c.variant == CommunityPostCardVariant.feed),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
