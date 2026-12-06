import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:alphajournal/core/ai/unified_ai_service.dart';
import 'package:alphajournal/core/ai/voice_gateway_service.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/auth/app_session_cleaner.dart';
import 'package:alphajournal/core/config/customer_limitations.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/data/account_access_repository.dart';
import 'package:alphajournal/core/data/app_session.dart';
import 'package:alphajournal/core/linking/link_graph.dart';
import 'package:alphajournal/core/navigation/customer_routes.dart';
import 'package:alphajournal/core/security/screen_privacy_shield.dart';
import 'package:alphajournal/core/update/app_update_models.dart';
import 'package:alphajournal/core/utils/app_visibility.dart';
import 'package:alphajournal/core/widgets/account_access_gate.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/calculators/ui/calculators_screen.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/presentation/views/community_explore_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_follow_view.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_design.dart';
import 'package:alphajournal/features/copilot/data/copilot_controller.dart';
import 'package:alphajournal/features/messages/data/messages_repository.dart';
import 'package:alphajournal/features/settings/data/repositories/privacy_repository.dart';
import 'package:alphajournal/features/workspace/data/workspace_post_service.dart';

class _FlakyAccountAccessRepo extends AccountAccessRepository {
  int calls = 0;

  @override
  Future<AccountAccess> load({bool forceRefresh = false}) async {
    calls++;
    if (calls == 1) {
      return const AccountAccess(
        userId: 'user-1',
        role: UserRole.customer,
        status: 'active',
        tier: AppTier.free,
        features: <String, bool>{},
      );
    }
    throw Exception('SocketException: Failed host lookup');
  }

  @override
  Future<void> recordDestination(String destination) async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppSession.instance.resetForSignOut();
  });

  test('AppSession.resetForSignOut fails closed to Free / traderOnly', () {
    AppSession.instance.startPeriod(AppTier.enterprise, 'annual');
    AppSession.instance.profileMode.value = UserProfileMode.traderAffiliateAdmin;
    expect(AppSession.instance.tier.value, AppTier.enterprise);
    expect(AppSession.instance.hasAuthoritativeTier, isTrue);

    AppSession.instance.resetForSignOut();
    expect(AppSession.instance.tier.value, AppTier.free);
    expect(AppSession.instance.profileMode.value, UserProfileMode.traderOnly);
    expect(AppSession.instance.hasAuthoritativeTier, isFalse);
    expect(AppSession.instance.aiQueriesUsed.value, 0);
  });

  test('PrivacyRepositoryImpl.clearCachedState drops prior GDPR export bytes', () async {
    final repo = PrivacyRepositoryImpl.instance;
    final first = await repo.buildDataExportArchive(forceRebuild: true);
    expect(first.bytes, isNotEmpty);

    repo.clearCachedState();
    // Rebuilding after clear returns a freshly built archive without reusing
    // the cleared buffer instance.
    final second = await repo.buildDataExportArchive(forceRebuild: false);
    expect(identical(first.bytes, second.bytes), isFalse);
  });

  test('VoiceGatewayService blocks TTS and STT when AI quota is exhausted', () async {
    CustomerLimitations.markAiQuotaExhausted();
    addTearDown(() => AppSession.instance.reset());

    final service = VoiceGatewayService(
      proxyUri: () => Uri.parse('https://example.supabase.co/functions/v1/ai-voice'),
      authHeaders: () => const <String, String>{},
    );

    await expectLater(
      service.synthesizeSpeech(text: 'Hello market'),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      service.transcribeAudio(
        bytes: Uint8List.fromList(<int>[1, 2, 3]),
        mimeType: 'audio/m4a',
        filename: 'clip.m4a',
      ),
      throwsA(isA<StateError>()),
    );
  });

  test('AppVisibility ignores transient inactive interruptions', () {
    final events = <bool>[];
    void listener(bool visible) => events.add(visible);
    AppVisibility.instance.didChangeAppLifecycleState(AppLifecycleState.resumed);
    AppVisibility.instance.addListener(listener);
    addTearDown(() => AppVisibility.instance.removeListener(listener));

    AppVisibility.instance.didChangeAppLifecycleState(AppLifecycleState.inactive);
    AppVisibility.instance.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(events, isEmpty);

    AppVisibility.instance.didChangeAppLifecycleState(AppLifecycleState.paused);
    AppVisibility.instance.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(events, <bool>[false, true]);
  });

  test('MessagesRepository ignores notifyListeners after dispose and clears scope', () {
    final repo = MessagesRepository(autoConnect: false);
    MessagesRepositoryScope.repository = repo;
    repo.dispose();
    expect(() => repo.notifyListeners(), returnsNormally);
    expect(identical(MessagesRepositoryScope.repository, repo), isFalse);
    MessagesRepositoryScope.repository.dispose();
  });

  testWidgets(
    'AccountAccessGate stays mounted on transient offline refresh failure',
    (tester) async {
      final repo = _FlakyAccountAccessRepo();
      final controller = TextEditingController(text: 'Unsaved trade thesis');
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        UiApp(
          theme: UiTheme.dark(),
          builder: (_) => MaterialApp(
            home: AccountAccessGate(
              repository: repo,
              destination: 'journal',
              onAccess: (_) {},
              builder: (_) => Scaffold(
                body: TextField(controller: controller),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Unsaved trade thesis'), findsOneWidget);

      // Simulate scheduled refresh failing offline while active.
      AppVisibility.instance.didChangeAppLifecycleState(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 65));
      AppVisibility.instance.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      // Authenticated workspace and draft MUST remain mounted.
      expect(find.text('Unsaved trade thesis'), findsOneWidget);
      expect(find.text('Verification Interrupted'), findsNothing);
    },
  );

  testWidgets(
    'CommunityFloatingTabShell clears AppTopBar and pill bar (with and without banner) on 768px tablet',
    (tester) async {
      tester.view.physicalSize = const Size(768, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const navItems = <AppNavItem>[
        AppNavItem(id: 'workspace', label: 'Desk', icon: Icons.edit_note_outlined),
        AppNavItem(id: 'community', label: 'Community', icon: Icons.forum_outlined),
        AppNavItem(id: 'settings', label: 'Settings', icon: Icons.settings_outlined),
      ];

      double? injectedTop;
      Widget buildHarness({Widget? banner}) => UiApp(
        theme: UiTheme.dark(),
        builder: (_) => MaterialApp(
          home: AppShell(
            sections: const <AppNavSection>[
              AppNavSection(title: 'Main', items: navItems),
            ],
            mobilePrimaryItems: navItems,
            mobileMoreItems: const <AppNavItem>[],
            selectedId: 'community',
            pageTitle: 'Community',
            onSelect: (_) {},
            child: CommunityFloatingTabShell(
              banner: banner,
              tabBar: AppPillTabBar(
                key: const ValueKey<String>('tablet-community-pills'),
                tabs: const <String>['For You', 'Following', 'Topics'],
                selectedIndex: 0,
                onChanged: (_) {},
              ),
              body: Builder(
                builder: (BuildContext bodyCtx) {
                  injectedTop = MediaQuery.paddingOf(bodyCtx).top;
                  return UiLazyList(
                    padding: const EdgeInsets.all(12),
                    itemCount: 1,
                    itemBuilder: (_, _) => const UiCard(
                      key: ValueKey<String>('tablet-first-card'),
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('First card below tabs'),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(buildHarness());
      await tester.pumpAndSettle();

      Rect headerRect = tester.getRect(
        find.byKey(const ValueKey<String>('app-header-surface')),
      );
      Rect pillRect = tester.getRect(
        find.byKey(const ValueKey<String>('tablet-community-pills')),
      );
      Rect cardRect = tester.getRect(
        find.byKey(const ValueKey<String>('tablet-first-card')),
      );

      expect(pillRect.top, greaterThanOrEqualTo(headerRect.bottom));
      expect(injectedTop, greaterThanOrEqualTo(pillRect.bottom));
      expect(cardRect.top, greaterThanOrEqualTo(pillRect.bottom));

      // Adding an error banner above the pill bar must push body inset down too.
      await tester.pumpWidget(
        buildHarness(
          banner: const UiCallout(
            title: 'Offline',
            message: 'Could not refresh community feed.',
            intent: UiIntent.warning,
          ),
        ),
      );
      await tester.pumpAndSettle();

      pillRect = tester.getRect(
        find.byKey(const ValueKey<String>('tablet-community-pills')),
      );
      cardRect = tester.getRect(
        find.byKey(const ValueKey<String>('tablet-first-card')),
      );
      expect(injectedTop, greaterThanOrEqualTo(pillRect.bottom));
      expect(cardRect.top, greaterThanOrEqualTo(pillRect.bottom));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'CommunityExploreView and CommunityFollowView clear floating pill bar on 768px tablet',
    (tester) async {
      tester.view.physicalSize = const Size(768, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const navItems = <AppNavItem>[
        AppNavItem(id: 'workspace', label: 'Desk', icon: Icons.edit_note_outlined),
        AppNavItem(id: 'community', label: 'Community', icon: Icons.forum_outlined),
        AppNavItem(id: 'settings', label: 'Settings', icon: Icons.settings_outlined),
      ];

      final repo = CommunityRepository();
      addTearDown(repo.dispose);

      Widget shell(Widget child) => UiApp(
        theme: UiTheme.dark(),
        builder: (_) => MaterialApp(
          home: AppShell(
            sections: const <AppNavSection>[
              AppNavSection(title: 'Main', items: navItems),
            ],
            mobilePrimaryItems: navItems,
            mobileMoreItems: const <AppNavItem>[],
            selectedId: 'community',
            pageTitle: 'Community',
            onSelect: (_) {},
            child: child,
          ),
        ),
      );

      await tester.pumpWidget(shell(CommunityExploreView(repository: repo)));
      await tester.pump();
      await tester.pump();

      final Rect explorePillRect = tester.getRect(
        find.byKey(const ValueKey<String>('explore-category-tabs')),
      );
      final Rect trendsHeadingRect = tester.getRect(
        find.text('Trends for you'),
      );
      expect(trendsHeadingRect.top, greaterThanOrEqualTo(explorePillRect.bottom));

      await tester.pumpWidget(shell(CommunityFollowView(repository: repo)));
      await tester.pump();
      await tester.pump();

      final Rect followPillRect = tester.getRect(
        find.byType(CommunityPillTabBar),
      );
      final Finder suggestionsHeading = find.text('Follow suggestions');
      if (suggestionsHeading.evaluate().isNotEmpty) {
        expect(
          tester.getRect(suggestionsHeading).top,
          greaterThanOrEqualTo(followPillRect.bottom),
        );
      }

      await tester.tap(find.textContaining('Followers'));
      await tester.pumpAndSettle();

      final Finder emptyFollowers = find.text('No followers yet');
      if (emptyFollowers.evaluate().isNotEmpty) {
        expect(
          tester.getRect(emptyFollowers).top,
          greaterThanOrEqualTo(followPillRect.bottom),
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  test('AppSessionCleaner wipes unscoped user SharedPreferences and singletons', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'alphajournal.admin_console.seats.v1': '[{"id":"seat-1"}]',
      'alphajournal_trading_core_v1': '{"risk":2}',
      'alphajournal_calculator_logged_trades_v1': <String>['{"symbol":"TCS"}'],
      'community_search_history_v1': <String>['secret ticker'],
      'copilot.draft.thread-1': 'Private E2EE draft',
      'unrelated_theme_pref': 'dark',
    });
    AppSession.instance.startPeriod(AppTier.premium, 'annual');

    await AppSessionCleaner.clearAll(
      previousUserId: 'user-a',
      disablePush: false,
    );

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('alphajournal.admin_console.seats.v1'), isNull);
    expect(prefs.getString('alphajournal_trading_core_v1'), isNull);
    expect(prefs.getStringList('alphajournal_calculator_logged_trades_v1'), isNull);
    expect(prefs.getStringList('community_search_history_v1'), isNull);
    expect(prefs.getString('copilot.draft.thread-1'), isNull);
    expect(prefs.getString('unrelated_theme_pref'), 'dark');
    expect(AppSession.instance.tier.value, AppTier.free);
    expect(AppSession.instance.hasAuthoritativeTier, isFalse);
    expect(WorkspacePostService.instance.allLinks, isEmpty);
  });

  test('CopilotScope clears stale controller reference on dispose', () {
    final controller = CopilotController();
    CopilotScope.repository = controller;
    controller.dispose();
    final replacement = CopilotScope.repository;
    expect(identical(replacement, controller), isFalse);
    replacement.dispose();
  });

  testWidgets(
    'CalculatorsScreen closes mounted advanced calculator immediately on downgrade to Free',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      AppSession.instance.changeTier(AppTier.premium);

      await tester.pumpWidget(
        UiApp(
          theme: UiTheme.dark(),
          builder: (_) => const MaterialApp(
            home: Scaffold(
              body: CalculatorsScreen(
                initialCalculatorId: 'black_scholes',
                initiallyOpened: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Downgrade mid-session to Free.
      AppSession.instance.changeTier(AppTier.free);
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Advanced calculators'),
        findsWidgets,
      );
      expect(tester.takeException(), isNull);
    },
  );

  test('AppDeepLink and CustomerRoute resolve /open/<kind>/<id> deep links', () {
    final target = AppDeepLink.target(
      Uri.parse('alphajournal://open/note/note-42'),
    );
    expect(target, isNotNull);
    expect(target!.kind, AppLinkKind.note);
    expect(target.id, 'note-42');

    final stripped = CustomerRoute.parse(Uri.parse('/open/note/note-42'));
    expect(stripped.valid, isTrue);
    expect(stripped.request?.kind, AppLinkKind.note);
    expect(stripped.request?.id, 'note-42');
  });

  test('SupabaseConfig.consumePendingPasswordRecovery is one-shot', () {
    SupabaseConfig.markPendingPasswordRecoveryForTest();
    expect(SupabaseConfig.consumePendingPasswordRecovery(), isTrue);
    expect(SupabaseConfig.consumePendingPasswordRecovery(), isFalse);
  });

  test('ScreenPrivacyShield tracks nested acquire/release claims cleanly', () async {
    await ScreenPrivacyShield.acquire();
    await ScreenPrivacyShield.acquire();
    expect(ScreenPrivacyShield.activeClaims, 2);
    await ScreenPrivacyShield.release();
    expect(ScreenPrivacyShield.activeClaims, 1);
    await ScreenPrivacyShield.release();
    await ScreenPrivacyShield.release();
    expect(ScreenPrivacyShield.activeClaims, 0);
  });

  test('AppBuildIdentity marks iOS as App Store managed (no unsigned IPA)', () {
    final iosInfo = AppBuildIdentity(
      appName: 'AlphaJournal',
      packageName: 'com.nk2552003.alphajournal',
      platform: 'ios',
      version: AppSemanticVersion.parse('1.0.0-beta.3'),
      buildNumber: 4,
    );
    expect(iosInfo.isIos, isTrue);
    expect(iosInfo.usesAppStore, isTrue);
    expect(iosInfo.appStoreUri.host, 'apps.apple.com');
  });

  test('UnifiedAiService rejects oversized prompts exceeding bound', () async {
    final oversized = 'a' * (UnifiedAiService.maxPromptCharacters + 1);
    await expectLater(
      UnifiedAiService.instance.complete(prompt: oversized),
      throwsArgumentError,
    );
  });

  testWidgets(
    'AppDockSafePadding expands to cover bottom on scroll-hide and dock close',
    (WidgetTester tester) async {
      AppDockVisibility.hidden.value = false;
      addTearDown(() => AppDockVisibility.hidden.value = false);

      bool dockVisible = true;
      double keyboardInset = 0.0;
      late StateSetter setHostState;

      await tester.pumpWidget(
        UiApp(
          theme: UiTheme.dark(),
          builder: (_) => MaterialApp(
            home: StatefulBuilder(
              builder: (context, setState) {
                setHostState = setState;
                return AppDockChromeScope(
                  dockVisible: dockVisible,
                  dockBottomInset: dockVisible ? 76.0 : 0.0,
                  keyboardInset: keyboardInset,
                  child: const Scaffold(
                    body: Align(
                      alignment: Alignment.bottomCenter,
                      child: AppDockSafePadding(
                        basePadding: EdgeInsets.only(bottom: 8.0),
                        child: SizedBox(
                          key: ValueKey<String>('pinned-bar'),
                          width: 200,
                          height: 40,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );

      final double screenBottom = tester.getSize(find.byType(Scaffold)).height;
      // Dock visible & revealed -> bar sits 8 + 76 = 84px above bottom edge.
      expect(
        screenBottom -
            tester.getRect(find.byKey(const ValueKey<String>('pinned-bar'))).bottom,
        moreOrLessEquals(84.0),
      );

      // Scroll-hide the dock -> bar glides down to cover bottom (8px base pad).
      AppDockVisibility.hidden.value = true;
      await tester.pumpAndSettle();
      expect(
        screenBottom -
            tester.getRect(find.byKey(const ValueKey<String>('pinned-bar'))).bottom,
        moreOrLessEquals(8.0),
      );

      // Scroll-reveal the dock -> bar glides back up above dock (84px).
      AppDockVisibility.hidden.value = false;
      await tester.pumpAndSettle();
      expect(
        screenBottom -
            tester.getRect(find.byKey(const ValueKey<String>('pinned-bar'))).bottom,
        moreOrLessEquals(84.0),
      );

      // Dock closed (e.g. hideMobileDock or keyboard open) -> covers bottom.
      setHostState(() {
        dockVisible = false;
        keyboardInset = 280.0;
      });
      await tester.pump();
      expect(
        screenBottom -
            tester.getRect(find.byKey(const ValueKey<String>('pinned-bar'))).bottom,
        moreOrLessEquals(8.0),
      );
    },
  );

  testWidgets(
    'UiToastScope glides to bottom when dockHiddenListenable flips true',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final dockHidden = ValueNotifier<bool>(false);
      addTearDown(dockHidden.dispose);
      final hostKey = GlobalKey();

      await tester.pumpWidget(
        UiApp(
          theme: UiTheme.dark(),
          builder: (_) => MaterialApp(
            builder: (_, child) => UiToastScope(
              dockHiddenListenable: dockHidden,
              mobileBottomInset: 88.0,
              child: child ?? const SizedBox.shrink(),
            ),
            home: Scaffold(body: SizedBox(key: hostKey)),
          ),
        ),
      );

      UiToast.info(hostKey.currentContext!, title: 'Dock test toast');
      await tester.pumpAndSettle();
      final double yWhenVisible = tester.getRect(find.text('Dock test toast')).bottom;

      dockHidden.value = true;
      await tester.pumpAndSettle();
      final double yWhenHidden = tester.getRect(find.text('Dock test toast')).bottom;

      expect(yWhenHidden, greaterThan(yWhenVisible + 40.0));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
