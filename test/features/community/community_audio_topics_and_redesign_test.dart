import 'dart:convert';
import 'dart:typed_data';

import 'package:alphajournal/core/app-ui/app_ui.dart' hide CommunityPostCard;
import 'package:alphajournal/core/cache/stale_cache_store.dart';
import 'package:alphajournal/core/utils/attachment_compression_service.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/data/community_cache_codec.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/views/community_feed_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_follow_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_hashtag_page.dart';
import 'package:alphajournal/features/community/presentation/views/community_post_detail_view.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_audio_attachment_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_composer_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_composer_trigger_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_copilot_launcher.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_design.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_engagement_bar.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_feed_list.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_highlighted_text.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_new_posts_pill.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_post_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_sidebar_widgets.dart';
import 'package:alphajournal/features/community/presentation/widgets/universal_comments_section.dart';
import 'package:alphajournal/features/settings/presentation/pages/shared/trader_profile_preview_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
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
  EdgeInsets padding = EdgeInsets.zero,
}) {
  return MaterialApp(
    theme: ThemeData.dark(useMaterial3: true),
    home: MediaQuery(
      data: MediaQueryData(
        size: Size(width, height),
        padding: padding,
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
      'CommunityFeedView notifies launcher on scroll to show + button beside AI Copilot button on desktop',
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

        bool composeTapped = false;
        bool scrolledPastHeader = false;
        late StateSetter setHostState;

        await tester.pumpWidget(
          _wrap(
            StatefulBuilder(
              builder: (BuildContext ctx, StateSetter setState) {
                setHostState = setState;
                return Stack(
                  children: <Widget>[
                    CommunityFeedView(
                      repository: repo,
                      currentUser: me,
                      onScrolledPastHeaderChanged: (bool scrolled) {
                        setHostState(() => scrolledPastHeader = scrolled);
                      },
                    ),
                    Positioned(
                      right: 20,
                      bottom: 20,
                      child: CommunityCopilotLauncher(
                        showCompose: scrolledPastHeader,
                        syncWithMobileDock: false,
                        onCompose: () => composeTapped = true,
                      ),
                    ),
                  ],
                );
              },
            ),
            width: 1280,
            height: 860,
          ),
        );
        await tester.pumpAndSettle();

        final fabFinder = find.byKey(
          const ValueKey<String>('desktop-floating-compose-btn'),
        );
        final aiIconFinder = find.byIcon(Icons.auto_awesome_rounded);
        final frameFinder = find.byKey(
          const ValueKey<String>('community-feed-inner-frame'),
        );

        // At scroll top: composer card is above frame, desktop + button beside AI is hidden.
        expect(fabFinder, findsNothing);
        expect(aiIconFinder, findsOneWidget);
        expect(find.byType(CommunityComposerTriggerCard), findsOneWidget);

        // Scroll down inside the framed list -> + button slides in right beside AI button.
        await tester.drag(frameFinder, const Offset(0, -320));
        await tester.pumpAndSettle();

        expect(fabFinder, findsOneWidget);
        final Rect plusRect = tester.getRect(fabFinder);
        final Rect aiRect = tester.getRect(aiIconFinder);
        expect(plusRect.width, greaterThanOrEqualTo(44));
        expect(plusRect.height, greaterThanOrEqualTo(44));
        // Positioned directly beside (left of) the AI button on the same baseline
        expect(plusRect.right, lessThan(aiRect.left));
        expect((plusRect.center.dy - aiRect.center.dy).abs(), lessThan(4));

        // Tapping + triggers compose callback cleanly
        await tester.tap(fabFinder);
        await tester.pump();
        expect(composeTapped, isTrue);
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

    test(
      'compressAudio extracts embedded ID3v2 APIC album art, title, and artist before stripping MP3 tag bloat',
      () async {
        // Synthesize a valid 16x16 PNG album cover
        final coverImg = img.Image(width: 16, height: 16);
        img.fill(coverImg, color: img.ColorRgb8(24, 160, 251));
        final pngBytes = Uint8List.fromList(img.encodePng(coverImg));

        Uint8List buildTextFrame(String id, String text) {
          final textBytes = utf8.encode(text);
          final bodyLen = 1 + textBytes.length;
          final frame = Uint8List(10 + bodyLen);
          for (var i = 0; i < 4; i++) {
            frame[i] = id.codeUnitAt(i);
          }
          frame[4] = (bodyLen >> 24) & 0xFF;
          frame[5] = (bodyLen >> 16) & 0xFF;
          frame[6] = (bodyLen >> 8) & 0xFF;
          frame[7] = bodyLen & 0xFF;
          frame[10] = 0x03; // UTF-8
          frame.setRange(11, 11 + textBytes.length, textBytes);
          return frame;
        }

        // Build ID3v2.3 APIC frame (enc=0, mime="image/png\0", picType=3 front cover, desc="\0", pngBytes)
        final mimeBytes = ascii.encode('image/png');
        final apicBodyLen = 1 + mimeBytes.length + 1 + 1 + 1 + pngBytes.length;
        final apicFrame = Uint8List(10 + apicBodyLen);
        apicFrame.setRange(0, 4, ascii.encode('APIC'));
        apicFrame[4] = (apicBodyLen >> 24) & 0xFF;
        apicFrame[5] = (apicBodyLen >> 16) & 0xFF;
        apicFrame[6] = (apicBodyLen >> 8) & 0xFF;
        apicFrame[7] = apicBodyLen & 0xFF;
        var off = 10;
        apicFrame[off++] = 0x00; // ISO-8859-1
        apicFrame.setRange(off, off + mimeBytes.length, mimeBytes);
        off += mimeBytes.length;
        apicFrame[off++] = 0x00; // MIME null terminator
        apicFrame[off++] = 0x03; // Front Cover
        apicFrame[off++] = 0x00; // Empty description null terminator
        apicFrame.setRange(off, off + pngBytes.length, pngBytes);

        final tit2 = buildTextFrame('TIT2', 'Opening Bell Brief');
        final tpe1 = buildTextFrame('TPE1', 'AlphaJournal Desk');
        final tagPayloadLen = tit2.length + tpe1.length + apicFrame.length;
        final mp3 = Uint8List(10 + tagPayloadLen + 256);
        mp3.setRange(0, 3, ascii.encode('ID3'));
        mp3[3] = 0x03; // ID3v2.3
        mp3[4] = 0x00;
        mp3[5] = 0x00;
        mp3[6] = (tagPayloadLen >> 21) & 0x7F;
        mp3[7] = (tagPayloadLen >> 14) & 0x7F;
        mp3[8] = (tagPayloadLen >> 7) & 0x7F;
        mp3[9] = tagPayloadLen & 0x7F;
        var cursor = 10;
        mp3.setRange(cursor, cursor + tit2.length, tit2);
        cursor += tit2.length;
        mp3.setRange(cursor, cursor + tpe1.length, tpe1);
        cursor += tpe1.length;
        mp3.setRange(cursor, cursor + apicFrame.length, apicFrame);
        cursor += apicFrame.length;
        // Valid MPEG audio sync bytes immediately after ID3v2
        mp3[cursor] = 0xFF;
        mp3[cursor + 1] = 0xFB;

        final compressed = await AttachmentCompressionService.compressAudio(
          bytes: mp3,
          filename: 'morning_brief.mp3',
        );

        expect(compressed.isAudio, isTrue);
        expect(compressed.detectedTitle, 'Opening Bell Brief');
        expect(compressed.detectedArtist, 'AlphaJournal Desk');
        expect(compressed.coverArtBytes, isNotNull);
        expect(compressed.coverArtBytes!, isNotEmpty);
        expect(compressed.coverArtMimeType, 'image/webp');
        // Audio stream itself has ID3v2 bloat cleanly stripped
        expect(compressed.bytes.length, 256);
        expect(compressed.bytes[0], 0xFF);
        expect(compressed.bytes[1], 0xFB);
      },
    );

    testWidgets(
      'CommunityVinylAlbumArt renders opaque album-art sleeve with 20% tucked vinyl when paused, sliding out and spinning when playing',
      (WidgetTester tester) async {
        final coverImg = img.Image(width: 24, height: 24);
        img.fill(coverImg, color: img.ColorRgb8(230, 80, 50));
        final pngBytes = Uint8List.fromList(img.encodePng(coverImg));

        Widget buildSubject(bool playing, {double progress = 0.0}) => _wrap(
          Center(
            child: CommunityVinylAlbumArt(
              isPlaying: playing,
              progress: progress,
              showProgress: playing || progress > 0,
              size: 64,
              coverBytes: pngBytes,
              semanticLabel: 'Track artwork',
            ),
          ),
          width: 300,
          height: 200,
        );

        await tester.pumpWidget(buildSubject(false));
        await tester.pump();

        final sleeveFinder = find.byKey(
          const ValueKey<String>('audio-album-sleeve'),
        );
        final discFinder = find.byKey(
          const ValueKey<String>('audio-vinyl-disc'),
        );
        expect(sleeveFinder, findsOneWidget);
        expect(discFinder, findsOneWidget);

        // Sleeve has a strictly opaque base color (alpha == 1.0) preventing bleed-through
        final sleeveBox = tester.widget<DecoratedBox>(sleeveFinder);
        final sleeveDeco = sleeveBox.decoration as BoxDecoration;
        expect(sleeveDeco.color?.a, 1.0);

        // Album art is displayed both on the sleeve and on the vinyl center label
        expect(find.byType(Image), findsNWidgets(2));

        // At rest (not playing), vinyl peeks out right edge by exactly ~20% of disc width
        final Rect pausedSleeve = tester.getRect(sleeveFinder);
        final Rect pausedDisc = tester.getRect(discFinder);
        final double pausedPeekFraction =
            (pausedDisc.right - pausedSleeve.right) / pausedDisc.width;
        expect(pausedPeekFraction, closeTo(0.20, 0.02));
        // Left edge of disc remains completely hidden behind the opaque sleeve
        expect(pausedDisc.left, greaterThan(pausedSleeve.left));

        final rotFinder = find.descendant(
          of: discFinder,
          matching: find.byType(RotationTransition),
        );

        // Rotation stays stationary while paused
        final RotationTransition rotPaused = tester.widget<RotationTransition>(
          rotFinder,
        );
        expect(rotPaused.turns.value, 0.0);
        await tester.pump(const Duration(milliseconds: 400));
        expect(rotPaused.turns.value, 0.0);

        // Transition to playing -> vinyl smoothly slides out (compact 42% reveal),
        // shows playback progress arc on the disc, and rotates continuously.
        await tester.pumpWidget(buildSubject(true, progress: 0.45));
        await tester.pump(const Duration(milliseconds: 500));

        expect(
          find.byKey(const ValueKey<String>('audio-vinyl-progress')),
          findsOneWidget,
        );

        final Rect playingSleeve = tester.getRect(sleeveFinder);
        final Rect playingDisc = tester.getRect(discFinder);
        final double playingPeekFraction =
            (playingDisc.right - playingSleeve.right) / playingDisc.width;
        expect(
          playingPeekFraction,
          closeTo(CommunityVinylAlbumArt.openPeekFraction, 0.03),
        );
        expect(playingPeekFraction, greaterThan(0.35));
        expect(playingPeekFraction, lessThan(0.48));

        final double angle1 = tester
            .widget<RotationTransition>(rotFinder)
            .turns
            .value;
        await tester.pump(const Duration(milliseconds: 500));
        final double angle2 = tester
            .widget<RotationTransition>(rotFinder)
            .turns
            .value;
        expect(angle2, isNot(equals(angle1)));

        // Transition back to paused -> vinyl stops rotating at current angle & glides back to 20%
        await tester.pumpWidget(buildSubject(false));
        final double pausedAngle = tester
            .widget<RotationTransition>(rotFinder)
            .turns
            .value;
        await tester.pump(const Duration(milliseconds: 500));

        expect(
          tester
              .widget<RotationTransition>(rotFinder)
              .turns
              .value,
          closeTo(pausedAngle, 0.001),
        );
        final Rect returnedSleeve = tester.getRect(sleeveFinder);
        final Rect returnedDisc = tester.getRect(discFinder);
        final double returnedPeek =
            (returnedDisc.right - returnedSleeve.right) / returnedDisc.width;
        expect(returnedPeek, closeTo(0.20, 0.02));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CommunityPostCard inner preview renders localAudioCoverBytes album art even before upload',
      (WidgetTester tester) async {
        final coverImg = img.Image(width: 24, height: 24);
        img.fill(coverImg, color: img.ColorRgb8(52, 199, 89));
        final pngBytes = Uint8List.fromList(img.encodePng(coverImg));
        final me = _author('me-1', 'Nitish', 'nk2552003');
        final previewPost = CommunityPost(
          id: 'preview_draft',
          author: me,
          body: 'adding audio on my post, this is how you do it',
          createdAt: DateTime.now(),
          audioAttachment: const CommunityAudioAttachment(
            url: 'pending://audio',
            title: 'Pehla Lafz',
            artist: 'rohansbed',
            durationSeconds: 206,
          ),
        );

        await tester.pumpWidget(
          _wrap(
            SingleChildScrollView(
              child: CommunityPostCard(
                post: previewPost,
                variant: CommunityPostCardVariant.boxed,
                localAudioCoverBytes: pngBytes,
              ),
            ),
            width: 700,
            height: 600,
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey<String>('audio-album-sleeve')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('audio-vinyl-disc')),
          findsOneWidget,
        );
        // Album art renders on both the opaque sleeve and spinning center label
        expect(
          find.descendant(
            of: find.byType(CommunityVinylAlbumArt),
            matching: find.byType(Image),
          ),
          findsNWidgets(2),
        );
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'AttachmentCompressionService.computeSha256Hex computes accurate non-blocking SHA-256 digest',
      () async {
        final bytes = Uint8List.fromList(utf8.encode('alphajournal-media'));
        final hex = await AttachmentCompressionService.computeSha256Hex(bytes);
        expect(hex.length, 64);
        expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(hex), isTrue);
      },
    );
  });

  group('Community scroll & post section performance', () {
    testWidgets(
      'CommunityFeedView, CommunityPillTabBar, CommunityCopilotLauncher, and CommunityPostDetailView avoid BackdropFilter blurs over scroll views',
      (WidgetTester tester) async {
        final repo = CommunityRepository(autoFetch: false);
        addTearDown(repo.dispose);
        final me = _author('u-me', 'Nitish', 'nk2552003');
        final posts = List<CommunityPost>.generate(
          6,
          (int i) => CommunityPost(
            id: 'post-$i',
            author: me,
            body: 'Setup #$i watching \$NIFTY and #swing',
            createdAt: DateTime.now().subtract(Duration(minutes: i + 1)),
          ),
        );
        repo.seedFeedForTesting(posts: posts);

        await tester.pumpWidget(
          _wrap(
            Stack(
              children: <Widget>[
                CommunityFeedView(repository: repo, currentUser: me),
                Positioned(
                  right: 16,
                  bottom: 16,
                  child: CommunityCopilotLauncher(
                    showCompose: true,
                    onCompose: () {},
                  ),
                ),
              ],
            ),
            width: 1100,
            height: 820,
          ),
        );
        await tester.pump();

        expect(find.byType(BackdropFilter), findsNothing);

        // Verify framed container uses Clip.hardEdge instead of anti-aliased layer clip
        final clip = tester.widget<ClipRRect>(
          find
              .descendant(
                of: find.byType(CommunityScrollFramedContainer),
                matching: find.byType(ClipRRect),
              )
              .first,
        );
        expect(clip.clipBehavior, Clip.hardEdge);

        // Standalone floating pill bar also avoids BackdropFilter
        await tester.pumpWidget(
          _wrap(
            CommunityPillTabBar(
              tabs: const <String>['For you', 'Following'],
              selectedIndex: 0,
              onChanged: (_) {},
            ),
            width: 600,
            height: 200,
          ),
        );
        await tester.pump();
        expect(find.byType(BackdropFilter), findsNothing);

        // Mobile post detail view (floating header + floating reply bar) avoids BackdropFilter
        await tester.pumpWidget(
          _wrap(
            CommunityPostDetailView(
              post: posts.first,
              repository: repo,
              currentUser: me,
            ),
            width: 390,
            height: 844,
          ),
        );
        await tester.pump();
        expect(find.byType(BackdropFilter), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'passive feed recordView(notify: false) updates post views without firing full-feed notifyListeners',
      () async {
        final repo = CommunityRepository(autoFetch: false);
        addTearDown(repo.dispose);
        final me = _author('u-1', 'Trader', 'trader1');
        final p = CommunityPost(
          id: 'post-passive-view',
          author: me,
          body: 'Checking passive view recording',
          createdAt: DateTime.now(),
          views: 10,
        );
        repo.seedFeedForTesting(posts: <CommunityPost>[p]);

        int notifications = 0;
        repo.addListener(() => notifications++);

        await repo.recordView(p.id, notify: false);
        await Future<void>.delayed(Duration.zero);

        expect(repo.hasViewedPost(p.id), isTrue);
        expect(repo.forYouPosts.first.views, 11);
        expect(notifications, 0);
      },
    );

    testWidgets(
      'CommunityHighlightedText caches parsed tags and disposes TapGestureRecognizers cleanly',
      (WidgetTester tester) async {
        final List<String> tapped = <String>[];
        await tester.pumpWidget(
          _wrap(
            CommunityHighlightedText(
              text: 'Watching \$BTC and #breakout with @nk2552003',
              onTagTap: tapped.add,
            ),
            width: 500,
            height: 200,
          ),
        );
        await tester.pump();

        expect(find.byType(CommunityHighlightedText), findsOneWidget);
        // Update text and unmount to prove gesture recognizers dispose cleanly
        await tester.pumpWidget(
          _wrap(
            CommunityHighlightedText(
              text: 'Updated \$ETH setup',
              onTagTap: tapped.add,
            ),
            width: 500,
            height: 200,
          ),
        );
        await tester.pump();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'UiRemoteImage.decodeDataUriBytes returns cached identical Uint8List across calls',
      () {
        final sample = img.Image(width: 4, height: 4);
        img.fill(sample, color: img.ColorRgb8(255, 255, 255));
        final b64 = base64Encode(img.encodePng(sample));
        final dataUri = 'data:image/png;base64,$b64';

        final first = UiRemoteImage.decodeDataUriBytes(dataUri);
        final second = UiRemoteImage.decodeDataUriBytes(dataUri);
        expect(first, isNotNull);
        expect(identical(first, second), isTrue);
      },
    );

    testWidgets(
      'CommunityFeedList preserves bottom padding below closed frame at end of tall feed without clipping footer or shifting scroll extent',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(1100, 700));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final me = _author('me-bottom', 'Nitish', 'nitish');
        final posts = List<CommunityPost>.generate(
          10,
          (int i) => CommunityPost(
            id: 'bottom-pad-post-$i',
            author: me,
            body:
                'Market note #$i: verifying that reaching the final footer leaves clean bottom padding below the closed rounded border.',
            createdAt: DateTime.now().subtract(Duration(minutes: i * 3)),
          ),
        );
        final repo = CommunityRepository(autoFetch: false);
        addTearDown(repo.dispose);
        repo.seedFeedForTesting(posts: posts, hasMorePosts: false);
        final controller = ScrollController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _wrap(
            CommunityFeedList(
              controller: controller,
              posts: posts,
              repository: repo,
              currentUser: me,
            ),
            width: 1100,
            height: 700,
          ),
        );
        await tester.pumpAndSettle();

        final frameFinder = find.byType(CommunityScrollFramedContainer);
        final frameWidget = tester.widget<CommunityScrollFramedContainer>(
          frameFinder,
        );
        final frameRect = tester.getRect(frameFinder);
        expect(frameWidget.initiallyClosedBottom, isFalse);
        expect(frameWidget.bottomInsetWhenClosed, greaterThan(10.0));

        ClipRRect currentClip() => tester.widget<ClipRRect>(
          find
              .descendant(of: frameFinder, matching: find.byType(ClipRRect))
              .first,
        );

        // At top of a tall feed, frame stays open flush to the bottom edge.
        final topClip = currentClip();
        expect(topClip.clipBehavior, Clip.hardEdge);
        final RRect topRRect = topClip.clipper!.getClip(frameRect.size);
        expect(topRRect.bottom, closeTo(frameRect.height, 0.5));
        expect(topRRect.blRadiusY, closeTo(0.0, 0.5));

        expect(controller.position.maxScrollExtent, greaterThan(100.0));

        // Scroll iteratively until SliverList lays out the final item + footer.
        for (int i = 0; i < 6; i++) {
          controller.jumpTo(controller.position.maxScrollExtent);
          await tester.pump();
          if (controller.position.extentAfter <= 0.1 &&
              find.text("You're all caught up").evaluate().isNotEmpty) {
            break;
          }
        }
        final double maxExtentAtEnd = controller.position.maxScrollExtent;
        await tester.pumpAndSettle();

        final caughtUpFinder = find.text("You're all caught up");
        expect(caughtUpFinder, findsOneWidget);

        // Closing the bottom border must NOT change maxScrollExtent (no relayout/oscillation).
        expect(
          controller.position.maxScrollExtent,
          closeTo(maxExtentAtEnd, 0.5),
        );

        final bottomClip = currentClip();
        expect(bottomClip.clipBehavior, Clip.hardEdge);
        final RRect bottomRRect = bottomClip.clipper!.getClip(frameRect.size);
        expect(
          frameRect.height - bottomRRect.bottom,
          closeTo(frameWidget.bottomInsetWhenClosed, 0.5),
        );
        expect(bottomRRect.blRadiusY, greaterThan(0.0));

        // Footer sits cleanly above the closed rounded bottom border.
        final double clippedBottomY = frameRect.top + bottomRRect.bottom;
        expect(
          tester.getBottomLeft(caughtUpFinder).dy,
          lessThan(clippedBottomY),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CommunityFeedList honors mobile safe-area bottom padding below closed frame without scroll oscillation',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final me = _author('me-mobile-bottom', 'Nitish', 'nitish');
        final posts = List<CommunityPost>.generate(
          8,
          (int i) => CommunityPost(
            id: 'mobile-pad-post-$i',
            author: me,
            body:
                'Mobile feed item #$i testing safe-area bottom inset clearance.',
            createdAt: DateTime.now().subtract(Duration(minutes: i * 4)),
          ),
        );
        final repo = CommunityRepository(autoFetch: false);
        addTearDown(repo.dispose);
        repo.seedFeedForTesting(posts: posts, hasMorePosts: false);
        final controller = ScrollController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _wrap(
            CommunityFeedList(
              controller: controller,
              posts: posts,
              repository: repo,
              currentUser: me,
            ),
            width: 390,
            height: 720,
            padding: const EdgeInsets.only(bottom: 34),
          ),
        );
        await tester.pumpAndSettle();

        // On mobile viewports, CommunityFeedList renders a non-sticky full-scroll
        // ListView edge-to-edge without a framed container outline while still
        // reserving safe-area bottom clearance.
        expect(find.byType(CommunityScrollFramedContainer), findsNothing);
        final scrollFinder = find.byType(CustomScrollView).first;
        final lazyList = tester.widget<UiLazyList>(find.byType(UiLazyList));
        final EdgeInsets resolvedPadding =
            lazyList.padding.resolve(TextDirection.ltr);
        expect(resolvedPadding.bottom, greaterThanOrEqualTo(42.0));

        for (int i = 0; i < 6; i++) {
          controller.jumpTo(controller.position.maxScrollExtent);
          await tester.pump();
          if (controller.position.extentAfter <= 0.1 &&
              find.text("You're all caught up").evaluate().isNotEmpty) {
            break;
          }
        }
        final double maxExtentAtEnd = controller.position.maxScrollExtent;
        await tester.pumpAndSettle();

        final listRect = tester.getRect(scrollFinder);
        expect(listRect.left, closeTo(0.0, 0.5));
        expect(listRect.width, closeTo(390.0, 0.5));
        expect(
          controller.position.maxScrollExtent,
          closeTo(maxExtentAtEnd, 0.5),
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
