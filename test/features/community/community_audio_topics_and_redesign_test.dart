import 'dart:convert';
import 'dart:typed_data';

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/cache/stale_cache_store.dart';
import 'package:alphajournal/core/utils/attachment_compression_service.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/data/community_cache_codec.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/views/community_feed_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_follow_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_hashtag_page.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_audio_attachment_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_composer_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_composer_trigger_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_engagement_bar.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_feed_list.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_new_posts_pill.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_sidebar_widgets.dart';
import 'package:alphajournal/features/community/presentation/widgets/universal_comments_section.dart';
import 'package:alphajournal/features/settings/presentation/pages/shared/trader_profile_preview_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

CommunityAuthor _author(
  String id,
  String name,
  String handle, {
  String? bio,
  String? avatarUrl,
  int followers = 1240,
  int following = 48,
  bool isFollowing = false,
  bool verified = true,
}) => CommunityAuthor(
  id: id,
  handle: handle,
  displayName: name,
  userRole: UserRole.customer,
  bio: bio,
  avatarUrl: avatarUrl,
  followers: followers,
  following: following,
  isFollowing: isFollowing,
  verified: verified,
  subscriptionTier: verified ? 'pro' : 'free',
);

Widget _wrap(
  Widget child, {
  double width = 1280,
  double height = 900,
  double textScale = 1.0,
}) {
  return MaterialApp(
    theme: ThemeData.dark(useMaterial3: true),
    home: MediaQuery(
      data: MediaQueryData(
        size: Size(width, height),
        textScaler: TextScaler.linear(textScale),
      ),
      child: UiThemeScope(
        theme: UiTheme.dark(),
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await StaleCacheStore.clearAll();
  });

  group('StaleCacheStore bounded payload protection', () {
    test(
      'CommunityCacheCodec strips oversized inline data URIs and fits within StaleCacheStore cap',
      () async {
        final hugeDataUri = 'data:image/png;base64,${'A' * 120000}';
        final author = _author(
          '11111111-1111-4111-8111-111111111111',
          'Nitish',
          'nitish_trades',
          avatarUrl: hugeDataUri,
          bio: 'B' * 800,
        );
        final posts = List<CommunityPost>.generate(
          25,
          (i) => CommunityPost(
            id: 'post-$i',
            author: author,
            body: 'Setup #$i with full macro breakdown ${'X' * 1200}',
            createdAt: DateTime.utc(2026, 12, 2, 10, i),
            topic: 'Price Action',
            imageUrls: <String>[
              hugeDataUri,
              'https://cdn.alphajournal.in/img_$i.webp',
            ],
            audioAttachment: const CommunityAudioAttachment(
              url: 'https://cdn.alphajournal.in/brief.mp3',
              title: 'Opening Bell Brief',
              artist: 'AlphaJournal Desk',
              durationSeconds: 95,
              highlightText: 'Wait for VWAP reclaim above 24,500.',
              lyrics: <String>['Volume confirms on 5m close.'],
            ),
            likes: 14,
            comments: 4,
          ),
        );

        final snapshot = CommunityFeedCacheSnapshot(
          posts: posts,
          bookmarkedPosts: posts.take(10).toList(),
          suggestedTraders: <CommunityAuthor>[author],
          followedAuthorIds: const <String>{},
          followerAuthorIds: const <String>{},
          outgoingBlockedUserIds: const <String>{},
          incomingBlockedUserIds: const <String>{},
          notifications: const <CommunityNotificationItem>[],
          news: const <CommunityNewsItem>[],
          trending: const <CommunityTrendItem>[],
          hasMorePosts: true,
        );

        final bounded = CommunityCacheCodec.encodeSnapshotBounded(
          snapshot,
          maxBytes: 120 * 1024,
        );

        final rawBytes = utf8.encode(jsonEncode(bounded)).length;
        expect(rawBytes, lessThanOrEqualTo(120 * 1024));

        final wrote = await StaleCacheStore.write(
          'community_feed',
          actor: 'user-1',
          data: bounded,
          version: CommunityCacheCodec.schemaVersion,
          maxBytes: 128 * 1024,
        );
        expect(wrote, isTrue);

        final entry = await StaleCacheStore.read<CommunityFeedCacheSnapshot?>(
          'community_feed',
          actor: 'user-1',
          expectedVersion: CommunityCacheCodec.schemaVersion,
          decode: CommunityCacheCodec.decodeSnapshot,
        );
        expect(entry, isNotNull);
        final decoded = entry!.data;
        expect(decoded, isNotNull);
        expect(decoded!.posts, isNotEmpty);
        expect(decoded.posts.first.topic, 'Price Action');
        expect(decoded.posts.first.audioAttachment?.title, 'Opening Bell Brief');
        // Oversized data: URI was stripped while HTTPS CDN URL survived!
        expect(
          decoded.posts.first.imageUrls,
          contains('https://cdn.alphajournal.in/img_0.webp'),
        );
        expect(
          decoded.posts.first.imageUrls.any((u) => u.startsWith('data:')),
          isFalse,
        );
      },
    );

    test(
      'encodeCommentsBounded shrinks oversized thread payloads to fit cache cap',
      () async {
        final hugeDataUri = 'data:image/jpeg;base64,${'Z' * 160000}';
        final author = _author(
          '22222222-2222-4222-8222-222222222222',
          'Priya',
          'priya_opt',
          avatarUrl: hugeDataUri,
        );
        final comments = List<CommunityComment>.generate(
          60,
          (i) => CommunityComment(
            id: 'c-$i',
            postId: 'test-post',
            author: author,
            body: 'Comment $i ${'detail ' * 120}',
            createdAt: DateTime.utc(2026, 12, 2, 11, i % 60),
          ),
        );

        final bounded = CommunityCacheCodec.encodeCommentsBounded(
          comments,
          maxBytes: 24 * 1024,
        );
        expect(
          utf8.encode(jsonEncode(bounded)).length,
          lessThanOrEqualTo(24 * 1024),
        );
        final wrote = await StaleCacheStore.write(
          'community_comments:test-post',
          actor: 'user-1',
          data: bounded,
          version: CommunityCacheCodec.schemaVersion,
          maxBytes: 28 * 1024,
        );
        expect(wrote, isTrue);

        final entry = await StaleCacheStore.read<List<CommunityComment>>(
          'community_comments:test-post',
          actor: 'user-1',
          expectedVersion: CommunityCacheCodec.schemaVersion,
          decode: (raw) => raw is List
              ? raw.map(CommunityCacheCodec.decodeComment).toList()
              : const <CommunityComment>[],
        );
        expect(entry, isNotNull);
        expect(entry!.data, isNotEmpty);
      },
    );
  });

  group('Audio attachments, horizontal image carousel, and outlined feed frame', () {
    testWidgets(
      'renders audio pill, horizontal carousel for 3 images, topic header, outlined frame, and replies-only footer',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final author = _author(
          '11111111-1111-4111-8111-111111111111',
          'Aarav Mehta',
          'aarav_trades',
        );
        final post = CommunityPost(
          id: 'post-threads-1',
          author: author,
          body: 'Breaking out above weekly resistance on volume.',
          createdAt: DateTime.now().subtract(const Duration(hours: 2)),
          topic: 'Price Action',
          imageUrls: const <String>[
            'https://example.com/chart1.png',
            'https://example.com/chart2.png',
            'https://example.com/chart3.png',
          ],
          audioAttachment: const CommunityAudioAttachment(
            url: 'https://example.com/audio.mp3',
            title: 'Opening Bell Notes',
            artist: 'Aarav Desk',
            durationSeconds: 74,
            highlightText: 'Wait for clean 15m retest before sizing in.',
            lyrics: <String>['Risk 0.5R below session VWAP.'],
          ),
          likes: 42,
          comments: 7,
        );
        final repo = CommunityRepository(autoFetch: false);
        addTearDown(repo.dispose);
        repo.seedFeedForTesting(posts: <CommunityPost>[post]);

        String? tappedTag;
        await tester.pumpWidget(
          _wrap(
            CommunityFeedList(
              posts: <CommunityPost>[post],
              repository: repo,
              currentUser: author,
              onTagTap: (tag) => tappedTag = tag,
            ),
          ),
        );
        await tester.pump();

        // Outlined inner feed frame present with transparent background (matches outer canvas)
        // and wraps the inner scrollable list so the frame itself stays sticky.
        final frameFinder = find.byKey(
          const ValueKey<String>('community-feed-inner-frame'),
        );
        expect(frameFinder, findsOneWidget);
        final frameBox = tester.widget<DecoratedBox>(frameFinder);
        expect((frameBox.decoration as BoxDecoration).color, Colors.transparent);
        expect(
          find.descendant(of: frameFinder, matching: find.byType(UiLazyList)),
          findsOneWidget,
        );

        // Engagement bar inside post card has no inner top border line
        final engagementBar = tester.widget<CommunityEngagementBar>(
          find.byType(CommunityEngagementBar),
        );
        expect(engagementBar.showBorder, isFalse);

        // Topic breadcrumb rendered & tappable
        expect(find.textContaining('Price Action'), findsOneWidget);
        await tester.tap(find.textContaining('Price Action'));
        await tester.pump();
        expect(tappedTag, 'topic:Price Action');

        // Compact audio pill rendered
        expect(find.byType(CommunityAudioAttachmentCard), findsOneWidget);
        expect(find.textContaining('Opening Bell Notes'), findsOneWidget);

        // Horizontal image carousel rendered for 3 images
        final carouselFinder = find.byKey(
          const ValueKey<String>('community-image-carousel'),
        );
        expect(carouselFinder, findsOneWidget);
        final listView = tester.widget<ListView>(carouselFinder);
        expect(listView.scrollDirection, Axis.horizontal);
        expect(find.text('1/3'), findsOneWidget);

        // Reply footer shows replies count ONLY (no duplicate likes!)
        expect(find.text('7 replies'), findsOneWidget);
        expect(find.textContaining('7 replies ·'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'expanded audio preview card renders highlighted quote and lyrics lines',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          _wrap(
            const Padding(
              padding: EdgeInsets.all(16),
              child: CommunityAudioAttachmentCard(
                compact: false,
                audio: CommunityAudioAttachment(
                  url: 'https://example.com/fear.mp3',
                  title: 'Market Psychology Brief',
                  artist: 'AlphaJournal Desk',
                  highlightText: 'Discipline outperforms prediction every cycle.',
                  lyrics: <String>[
                    'Protect downside first.',
                    'Let winners compound.',
                  ],
                ),
              ),
            ),
            width: 500,
          ),
        );
        await tester.pump();

        expect(find.text('Market Psychology Brief'), findsOneWidget);
        expect(find.text('AlphaJournal Desk'), findsOneWidget);
        expect(
          find.text('Discipline outperforms prediction every cycle.'),
          findsOneWidget,
        );
        expect(find.text('Protect downside first.'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'composer exposes Community or topic selector pill and Attach audio button',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(900, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final author = _author(
          '11111111-1111-4111-8111-111111111111',
          'Nitish',
          'nitish.2432',
        );
        final repo = CommunityRepository(autoFetch: false);
        addTearDown(repo.dispose);

        await tester.pumpWidget(
          _wrap(
            SingleChildScrollView(
              child: CommunityComposerCard(author: author, repository: repo),
            ),
            width: 900,
            height: 900,
          ),
        );
        await tester.pump();

        expect(find.text('Community or topic'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('composer-attach-audio-btn')),
          findsOneWidget,
        );

        // Open topic picker dialog and select a curated topic
        await tester.tap(
          find.byKey(const ValueKey<String>('composer-topic-picker-pill')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Choose community or topic'), findsOneWidget);
        expect(find.text('Price Action'), findsOneWidget);

        await tester.tap(find.text('Price Action'));
        await tester.pumpAndSettle();

        expect(find.textContaining('Price Action'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Topic Hub, Follow Suggestions, and Profile Checklist', () {
    testWidgets(
      'CommunityHashtagPage renders Topic Hub with Join toggle and Post about trigger',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(900, 860));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final author = _author(
          '11111111-1111-4111-8111-111111111111',
          'Aarav',
          'aarav_trades',
        );
        final post = CommunityPost(
          id: 'p-topic-1',
          author: author,
          body: 'Clean breakout setup on NIFTY.',
          createdAt: DateTime.now(),
          topic: 'Price Action',
        );
        final repo = CommunityRepository(autoFetch: false);
        addTearDown(repo.dispose);
        repo.seedFeedForTesting(posts: <CommunityPost>[post]);

        await tester.pumpWidget(
          _wrap(
            CommunityHashtagPage(
              tag: 'topic:Price Action',
              repository: repo,
              currentUser: author,
            ),
            width: 900,
            height: 860,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Price Action'), findsOneWidget);
        expect(find.text('Top'), findsOneWidget);
        expect(find.text('Recent'), findsOneWidget);
        expect(find.text('Traders'), findsOneWidget);
        expect(find.text('Post about Price Action...'), findsOneWidget);
        expect(find.text('Join'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey<String>('topic-hub-join-btn')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Joined'), findsOneWidget);
        expect(repo.isTopicJoined('price-action'), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Follow Suggestions cards render Threads-style rows in both FollowView and right sidebar',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 860));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final t1 = _author(
          't1-id',
          'Marques Brownlee',
          'mkbhd',
          bio: 'Macro & tech momentum analysis.',
          followers: 1700000,
        );
        final repo = CommunityRepository(autoFetch: false);
        addTearDown(repo.dispose);
        repo.seedFeedForTesting(
          posts: <CommunityPost>[
            CommunityPost(
              id: 'p-1',
              author: t1,
              body: 'Hello market',
              createdAt: DateTime.now(),
            ),
          ],
          suggestedTraders: <CommunityAuthor>[t1],
        );

        await tester.pumpWidget(
          _wrap(
            Row(
              children: <Widget>[
                Expanded(child: CommunityFollowView(repository: repo)),
                SizedBox(
                  width: 340,
                  child: SingleChildScrollView(
                    child: CommunityWhoToFollowCard(
                      traders: <CommunityAuthor>[t1],
                      onFollow: (_) {},
                    ),
                  ),
                ),
              ],
            ),
            width: 1280,
            height: 860,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Follow suggestions'), findsAtLeastNWidgets(2));
        expect(find.text('mkbhd'), findsAtLeastNWidgets(2));
        expect(find.text('Marques Brownlee'), findsAtLeastNWidgets(2));
        expect(
          find.text('Macro & tech momentum analysis.'),
          findsAtLeastNWidgets(2),
        );
        expect(find.text('1.7M followers'), findsAtLeastNWidgets(2));
        expect(find.text('Follow'), findsAtLeastNWidgets(2));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'TraderProfilePreviewPage renders Finish your profile checklist with remaining count and Done states',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1024, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final me = _author(
          'me-1',
          'Nitish Kumar',
          'nitish.2432',
          avatarUrl: 'https://example.com/avatar.png',
          bio: '',
          following: 2,
        );
        final repo = CommunityRepository(autoFetch: false);
        addTearDown(repo.dispose);
        repo.seedFeedForTesting(
          posts: <CommunityPost>[
            CommunityPost(
              id: 'my-post-1',
              author: me,
              body: 'First thread!',
              createdAt: DateTime.now(),
            ),
          ],
        );

        bool exploreTapped = false;
        await tester.pumpWidget(
          _wrap(
            TraderProfilePreviewPage(
              displayName: me.displayName,
              handle: me.handle,
              userRole: UserRole.customer,
              avatarUrl: me.avatarUrl,
              bio: '',
              author: me,
              repository: repo,
              isCurrentUser: true,
              onExploreNetwork: () => exploreTapped = true,
            ),
            width: 1024,
            height: 900,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('finish-your-profile-section')),
          findsOneWidget,
        );
        expect(find.text('Finish your profile'), findsOneWidget);
        // Avatar + 1 post done; follow 5 + bio remaining => "2 left"
        expect(find.text('2 left'), findsOneWidget);
        expect(find.text('Follow 5 profiles'), findsOneWidget);
        expect(find.text('See profiles'), findsOneWidget);
        expect(find.text('Create thread'), findsOneWidget);
        expect(find.text('Add profile photo'), findsOneWidget);
        expect(find.text('Done'), findsNWidgets(2));

        await tester.tap(find.text('See profiles'));
        await tester.pump();
        expect(exploreTapped, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'UniversalCommentsSection displays loading skeleton instead of No comments yet while replies load',
      (WidgetTester tester) async {
        final me = _author('me-1', 'Nitish', 'nitish');
        await tester.pumpWidget(
          _wrap(
            SingleChildScrollView(
              child: UniversalCommentsSection(
                targetId: 'post-1',
                targetType: 'post',
                comments: const <CommunityComment>[],
                currentUser: me,
                isLoading: true,
                expectedCount: 3,
                onAddComment: (_, {parentCommentId, sentiment}) async {},
              ),
            ),
            width: 720,
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey<String>('comments-loading-skeleton')),
          findsOneWidget,
        );
        expect(find.text('Loading replies...'), findsOneWidget);
        expect(find.text('3'), findsOneWidget);
        expect(find.text('No comments yet'), findsNothing);

        // Once loading finishes with genuinely 0 comments, empty state appears.
        await tester.pumpWidget(
          _wrap(
            SingleChildScrollView(
              child: UniversalCommentsSection(
                targetId: 'post-1',
                targetType: 'post',
                comments: const <CommunityComment>[],
                currentUser: me,
                isLoading: false,
                expectedCount: 0,
                onAddComment: (_, {parentCommentId, sentiment}) async {},
              ),
            ),
            width: 720,
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey<String>('comments-loading-skeleton')),
          findsNothing,
        );
        expect(find.text('No comments yet'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CommunityComposerTriggerCard omits straight bottom divider and has no hover background fill',
      (WidgetTester tester) async {
        final me = _author('me-1', 'Nitish', 'nitish');
        await tester.pumpWidget(
          _wrap(
            CommunityComposerTriggerCard(
              currentUser: me,
              onTap: (_) {},
            ),
            width: 700,
          ),
        );
        await tester.pump();

        expect(find.byType(UiDivider), findsNothing);
        for (final ink in tester.widgetList<InkWell>(find.byType(InkWell))) {
          expect(ink.hoverColor, Colors.transparent);
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CommunityFeedList renders composer header outside above frame, hugs short content height, and styles New Posts pill without shadow',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(900, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final me = _author('me-1', 'Nitish', 'nitish');
        final shortPost = CommunityPost(
          id: 'short-1',
          author: me,
          body: 'Quick intraday note.',
          createdAt: DateTime.now(),
        );
        final repo = CommunityRepository(autoFetch: false);
        addTearDown(repo.dispose);
        repo.seedFeedForTesting(posts: <CommunityPost>[shortPost]);

        await tester.pumpWidget(
          _wrap(
            Column(
              children: <Widget>[
                CommunityNewPostsPill(count: 2, onTap: () {}),
                Expanded(
                  child: CommunityFeedList(
                    posts: <CommunityPost>[shortPost],
                    header: CommunityComposerTriggerCard(
                      currentUser: me,
                      onTap: (_) {},
                    ),
                    repository: repo,
                    currentUser: me,
                  ),
                ),
              ],
            ),
            width: 900,
            height: 900,
          ),
        );
        await tester.pumpAndSettle();

        // Composer header renders OUTSIDE and ABOVE the rounded scrollable frame
        final frameFinder = find.byKey(
          const ValueKey<String>('community-feed-inner-frame'),
        );
        final composerFinder = find.byType(CommunityComposerTriggerCard);
        expect(composerFinder, findsOneWidget);
        expect(
          find.descendant(
            of: frameFinder,
            matching: composerFinder,
          ),
          findsNothing,
        );
        expect(
          tester.getBottomLeft(composerFinder).dy,
          lessThanOrEqualTo(tester.getTopLeft(frameFinder).dy),
        );
        // Short 1-post feed hugs content height instead of stretching full 900px
        expect(tester.getSize(frameFinder).height, lessThan(600));

        // New Posts pill uses clean outline theme with zero shadow
        final pillBtn = tester.widget<UiButton>(
          find.descendant(
            of: find.byType(CommunityNewPostsPill),
            matching: find.byType(UiButton),
          ),
        );
        expect(pillBtn.variant, UiVariant.outline);
        expect(pillBtn.elevate, isFalse);
        expect(pillBtn.style?.shadow, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CommunityFeedView reveals desktop floating + button when scrolled down and hides it on mobile',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 860));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final me = _author('me-1', 'Nitish', 'nitish');
        final posts = List<CommunityPost>.generate(
          12,
          (int i) => CommunityPost(
            id: 'tall-post-$i',
            author: me,
            body:
                'Detailed multi-line market setup #$i covering NIFTY VWAP reclaim, options gamma positioning, and risk parameters for the session.',
            createdAt: DateTime.now().subtract(Duration(minutes: i * 5)),
          ),
        );
        final repo = CommunityRepository(autoFetch: false);
        addTearDown(repo.dispose);
        repo.seedFeedForTesting(posts: posts);

        await tester.pumpWidget(
          _wrap(
            CommunityFeedView(repository: repo, currentUser: me),
            width: 1280,
            height: 860,
          ),
        );
        await tester.pumpAndSettle();

        final fabFinder = find.byKey(
          const ValueKey<String>('desktop-floating-compose-btn'),
        );
        final frameFinder = find.byKey(
          const ValueKey<String>('community-feed-inner-frame'),
        );

        // At scroll top: composer card is above frame, desktop floating + is hidden.
        expect(fabFinder, findsNothing);
        expect(find.byType(CommunityComposerTriggerCard), findsOneWidget);

        // Scroll down inside the framed list on desktop -> floating + appears.
        await tester.drag(frameFinder, const Offset(0, -320));
        await tester.pumpAndSettle();

        expect(fabFinder, findsOneWidget);
        expect(tester.getSize(fabFinder).width, greaterThanOrEqualTo(44));
        expect(tester.getSize(fabFinder).height, greaterThanOrEqualTo(44));

        // Tapping floating + opens the desktop Create Post side sheet.
        await tester.tap(fabFinder);
        await tester.pumpAndSettle();
        expect(find.text('Create Post'), findsOneWidget);

        // Close sheet, switch to mobile width -> desktop floating + is never rendered.
        await tester.tapAt(const Offset(20, 20));
        await tester.pumpAndSettle();

        await tester.binding.setSurfaceSize(const Size(390, 844));
        await tester.pumpWidget(
          _wrap(
            CommunityFeedView(repository: repo, currentUser: me),
            width: 390,
            height: 844,
          ),
        );
        await tester.pumpAndSettle();
        await tester.drag(frameFinder, const Offset(0, -320));
        await tester.pumpAndSettle();
        expect(fabFinder, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Audio & Image compression before preview and server upload', () {
    test(
      'compressAudio downmixes stereo 44.1kHz WAV to compact mono WAV and extracts duration',
      () async {
        // Synthesize 1.0s stereo 16-bit 44.1kHz PCM WAV (176,444 bytes)
        const sampleRate = 44100;
        const channels = 2;
        const bitsPerSample = 16;
        const frames = sampleRate;
        const dataBytes = frames * channels * (bitsPerSample ~/ 8);
        final bd = ByteData(44 + dataBytes);
        void ascii(int off, String s) {
          for (var i = 0; i < s.length; i++) {
            bd.setUint8(off + i, s.codeUnitAt(i));
          }
        }

        ascii(0, 'RIFF');
        bd.setUint32(4, 36 + dataBytes, Endian.little);
        ascii(8, 'WAVE');
        ascii(12, 'fmt ');
        bd.setUint32(16, 16, Endian.little);
        bd.setUint16(20, 1, Endian.little);
        bd.setUint16(22, channels, Endian.little);
        bd.setUint32(24, sampleRate, Endian.little);
        bd.setUint32(28, sampleRate * channels * 2, Endian.little);
        bd.setUint16(32, channels * 2, Endian.little);
        bd.setUint16(34, bitsPerSample, Endian.little);
        ascii(36, 'data');
        bd.setUint32(40, dataBytes, Endian.little);
        for (var i = 0; i < frames * channels; i++) {
          bd.setInt16(44 + i * 2, ((i % 64) - 32) * 512, Endian.little);
        }
        final rawWav = bd.buffer.asUint8List();

        final compressed = await AttachmentCompressionService.compressAudio(
          bytes: rawWav,
          filename: 'market_brief.wav',
        );

        expect(compressed.isAudio, isTrue);
        expect(compressed.mimeType, 'audio/wav');
        expect(compressed.durationSeconds, 1);
        // Stereo 44.1kHz -> Mono 22.05kHz reduces size by ~75%
        expect(compressed.compressedByteSize, lessThan(rawWav.length ~/ 3));
        expect(compressed.savingsRatio, greaterThan(0.7));
      },
    );

    test(
      'compressAttachment strips oversized ID3v2/ID3v1 bloat from MP3 files while preserving MPEG frames',
      () async {
        const tagPayloadLen = 32768; // 32 KB embedded cover art bloat
        final mp3 = Uint8List(10 + tagPayloadLen + 256 + 128);
        // Leading ID3v2 header
        mp3[0] = 0x49; // 'I'
        mp3[1] = 0x44; // 'D'
        mp3[2] = 0x33; // '3'
        mp3[3] = 0x03; // v2.3
        mp3[4] = 0x00;
        mp3[5] = 0x00;
        // Synchsafe 28-bit integer for 32768 (0x00, 0x02, 0x00, 0x00)
        mp3[6] = (tagPayloadLen >> 21) & 0x7F;
        mp3[7] = (tagPayloadLen >> 14) & 0x7F;
        mp3[8] = (tagPayloadLen >> 7) & 0x7F;
        mp3[9] = tagPayloadLen & 0x7F;
        // Valid MPEG audio frame sync immediately after ID3v2
        final frameStart = 10 + tagPayloadLen;
        mp3[frameStart] = 0xFF;
        mp3[frameStart + 1] = 0xFB;
        // Trailing ID3v1 128-byte 'TAG' block
        final tagStart = mp3.length - 128;
        mp3[tagStart] = 0x54; // 'T'
        mp3[tagStart + 1] = 0x41; // 'A'
        mp3[tagStart + 2] = 0x47; // 'G'

        final compressed = await AttachmentCompressionService.compressAttachment(
          bytes: mp3,
          filename: 'desk_update.mp3',
          mimeType: 'audio/mpeg',
        );

        expect(compressed.isAudio, isTrue);
        expect(compressed.mimeType, 'audio/mpeg');
        expect(compressed.bytes.length, 256);
        expect(compressed.bytes[0], 0xFF);
        expect(compressed.bytes[1], 0xFB);
        expect(compressed.savingsRatio, greaterThan(0.95));
      },
    );
  });
}
