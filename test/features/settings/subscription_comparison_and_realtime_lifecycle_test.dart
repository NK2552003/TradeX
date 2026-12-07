import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/features/auth/models/pricing_models.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/journal/data/journal_repository.dart';
import 'package:alphajournal/features/notes/data/notes_repository.dart';
import 'package:alphajournal/features/public_site/data/public_site_repository.dart';
import 'package:alphajournal/features/public_site/presentation/public_pricing_content.dart';
import 'package:alphajournal/features/settings/data/repositories/billing_settings_repository.dart';
import 'package:alphajournal/features/settings/models/billing_models.dart';
import 'package:alphajournal/features/settings/presentation/pages/trader/billing_settings_page.dart';
import 'package:alphajournal/features/strategies/data/strategies_repository.dart';

class _StubBillingRepository extends BillingSettingsRepositoryImpl {
  _StubBillingRepository(this._tier);

  final AppTier _tier;

  @override
  Future<SubscriptionSummary> getSubscription() async => SubscriptionSummary(
    tier: _tier,
    status: _tier == AppTier.free ? 'canceled' : 'active',
    billingCycle: 'monthly',
    renewedAt: DateTime.utc(2026, 12, 1),
    expiresAt: DateTime.utc(2027, 1, 1),
    monthlyAmount: switch (_tier) {
      AppTier.free => 0,
      AppTier.premium => 299,
      AppTier.enterprise => 499,
    },
    annualMonthsBilled: 10,
    usage: const <String, dynamic>{
      'notes_used': 2,
      'trades_logged_this_month': 5,
      'live_playbooks_used': 1,
      'watchlists_used': 1,
      'alerts_used': 1,
      'community_posts_today': 1,
      'community_comments_today': 2,
    },
  );

  @override
  Future<PaymentMethodSummary?> getPaymentMethod() async => null;

  @override
  Future<RetentionOffer?> getRetentionOffer() async => null;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Subscription comparison table & billing details', () {
    test(
      'default pricing catalogue exposes all four complete comparison categories',
      () async {
        final raw = await MockPublicSiteRepository().pricing();
        final catalogue = PricingCatalogueResponse.fromJson(raw);

        expect(catalogue.plans.map((p) => p.name), <String>[
          'Free',
          'Basic',
          'Pro',
        ]);
        expect(catalogue.categories.map((c) => c.id), <String>[
          'workspace_journaling',
          'markets_calculators_ai',
          'community_messaging',
          'sync_performance_security',
        ]);

        final rowIds = catalogue.categories
            .expand((cat) => cat.rows)
            .map((row) => row.id)
            .toSet();
        expect(
          rowIds,
          containsAll(<String>[
            'notes',
            'trades',
            'live_playbooks',
            'watchlists',
            'alerts',
            'pdf_export',
            'advanced_backtest',
            'market_intelligence',
            'world_indices_assets',
            'calculators',
            'ai_queries_per_month',
            'community_posts_per_day',
            'community_comments_per_day',
            'private_messages',
            'ad_free',
            'offline_stale_cache',
            'smart_cdn_media',
            'multi_device_sessions',
            'billing_gst',
          ]),
        );

        final e2eeRow = catalogue.categories
            .expand((cat) => cat.rows)
            .firstWhere((row) => row.id == 'private_messages');
        expect(e2eeRow.freeValue, isFalse);
        expect(e2eeRow.proValue, isTrue);
        expect(e2eeRow.enterpriseValue, isTrue);

        final offlineRow = catalogue.categories
            .expand((cat) => cat.rows)
            .firstWhere((row) => row.id == 'offline_stale_cache');
        expect(offlineRow.freeValue, isTrue);
        expect(offlineRow.proValue, isTrue);
        expect(offlineRow.enterpriseValue, isTrue);
      },
    );

    testWidgets(
      'PublicPricingContent renders full comparison matrix cleanly on tablet',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(820, 1180);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final raw = await MockPublicSiteRepository().pricing();
        final catalogue = PricingCatalogueResponse.fromJson(raw);

        await tester.pumpWidget(
          UiApp(
            theme: UiTheme.dark(),
            builder: (_) => MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: PublicPricingContent(
                    catalogue: catalogue,
                    annual: true,
                    onAnnualChanged: (_) {},
                    onSelect: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Compare features across plans'), findsOneWidget);
        // Comparison categories are lazily mounted inside UiDeferred once scrolled into view.
        final Finder scroller = find.byType(SingleChildScrollView);
        await tester.drag(scroller, const Offset(0, -900));
        await tester.pumpAndSettle();
        expect(
          find.text('Workspace, Journaling & Playbooks'),
          findsOneWidget,
        );
        await tester.drag(scroller, const Offset(0, -1100));
        await tester.pumpAndSettle();
        expect(
          find.text('Market Intelligence, Calculators & AI Copilot'),
          findsOneWidget,
        );
        await tester.drag(scroller, const Offset(0, -1100));
        await tester.pumpAndSettle();
        expect(
          find.text('Community Threads & Private Messaging'),
          findsOneWidget,
        );
        await tester.drag(scroller, const Offset(0, -1100));
        await tester.pumpAndSettle();
        expect(
          find.text('Sync, Offline Cache & Account Security'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'BillingSettingsPage displays included capabilities card for active plan',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(820, 1180);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          UiApp(
            theme: UiTheme.dark(),
            builder: (_) => MaterialApp(
              home: Scaffold(
                body: BillingSettingsPage(
                  repository: _StubBillingRepository(AppTier.premium),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('billing-plan-entitlements-card')),
          findsOneWidget,
        );
        expect(find.text('Included in Basic'), findsOneWidget);
        expect(find.text('Market Intelligence & Screeners'), findsOneWidget);
        expect(
          find.text('Encrypted Private Messages (E2EE)'),
          findsOneWidget,
        );
        expect(find.text('Experience & Offline Sync'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Active-screen-only workspace Realtime watchers', () {
    test(
      'JournalRepositoryImpl attaches and detaches watchers cleanly',
      () async {
        final repo = JournalRepositoryImpl.instance;
        final int baseline = repo.activeWatchers;

        final sub1 = repo.watchAll().listen((_) {});
        final sub2 = repo.watchAll().listen((_) {});
        expect(repo.activeWatchers, baseline + 2);

        await sub1.cancel();
        expect(repo.activeWatchers, baseline + 1);

        await sub2.cancel();
        expect(repo.activeWatchers, baseline);
        if (baseline == 0) {
          expect(repo.isRealtimeSubscribed, isFalse);
        }
      },
    );

    test(
      'NotesRepositoryImpl attaches and detaches watchers cleanly',
      () async {
        final repo = NotesRepositoryImpl.instance;
        final int baseline = repo.activeWatchers;

        final sub = repo.watchAll().listen((_) {});
        expect(repo.activeWatchers, baseline + 1);

        await sub.cancel();
        expect(repo.activeWatchers, baseline);
        if (baseline == 0) {
          expect(repo.isRealtimeSubscribed, isFalse);
        }
      },
    );

    test(
      'StrategiesRepositoryImpl attaches and detaches watchers cleanly',
      () async {
        final repo = StrategiesRepositoryImpl.instance;
        final int baseline = repo.activeWatchers;

        final sub = repo.watchAll().listen((_) {});
        expect(repo.activeWatchers, baseline + 1);

        await sub.cancel();
        expect(repo.activeWatchers, baseline);
        if (baseline == 0) {
          expect(repo.isRealtimeSubscribed, isFalse);
        }
      },
    );
  });

  group('Community Broadcast feed events', () {
    test(
      'post_engagement pings are accepted without queuing phantom new posts',
      () {
        final repo = CommunityRepository();
        addTearDown(repo.dispose);
        repo.handleBroadcastPostEvent(
          event: CommunityRepository.feedBroadcastPostEngagementEvent,
          payload: <String, dynamic>{
            'payload': <String, dynamic>{
              'id': '00000000-0000-4000-8000-000000009991',
            },
          },
        );
        expect(repo.pendingNewPostsCount, 0);
      },
    );

    test(
      'handleBroadcastPostEvent queues published posts and clears deleted posts',
      () {
        final repo = CommunityRepository();
        addTearDown(repo.dispose);

        expect(repo.pendingNewPostsCount, 0);

        repo.handleBroadcastPostEvent(
          event: CommunityRepository.feedBroadcastPostPublishedEvent,
          payload: <String, dynamic>{
            'event_type': 'INSERT',
            'id': '00000000-0000-4000-8000-000000009991',
            'author_id': '00000000-0000-4000-8000-000000000777',
            'is_public': true,
            'moderation_status': 'approved',
            'created_at': DateTime.now().toUtc().toIso8601String(),
          },
        );
        expect(repo.pendingNewPostsCount, 1);

        // Nested payload wrapper format also handled cleanly.
        repo.handleBroadcastPostEvent(
          event: CommunityRepository.feedBroadcastPostPublishedEvent,
          payload: <String, dynamic>{
            'payload': <String, dynamic>{
              'event_type': 'INSERT',
              'id': '00000000-0000-4000-8000-000000009992',
              'author_id': '00000000-0000-4000-8000-000000000778',
              'is_public': true,
              'moderation_status': 'approved',
              'created_at': DateTime.now().toUtc().toIso8601String(),
            },
          },
        );
        expect(repo.pendingNewPostsCount, 2);

        repo.handleBroadcastPostEvent(
          event: CommunityRepository.feedBroadcastPostDeletedEvent,
          payload: <String, dynamic>{
            'event_type': 'DELETE',
            'id': '00000000-0000-4000-8000-000000009991',
          },
        );
        expect(repo.pendingNewPostsCount, 1);
      },
    );
  });
}
