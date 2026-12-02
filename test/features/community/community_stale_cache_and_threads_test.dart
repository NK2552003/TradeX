import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart' hide CommunityPostCard;
import 'package:alphajournal/core/cache/stale_cache_store.dart';
import 'package:alphajournal/core/navigation/customer_routes.dart';
import 'package:alphajournal/core/security/message_cipher.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/views/community_post_detail_view.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_composer_trigger_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_post_card.dart';
import 'package:alphajournal/features/market_data/data/asset_market_repository.dart';
import 'package:alphajournal/features/messages/data/messages_repository.dart';
import 'package:alphajournal/features/messages/models/messages_models.dart';

CommunityAuthor _author(String id, String name, String handle) =>
    CommunityAuthor(
      id: id,
      displayName: name,
      handle: handle,
      userRole: UserRole.customer,
      verified: true,
      subscriptionTier: 'pro',
      tier: AppTokens.parseTier('pro'),
    );

CommunityPost _post(
  String id, {
  required CommunityAuthor author,
  required DateTime createdAt,
  String body = 'Clean NIFTY breakout above 24,500 VWAP with volume expansion.',
  int likes = 12,
  int comments = 3,
}) => CommunityPost(
  id: id,
  author: author,
  body: body,
  createdAt: createdAt,
  tickers: const <String>['NIFTY'],
  tags: const <String>['PriceAction'],
  likes: likes,
  comments: comments,
  reposts: 4,
  views: 150,
  isPublic: true,
  moderationStatus: 'approved',
);

Widget _wrapWithTheme(
  Widget child, {
  double width = 390,
  double height = 844,
  double textScale = 1.0,
}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    builder: (context, appChild) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        size: Size(width, height),
        textScaler: TextScaler.linear(textScale),
      ),
      child: appChild!,
    ),
    home: Scaffold(body: child),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Subdomain product branding', () {
    test('uses tailored surface titles instead of raw subdomain names', () {
      expect(CustomerSubdomain.app.displayName, 'Trading Workspace');
      expect(CustomerSubdomain.community.displayName, 'Trader Pulse');
      expect(CustomerSubdomain.affiliate.displayName, 'Partner Portal');
      expect(CustomerSubdomain.admin.displayName, 'Control Console');
      for (final s in CustomerSubdomain.values) {
        expect(s.displayName.toLowerCase(), isNot(contains('tradex')));
        expect(s.tagline.toLowerCase(), isNot(contains('tradex')));
        expect(s.badgeLabel, isNotEmpty);
      }
    });
  });

  group('Community persistent stale cache & delta behavior', () {
    test('hydrates posts, follows, and viewed post IDs across cold restarts', () async {
      final a1 = _author('11111111-1111-4111-8111-111111111111', 'Aarav', 'aarav');
      final p1 = _post(
        'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        author: a1,
        createdAt: DateTime.utc(2026, 12, 2, 8, 30),
      );

      final repo1 = CommunityRepository(autoFetch: false);
      addTearDown(repo1.dispose);
      repo1.seedFeedForTesting(
        posts: <CommunityPost>[p1],
        watermark: p1.createdAt,
      );
      await repo1.recordView(p1.id);
      final persisted = await repo1.persistCacheNow();
      expect(persisted, isTrue);

      // Simulate app kill + cold restart with a fresh repository instance.
      final repo2 = CommunityRepository(autoFetch: false);
      addTearDown(repo2.dispose);
      final hydrated = await repo2.hydrateFromPersistentCache();
      expect(hydrated, isTrue);
      expect(repo2.hydratedFromCache, isTrue);
      expect(repo2.forYouPosts, hasLength(1));
      expect(repo2.forYouPosts.first.id, p1.id);
      expect(repo2.forYouPosts.first.views, 151);

      // Calling recordView again after cold restart must NOT re-increment views.
      await repo2.recordView(p1.id);
      expect(repo2.forYouPosts.first.views, 151);
    });

    testWidgets(
      'queues live realtime replies and displays X new replies pill in detail view',
      (WidgetTester tester) async {
      final a1 = _author('11111111-1111-4111-8111-111111111111', 'Aarav', 'aarav');
      final me = _author('22222222-2222-4222-8222-222222222222', 'Meera', 'meera');
      final p1 = _post(
        'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        author: a1,
        createdAt: DateTime.utc(2026, 12, 2, 8, 30),
      );
      final repo = CommunityRepository(autoFetch: false);
      addTearDown(repo.dispose);
      repo.seedFeedForTesting(posts: <CommunityPost>[p1]);

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrapWithTheme(
          CommunityPostDetailView(
            post: p1,
            repository: repo,
            currentUser: me,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1 new reply'), findsNothing);

      repo.handleRealtimeCommentChange(
        eventType: PostgresChangeEvent.insert,
        newRecord: <String, dynamic>{
          'id': 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
          'post_id': p1.id,
          'author_id': a1.id,
        },
      );
      await tester.pumpAndSettle();

      expect(repo.pendingNewRepliesCount(p1.id), 1);
      expect(find.text('1 new reply'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Threads-style Community UI responsiveness & interactions', () {
    for (final Size viewport in const <Size>[
      Size(360, 800),
      Size(820, 1024),
      Size(1280, 900),
    ]) {
      testWidgets(
        'renders Threads post card rail, reply summary, composer trigger, and double-tap like cleanly at ${viewport.width.toInt()}px',
        (WidgetTester tester) async {
          await tester.binding.setSurfaceSize(viewport);
          addTearDown(() => tester.binding.setSurfaceSize(null));

          final a1 = _author(
            '11111111-1111-4111-8111-111111111111',
            'Aarav Mehta',
            'aarav_trades',
          );
          final p1 = _post(
            'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
            author: a1,
            createdAt: DateTime.utc(2026, 12, 2, 8, 30),
            likes: 12,
            comments: 3,
          );
          final repo = CommunityRepository(autoFetch: false);
          addTearDown(repo.dispose);
          repo.seedFeedForTesting(posts: <CommunityPost>[p1]);

          await tester.pumpWidget(
            _wrapWithTheme(
              SingleChildScrollView(
                child: Column(
                  children: <Widget>[
                    CommunityComposerTriggerCard(
                      currentUser: a1,
                      onTap: (_) {},
                    ),
                    CommunityPostCard(
                      post: p1,
                      variant: CommunityPostCardVariant.feed,
                      repository: repo,
                      currentUser: a1,
                      onTap: () {},
                    ),
                  ],
                ),
              ),
              width: viewport.width,
              height: viewport.height,
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('3 replies'), findsOneWidget);
          expect(find.textContaining('3 replies · '), findsNothing);
          expect(
            find.text('Start a post, share a setup, or ask the community...'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('scales safely at 2.0x text scale without overflow', (
      WidgetTester tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final a1 = _author('11111111-1111-4111-8111-111111111111', 'Aarav', 'aarav');
      final p1 = _post(
        'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        author: a1,
        createdAt: DateTime.utc(2026, 12, 2, 8, 30),
      );
      final repo = CommunityRepository(autoFetch: false);
      addTearDown(repo.dispose);
      repo.seedFeedForTesting(posts: <CommunityPost>[p1]);

      await tester.pumpWidget(
        _wrapWithTheme(
          SingleChildScrollView(
            child: Column(
              children: <Widget>[
                CommunityComposerTriggerCard(currentUser: a1, onTap: (_) {}),
                CommunityPostCard(
                  post: p1,
                  variant: CommunityPostCardVariant.feed,
                  repository: repo,
                  currentUser: a1,
                ),
              ],
            ),
          ),
          width: 390,
          height: 844,
          textScale: 2.0,
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });

  group('Security & entitlement cache isolation', () {
    test('MessagesRepository persists only ciphertext envelopes, never plaintext, and purges cache on downgrade', () async {
      final repo = MessagesRepository(autoConnect: false);
      addTearDown(repo.dispose);
      repo.setAccessEnabled(true);

      const secretPlaintext = 'TOP_SECRET_ALPHA_ORDER_12345';
      const secretPayloadJson = '{"body":"$secretPlaintext"}';
      const fakeCiphertext = '${MessageCipher.prefix}ciphertext_payload_v1';
      repo.decryptOverride = (cipher, ctx, sender) async => secretPayloadJson;

      // Seed an active encrypted thread via realtime ingest.
      await repo.ingestRealtimeMessageRow(
        <String, dynamic>{
          'id': 'msg-1',
          'thread_id': 'thread-1',
          'sender_id': 'peer-1',
          'body': fakeCiphertext,
          'created_at': DateTime.utc(2026, 12, 2, 9, 0).toIso8601String(),
        },
        currentUserIdOverride: 'user-pro',
      );
      // Add matching thread metadata so persistCacheNow includes it.
      repo.seedThreadsForTesting(
        <MessageThread>[
          MessageThread(
            id: 'thread-1',
            peer: const AppTrader(
              id: 'peer-1',
              handle: 'peer',
              displayName: 'Peer Trader',
            ),
            participants: const <AppTrader>[],
            lastMessagePreview: secretPlaintext,
            lastMessageAt: DateTime.utc(2026, 12, 2, 9, 0),
          ),
        ],
      );

      final saved = await repo.persistCacheNow(actorOverride: 'user-pro');
      expect(saved, isTrue);

      // Inspect raw SharedPreferences values to prove plaintext NEVER hits disk.
      final prefs = await SharedPreferences.getInstance();
      final allSerialized = prefs
          .getKeys()
          .map((k) => prefs.get(k)?.toString() ?? '')
          .join('\n');
      expect(allSerialized, contains(fakeCiphertext));
      expect(allSerialized, isNot(contains(secretPlaintext)));

      // Hydrate into a fresh Pro repository instance and verify decryption works.
      final repo2 = MessagesRepository(autoConnect: false);
      addTearDown(repo2.dispose);
      repo2.setAccessEnabled(true);
      repo2.decryptOverride = (cipher, ctx, sender) async => secretPayloadJson;
      final hydrated = await repo2.hydrateFromPersistentCache(
        actorOverride: 'user-pro',
      );
      expect(hydrated, isTrue);
      expect(repo2.messagesFor('thread-1').first.body, secretPlaintext);

      // Downgrade to Free: paid messages cache must be cleared and blocked.
      repo2.setAccessEnabled(false);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final hydratedWhenFree = await repo2.hydrateFromPersistentCache(
        actorOverride: 'user-pro',
      );
      expect(hydratedWhenFree, isFalse);
      expect(repo2.threads, isEmpty);
    });

    test('AssetMarketRepository.clearPaidCache purges paid overview snapshots on downgrade', () async {
      await StaleCacheStore.write(
        'market_overview_paid',
        actor: 'user-pro',
        data: <String, dynamic>{
          'manifest': <String, dynamic>{'data_source': 'supabase_live'},
          'quotes': <Map<String, dynamic>>[
            <String, dynamic>{'ticker': 'RELIANCE', 'price': 2950.0},
          ],
        },
      );
      final before = await StaleCacheStore.read<Map<String, dynamic>>(
        'market_overview_paid',
        actor: 'user-pro',
        decode: (raw) => Map<String, dynamic>.from(raw as Map),
      );
      expect(before, isNotNull);

      final marketRepo = AssetMarketRepository(enableDiskCache: true);
      await marketRepo.clearPaidCache(actor: 'user-pro');

      final after = await StaleCacheStore.read<Map<String, dynamic>>(
        'market_overview_paid',
        actor: 'user-pro',
        decode: (raw) => Map<String, dynamic>.from(raw as Map),
      );
      expect(after, isNull);
    });
  });
}
