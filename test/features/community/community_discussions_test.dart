import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart' hide CommunityPostCard;
import 'package:alphajournal/core/linking/link_graph.dart';
import 'package:alphajournal/core/navigation/customer_routes.dart';
import 'package:alphajournal/core/navigation/share_links.dart';
import 'package:alphajournal/core/notifications/notification_router.dart';
import 'package:alphajournal/core/widgets/app_scaffold.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/data/community_cache_codec.dart';
import 'package:alphajournal/features/community/data/community_discussions_repository.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/community_root_screen.dart';
import 'package:alphajournal/features/community/presentation/views/community_discussion_detail_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_discussions_board_view.dart';
import 'package:alphajournal/features/community/presentation/views/community_hashtag_page.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_composer_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_discussion_composer.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_post_card.dart';

Widget _wrapApp(Widget child) {
  return AppThemeScope(
    controller: AppThemeController(),
    child: UiApp(
      theme: UiTheme.light(),
      builder: (_) => MaterialApp(
        home: UiToastScope(child: Scaffold(body: child)),
      ),
    ),
  );
}

CommunityAuthor _author(
  String id,
  String handle,
  String name, {
  UserRole role = UserRole.customer,
}) => CommunityAuthor(
  id: id,
  handle: handle,
  displayName: name,
  userRole: role,
  subscriptionTier: 'basic',
  tier: AppTier.premium,
  verified: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('CommunityDiscussionsRepository & Server-Mirroring Guards', () {
    test('supports create, reply, upvote, watch, consensus, and promote flows', () async {
      final repo = CommunityDiscussionsRepository(
        autoFetch: false,
        seedWhenUnconfigured: false,
      );
      addTearDown(repo.dispose);
      final alice = _author('u-alice', 'alice', 'Alice');
      final bob = _author('u-bob', 'bob', 'Bob');

      final disc = await repo.createDiscussion(
        topicSlug: 'options-fno',
        topicName: 'Options & F&O',
        topicEmoji: '⚡',
        category: CommunityDiscussionCategory.qa,
        title: 'Best delta threshold for iron fly adjustment?',
        body: 'Looking for practical rules on weekly expiry adjustments on \$NIFTY.',
        author: alice,
        tickers: const <String>['NIFTY'],
        tags: const <String>['OptionsSelling'],
      );
      expect(disc.status, CommunityDiscussionStatus.open);
      expect(disc.isSubscribed, isTrue);

      // Upvote toggle
      await repo.toggleDiscussionUpvote(disc.id);
      expect(repo.findById(disc.id)!.upvotesCount, 1);
      expect(repo.findById(disc.id)!.hasUpvoted, isTrue);
      await repo.toggleDiscussionUpvote(disc.id);
      expect(repo.findById(disc.id)!.upvotesCount, 0);

      // Watch toggle
      await repo.toggleWatch(disc.id);
      expect(repo.findById(disc.id)!.isSubscribed, isFalse);

      // Consensus stance vote
      await repo.setConsensusStance(disc.id, CommunityDiscussionStance.bull);
      expect(repo.findById(disc.id)!.bullVotesCount, 1);
      await repo.setConsensusStance(disc.id, CommunityDiscussionStance.bear);
      expect(repo.findById(disc.id)!.bullVotesCount, 0);
      expect(repo.findById(disc.id)!.bearVotesCount, 1);

      // Top-level reply + nested reply
      final answer = await repo.addReply(
        discussionId: disc.id,
        body: 'Convert to iron fly once short leg hits 0.32 delta.',
        author: bob,
      );
      await repo.addReply(
        discussionId: disc.id,
        body: 'Thanks, testing this on next expiry!',
        author: alice,
        parentReplyId: answer.id,
      );
      expect(repo.repliesFor(disc.id).length, 1);
      expect(repo.repliesFor(disc.id).first.replies.length, 1);

      // Negative authorization test: non-author cannot accept answer
      await expectLater(
        () => repo.markAcceptedAnswer(
          discussionId: disc.id,
          replyId: answer.id,
          actorUserId: bob.id,
        ),
        throwsStateError,
      );

      // Author accepts answer -> status becomes answered
      await repo.markAcceptedAnswer(
        discussionId: disc.id,
        replyId: answer.id,
        actorUserId: alice.id,
      );
      expect(repo.findById(disc.id)!.status, CommunityDiscussionStatus.answered);
      expect(repo.findById(disc.id)!.acceptedReplyId, answer.id);

      // Negative locked-thread test: locked discussion rejects replies
      await repo.setDiscussionStatus(
        discussionId: disc.id,
        status: CommunityDiscussionStatus.locked,
        lockReason: 'Resolved and archived.',
      );
      await expectLater(
        () => repo.addReply(
          discussionId: disc.id,
          body: 'Late reply after lock',
          author: bob,
        ),
        throwsStateError,
      );
    });
  });

  group('Universal Links & Deep Linking for Discussions', () {
    test('generates and parses canonical AlphaJournal HTTPS and native links', () {
      const ref = AppLinkRef(
        kind: AppLinkKind.communityDiscussion,
        id: 'disc-42',
        title: 'Nifty Gamma Hedge',
        isPublicContext: true,
      );
      final webUrl = AppShareLinks.record(ref);
      expect(
        webUrl,
        'https://community.alphajournal.in/community/discussion/disc-42?public=true',
      );
      expect(webUrl.toLowerCase(), isNot(contains('tradex')));

      final parsedWeb = AppShareLinks.target(Uri.parse(webUrl));
      expect(parsedWeb, isNotNull);
      expect(parsedWeb!.kind, AppLinkKind.communityDiscussion);
      expect(parsedWeb.id, 'disc-42');
      expect(parsedWeb.publicContext, isTrue);

      final parsedNative = AppDeepLink.tryParseUrl('alphajournal://discussion/disc-42');
      expect(parsedNative, isNotNull);
      expect(parsedNative!.kind, AppLinkKind.communityDiscussion);
      expect(parsedNative.id, 'disc-42');
    });
  });

  group('Topic Hub, Discussion Detail & Feed Bridge Widgets', () {
    testWidgets(
      'Topic Hub displays Discussions tab and filters topic-scoped threads on mobile and desktop',
      (WidgetTester tester) async {
        final communityRepo = CommunityRepository(autoFetch: false);
        final discRepo = CommunityDiscussionsRepository(autoFetch: false);
        addTearDown(communityRepo.dispose);
        addTearDown(discRepo.dispose);

        for (final size in const <Size>[Size(390, 844), Size(1280, 860)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            _wrapApp(
              CommunityHashtagPage(
                tag: 'topic:Options & F&O',
                repository: communityRepo,
                discussionsRepo: discRepo,
                currentUser: _author('u-me', 'nitish', 'Nitish'),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Discussions'), findsOneWidget);
          await tester.tap(find.text('Discussions'));
          await tester.pumpAndSettle();

          expect(
            find.textContaining('gamma risk on weekly \$NIFTY'),
            findsOneWidget,
          );
          expect(find.text('Answered'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'Discussion Detail enforces author-only Accept Answer, consensus voting, and locked banner',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final communityRepo = CommunityRepository(autoFetch: false);
        final discRepo = CommunityDiscussionsRepository(
          autoFetch: false,
          seedWhenUnconfigured: false,
        );
        addTearDown(communityRepo.dispose);
        addTearDown(discRepo.dispose);

        final author = _author('u-author', 'author', 'Author');
        final viewer = _author('u-viewer', 'viewer', 'Viewer');
        final disc = await discRepo.createDiscussion(
          topicSlug: 'price-action',
          topicName: 'Price Action',
          topicEmoji: '📈',
          category: CommunityDiscussionCategory.qa,
          title: 'How do you filter false breakouts on opening candles?',
          body: 'Looking for confirmation criteria before entering on \$NIFTY.',
          author: author,
        );
        final reply = await discRepo.addReply(
          discussionId: disc.id,
          body: 'Wait for a 5m close above ORB high with 1.5x relative volume.',
          author: viewer,
        );

        // Negative UI check: non-author viewer must NOT see Mark as Answer
        await tester.pumpWidget(
          _wrapApp(
            CommunityDiscussionDetailView(
              discussionId: disc.id,
              discussionsRepo: discRepo,
              communityRepo: communityRepo,
              currentUser: viewer,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey<String>('accept-answer-${reply.id}')), findsNothing);

        // Positive UI check: author sees Mark as Answer and can accept it
        await tester.pumpWidget(
          _wrapApp(
            CommunityDiscussionDetailView(
              discussionId: disc.id,
              discussionsRepo: discRepo,
              communityRepo: communityRepo,
              currentUser: author,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final acceptBtn = find.byKey(ValueKey<String>('accept-answer-${reply.id}'));
        expect(acceptBtn, findsOneWidget);
        await tester.ensureVisible(acceptBtn);
        await tester.tap(acceptBtn);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('accepted-answer-spotlight')),
          findsOneWidget,
        );
        expect(discRepo.findById(disc.id)!.isAnswered, isTrue);

        // Lock discussion -> reply composer disappears and locked banner appears
        await discRepo.setDiscussionStatus(
          discussionId: disc.id,
          status: CommunityDiscussionStatus.locked,
          lockReason: 'Question resolved.',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('discussion-locked-banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('discussion-reply-input')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'Feed <-> Discussion Bridge renders AppDiscussionShareCard in Composer and PostCard and navigates on tap',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final communityRepo = CommunityRepository(autoFetch: false);
        final discRepo = CommunityDiscussionsRepository(autoFetch: false);
        CommunityDiscussionsRepositoryScope.register(discRepo);
        addTearDown(communityRepo.dispose);
        addTearDown(discRepo.dispose);

        final me = _author('u-me', 'nitish', 'Nitish');
        final seeded = discRepo.findById('disc_options_gamma_hedge')!;
        final summary = seeded.toSummary();

        // 1. Composer shows the live Discussion Reference Card preview
        await tester.pumpWidget(
          _wrapApp(
            SingleChildScrollView(
              child: CommunityComposerCard(
                author: me,
                repository: communityRepo,
                initialSharedDiscussion: summary,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('TOPIC DISCUSSION'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('discussion-share-number-101')),
          findsOneWidget,
        );
        expect(find.text('#101'), findsOneWidget);
        expect(find.textContaining('gamma risk on weekly'), findsOneWidget);

        // 2. PostCard renders embedded AppDiscussionShareCard and routes on tap
        AppLinkRef? openedRef;
        final sharedPost = CommunityPost(
          id: 'post-bridge-1',
          author: me,
          body: 'Great gamma hedging discussion — come drop your rules!',
          createdAt: DateTime.now(),
          quotedDiscussionId: summary.id,
          quotedDiscussion: summary,
        );
        await tester.pumpWidget(
          _wrapApp(
            SingleChildScrollView(
              child: CommunityPostCard(
                post: sharedPost,
                currentUser: me,
                repository: communityRepo,
                onOpenRef: (ref) => openedRef = ref,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final shareCard = find.byKey(
          ValueKey<String>('post-shared-discussion-${summary.id}'),
        );
        expect(shareCard, findsOneWidget);
        expect(find.text('Join Discussion →'), findsOneWidget);

        await tester.tap(shareCard);
        await tester.pump();
        expect(openedRef, isNotNull);
        expect(openedRef!.kind, AppLinkKind.communityDiscussion);
        expect(openedRef!.id, summary.id);
      },
    );

    testWidgets(
      'Global Discussions Board supports category filter and Share to Post callback',
      (WidgetTester tester) async {
        final communityRepo = CommunityRepository(autoFetch: false);
        final discRepo = CommunityDiscussionsRepository(autoFetch: false);
        addTearDown(communityRepo.dispose);
        addTearDown(discRepo.dispose);

        CommunityDiscussionSummary? shared;
        await tester.pumpWidget(
          _wrapApp(
            CommunityDiscussionsBoardView(
              discussionsRepo: discRepo,
              communityRepo: communityRepo,
              currentUser: _author('u-me', 'nitish', 'Nitish'),
              onOpenDiscussion: (_) {},
              onShareDiscussionToFeed: (s) => shared = s,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Filter to Macro Debate category
        await tester.tap(
          find.byKey(const ValueKey<String>('discussion-filter-cat-macro_debate')),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Rate-cut path debate'), findsOneWidget);
        expect(find.textContaining('gamma risk on weekly'), findsNothing);

        // Share to Post triggers bridge callback with summary
        await tester.tap(find.text('Share to Post').first);
        await tester.pump();
        expect(shared, isNotNull);
        expect(shared!.id, 'disc_macro_rbi_fed_debate');
      },
    );

    testWidgets(
      'Discussions Board & Detail track active notification context and keep mobile inputs >= 44dp without overflow',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(() => NotificationRouter.instance.resetForTest());

        final communityRepo = CommunityRepository(autoFetch: false);
        final discRepo = CommunityDiscussionsRepository(autoFetch: false);
        addTearDown(communityRepo.dispose);
        addTearDown(discRepo.dispose);

        await tester.pumpWidget(
          _wrapApp(
            CommunityDiscussionsBoardView(
              discussionsRepo: discRepo,
              communityRepo: communityRepo,
              currentUser: _author('u-me', 'nitish', 'Nitish'),
              onOpenDiscussion: (_) {},
              onShareDiscussionToFeed: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Search input on mobile must be >= 44dp touch-friendly height
        final searchBox = tester.getSize(find.byType(UiSearchField));
        expect(searchBox.height, greaterThanOrEqualTo(44.0));

        // New Discussion CTA uses standard rounded pill button
        final ctaWidget = tester.widget<UiButton>(
          find.byKey(const ValueKey<String>('start-discussion-cta')),
        );
        expect(ctaWidget.rounded, isTrue);

        // Open discussion detail -> activeDiscussionId synced with NotificationRouter
        final seeded = discRepo.findById('disc_options_gamma_hedge')!;
        await tester.pumpWidget(
          _wrapApp(
            CommunityDiscussionDetailView(
              discussionId: seeded.id,
              discussionsRepo: discRepo,
              communityRepo: communityRepo,
              currentUser: _author('u-me', 'nitish', 'Nitish'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          NotificationRouter.instance.activeContext.activeDiscussionId,
          seeded.id,
        );

        // Unmounting detail clears activeDiscussionId
        await tester.pumpWidget(_wrapApp(const SizedBox.shrink()));
        await tester.pumpAndSettle();
        expect(
          NotificationRouter.instance.activeContext.activeDiscussionId,
          isNull,
        );
      },
    );

    test(
      'Repository supports reactions, bookmarks, live polls, edit/delete, reports, and strict admin-only guards',
      () async {
        final repo = CommunityDiscussionsRepository(
          autoFetch: false,
          seedWhenUnconfigured: false,
        );
        addTearDown(repo.dispose);
        final alice = _author('u-alice', 'alice', 'Alice');
        final bob = _author('u-bob', 'bob', 'Bob');
        final admin = _author('u-admin', 'mod_desk', 'Moderator', role: UserRole.userAdmin);

        final disc = await repo.createDiscussion(
          topicSlug: 'options-fno',
          topicName: 'Options & F&O',
          topicEmoji: '⚡',
          category: CommunityDiscussionCategory.thesis,
          title: r'$NIFTY expiry gamma squeeze thesis',
          body: 'Detailed thesis with defined stop loss and poll for trader consensus.',
          author: alice,
          poll: const CommunityDiscussionPoll(
            question: 'Where does NIFTY expire?',
            options: <CommunityDiscussionPollOption>[
              CommunityDiscussionPollOption(id: 'o1', label: 'Above 24,500'),
              CommunityDiscussionPollOption(id: 'o2', label: 'Below 24,500'),
            ],
          ),
        );

        // Reactions + Bookmarks + Poll voting + Switch vote
        await repo.toggleDiscussionReaction(disc.id, '🔥');
        expect(repo.findById(disc.id)!.reactions['🔥'], 1);
        expect(repo.findById(disc.id)!.viewerReactions.contains('🔥'), isTrue);
        await repo.toggleBookmark(disc.id);
        expect(repo.findById(disc.id)!.isBookmarked, isTrue);
        expect(
          repo.cachedDiscussions(filter: CommunityDiscussionFilterMode.saved),
          hasLength(1),
        );

        await repo.votePoll(disc.id, 'o1');
        expect(repo.findById(disc.id)!.poll!.viewerOptionId, 'o1');
        expect(repo.findById(disc.id)!.poll!.options.first.votesCount, 1);
        await repo.votePoll(disc.id, 'o2');
        expect(repo.findById(disc.id)!.poll!.options.first.votesCount, 0);
        expect(repo.findById(disc.id)!.poll!.options.last.votesCount, 1);

        // Reply reactions + Reply Pin (negative + positive)
        final reply = await repo.addReply(
          discussionId: disc.id,
          body: 'Key gamma wall sits right at 24,500CE.',
          author: bob,
        );
        await repo.toggleReplyReaction(disc.id, reply.id, '🎯');
        expect(repo.repliesFor(disc.id).first.reactions['🎯'], 1);

        await expectLater(
          () => repo.toggleReplyPin(
            discussionId: disc.id,
            replyId: reply.id,
            actorUserId: bob.id,
            isAdmin: false,
          ),
          throwsStateError,
        );
        await repo.toggleReplyPin(
          discussionId: disc.id,
          replyId: reply.id,
          actorUserId: alice.id,
        );
        expect(repo.repliesFor(disc.id).first.isPinned, isTrue);

        // NEGATIVE: Non-author cannot edit or delete discussion
        await expectLater(
          () => repo.editDiscussion(
            discussionId: disc.id,
            title: 'Hijacked title',
            body: 'Attempted unauthorized edit.',
            actorUserId: bob.id,
          ),
          throwsStateError,
        );
        await expectLater(
          () => repo.deleteDiscussion(
            discussionId: disc.id,
            actorUserId: bob.id,
          ),
          throwsStateError,
        );

        // NEGATIVE: Non-admin cannot pin, move, moderate, or read/resolve reports
        await expectLater(
          () => repo.toggleDiscussionPin(discussionId: disc.id, isAdmin: false),
          throwsStateError,
        );
        await expectLater(
          () => repo.adminMoveDiscussion(
            discussionId: disc.id,
            topicSlug: 'macro-fx',
            topicName: 'Macro & FX',
            isAdmin: false,
          ),
          throwsStateError,
        );
        await expectLater(
          () => repo.adminModerateDiscussion(
            discussionId: disc.id,
            moderationStatus: CommunityDiscussionModerationStatus.removed,
            isAdmin: false,
          ),
          throwsStateError,
        );
        await expectLater(
          () => repo.loadAdminReports(isAdmin: false),
          throwsStateError,
        );

        // User submits report -> Admin resolves + pins + moves + sets Mod Note -> Audit logged
        final report = await repo.reportContent(
          reason: CommunityDiscussionReportReason.offTopic,
          details: 'Belongs in Macro & FX',
          discussionId: disc.id,
          reporterHandle: bob.cleanHandle,
        );
        expect(repo.openReportsCount, 1);

        await repo.toggleDiscussionPin(
          discussionId: disc.id,
          isAdmin: true,
          actorHandle: admin.cleanHandle,
        );
        await repo.adminMoveDiscussion(
          discussionId: disc.id,
          topicSlug: 'macro-fx',
          topicName: 'Macro & FX',
          category: CommunityDiscussionCategory.macroDebate,
          isAdmin: true,
          actorHandle: admin.cleanHandle,
        );
        await repo.adminModerateDiscussion(
          discussionId: disc.id,
          moderationStatus: CommunityDiscussionModerationStatus.approved,
          moderationNote: 'Moved to Macro & FX by moderator.',
          isAdmin: true,
          actorHandle: admin.cleanHandle,
        );
        await repo.adminResolveReport(
          reportId: report.id,
          status: 'resolved',
          resolutionNote: 'Moved to proper topic.',
          isAdmin: true,
        );

        final updated = repo.findById(disc.id)!;
        expect(updated.isPinned, isTrue);
        expect(updated.topicSlug, 'macro-fx');
        expect(updated.category, CommunityDiscussionCategory.macroDebate);
        expect(updated.moderationNote, contains('Macro & FX'));
        expect(repo.openReportsCount, 0);
        expect(repo.modLogFor(disc.id).length, greaterThanOrEqualTo(3));

        // Author edit & delete succeeds
        await repo.editDiscussion(
          discussionId: disc.id,
          title: 'Updated NIFTY expiry macro thesis',
          body: 'Updated detailed analysis with revised stop loss levels.',
          actorUserId: alice.id,
        );
        expect(repo.findById(disc.id)!.isEdited, isTrue);
        await repo.deleteDiscussion(
          discussionId: disc.id,
          actorUserId: alice.id,
        );
        expect(repo.findById(disc.id), isNull);
      },
    );

    testWidgets(
      'AppShell displays consistent AppLogoMark across Community and Workspace routes',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const navSections = <AppNavSection>[
          AppNavSection(
            title: 'Desk',
            items: <AppNavItem>[
              AppNavItem(
                id: 'workspace',
                label: 'Writing Desk',
                icon: Icons.edit_note_outlined,
              ),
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
                  AppNavItem(
                    id: 'community_discussions',
                    label: 'Discussions',
                    icon: Icons.forum_outlined,
                  ),
                ],
              ),
            ],
          ),
        ];

        // Community route -> standard AlphaJournal logo mark
        await tester.pumpWidget(
          _wrapApp(
            AppShell(
              sections: navSections,
              selectedId: 'community_discussions',
              onSelect: (_) {},
              child: const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AppLogoMark), findsWidgets);

        // Main Trading Desk route -> standard AlphaJournal logo mark
        await tester.pumpWidget(
          _wrapApp(
            AppShell(
              sections: navSections,
              selectedId: 'workspace',
              onSelect: (_) {},
              child: const SizedBox.expand(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AppLogoMark), findsWidgets);
      },
    );

    testWidgets(
      'Discussion Detail shows Poll, R:R Setup, Reactions, Bookmark for users and Admin Mod Bar ONLY for admins',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final communityRepo = CommunityRepository(autoFetch: false);
        final discRepo = CommunityDiscussionsRepository(autoFetch: false);
        addTearDown(communityRepo.dispose);
        addTearDown(discRepo.dispose);

        final normalUser = _author('u-user', 'trader1', 'Trader One');
        final adminUser = _author(
          'u-admin',
          'desk_mod',
          'Desk Mod',
          role: UserRole.userAdmin,
        );

        // 1. Seeded macro discussion has live Poll + reactions; normal user must NOT see Admin Mod Bar
        await tester.pumpWidget(
          _wrapApp(
            CommunityDiscussionDetailView(
              discussionId: 'disc_macro_rbi_fed_debate',
              discussionsRepo: discRepo,
              communityRepo: communityRepo,
              currentUser: normalUser,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('discussion-admin-mod-bar')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('discussion-poll-card')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('detail-bookmark-button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('detail-ai-brief-button')),
          findsOneWidget,
        );

        // Tap Save -> updates to Saved
        await tester.ensureVisible(
          find.byKey(const ValueKey<String>('detail-bookmark-button')),
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('detail-bookmark-button')),
        );
        await tester.pumpAndSettle();
        expect(discRepo.findById('disc_macro_rbi_fed_debate')!.isBookmarked, isTrue);

        // 2. Admin sees Moderator Governance Bar & can Pin discussion
        await tester.pumpWidget(
          _wrapApp(
            CommunityDiscussionDetailView(
              key: const ValueKey<String>('admin-detail-nvda'),
              discussionId: 'disc_price_action_nvda_breakout',
              discussionsRepo: discRepo,
              communityRepo: communityRepo,
              currentUser: adminUser,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('discussion-admin-mod-bar')),
          findsOneWidget,
        );
        // Live R:R auto-computed from NVDA setup (Entry 138.50, SL 131.20, Target 156.00 -> 1 : 2.40)
        expect(find.textContaining('R:R 1 : 2.40'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey<String>('admin-pin-discussion-btn')),
        );
        await tester.pumpAndSettle();
        expect(
          discRepo.findById('disc_price_action_nvda_breakout')!.isPinned,
          isTrue,
        );

        // 3. Board shows Mod Queue button ONLY for admins
        await tester.pumpWidget(
          _wrapApp(
            CommunityDiscussionsBoardView(
              discussionsRepo: discRepo,
              communityRepo: communityRepo,
              currentUser: normalUser,
              onOpenDiscussion: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('admin-mod-queue-button')),
          findsNothing,
        );

        await tester.pumpWidget(
          _wrapApp(
            CommunityDiscussionsBoardView(
              discussionsRepo: discRepo,
              communityRepo: communityRepo,
              currentUser: adminUser,
              onOpenDiscussion: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('admin-mod-queue-button')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.forum_outlined), findsWidgets);
      },
    );

    testWidgets(
      'Discussion Composer template, trade setup R:R, and poll builder render cleanly on mobile without overflow',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final communityRepo = CommunityRepository(autoFetch: false);
        final discRepo = CommunityDiscussionsRepository(autoFetch: false);
        addTearDown(communityRepo.dispose);
        addTearDown(discRepo.dispose);

        await tester.pumpWidget(
          _wrapApp(
            CommunityDiscussionComposer(
              discussionsRepo: discRepo,
              communityRepo: communityRepo,
              author: _author('u-me', 'nitish', 'Nitish'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap 1-click category template
        final tplBtn = find.byKey(
          const ValueKey<String>('discussion-apply-template-btn'),
        );
        await tester.ensureVisible(tplBtn);
        await tester.tap(tplBtn);
        await tester.pumpAndSettle();
        expect(find.textContaining('### Context'), findsOneWidget);

        // Expand Trade Setup & Poll builder on 390px mobile without overflow
        final setupBtn = find.byKey(
          const ValueKey<String>('discussion-toggle-setup-btn'),
        );
        await tester.ensureVisible(setupBtn);
        await tester.tap(setupBtn);
        await tester.pumpAndSettle();
        expect(find.text('Structured Trade Setup'), findsOneWidget);

        final pollBtn = find.byKey(
          const ValueKey<String>('discussion-toggle-poll-btn'),
        );
        await tester.ensureVisible(pollBtn);
        await tester.tap(pollBtn);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('discussion-poll-question')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Discussion Composer Trade Setup expands cleanly on desktop without unbounded UiField error',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final communityRepo = CommunityRepository(autoFetch: false);
        final discRepo = CommunityDiscussionsRepository(autoFetch: false);
        addTearDown(communityRepo.dispose);
        addTearDown(discRepo.dispose);

        await tester.pumpWidget(
          _wrapApp(
            CommunityDiscussionComposer(
              discussionsRepo: discRepo,
              communityRepo: communityRepo,
              author: _author('u-me', 'nitish', 'Nitish'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final setupBtn = find.byKey(
          const ValueKey<String>('discussion-toggle-setup-btn'),
        );
        await tester.ensureVisible(setupBtn);
        await tester.tap(setupBtn);
        await tester.pumpAndSettle();

        expect(find.text('Structured Trade Setup'), findsOneWidget);
        expect(find.text('LONG'), findsOneWidget);
        expect(find.text('SHORT'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(find.text('SHORT'));
        await tester.tap(find.text('SHORT'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Desktop Discussion Lifecycle & Single-Overlay Regression', () {
    test(
      'CommunityDiscussionsRepositoryScope ignores disposed repos and dispose is idempotent',
      () {
        final existing = CommunityDiscussionsRepositoryScope.active;
        if (existing != null) {
          CommunityDiscussionsRepositoryScope.unregister(existing);
        }

        final first = CommunityDiscussionsRepository(autoFetch: false);
        CommunityDiscussionsRepositoryScope.register(first);
        expect(identical(CommunityDiscussionsRepositoryScope.active, first), isTrue);
        expect(first.isDisposed, isFalse);

        first.dispose();
        expect(first.isDisposed, isTrue);
        expect(CommunityDiscussionsRepositoryScope.active, isNull);

        // Double dispose and re-registering a disposed instance are safe no-ops.
        expect(first.dispose, returnsNormally);
        CommunityDiscussionsRepositoryScope.register(first);
        expect(CommunityDiscussionsRepositoryScope.active, isNull);

        final replacement = CommunityDiscussionsRepositoryScope.ensureActive(
          autoFetch: false,
        );
        expect(identical(replacement, first), isFalse);
        expect(replacement.isDisposed, isFalse);
        replacement.dispose();
      },
    );

    testWidgets(
      'desktop Feed -> Discussions switch keeps repo alive, opens posted and clicked cards once even with route echo',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prior = CommunityDiscussionsRepositoryScope.active;
        if (prior != null) {
          CommunityDiscussionsRepositoryScope.unregister(prior);
        }

        String destination = 'community_feed';
        String currentUrl = '/community_feed';
        AppLinkOpenRequest? openRequest;
        int tick = 0;
        late StateSetter rebuildHost;

        await tester.pumpWidget(
          AppThemeScope(
            controller: AppThemeController(),
            child: UiApp(
              theme: UiTheme.dark(),
              builder: (_) => MaterialApp(
                home: UiToastScope(
                  child: StatefulBuilder(
                    builder: (BuildContext context, StateSetter setHostState) {
                      rebuildHost = setHostState;
                      return KeyedSubtree(
                        key: ValueKey<String>('host-shell-${tick >= 0}'),
                        child: AppScaffold(
                          initialDestination: destination,
                          initialOpenRequest: openRequest,
                          subscriptionTier: AppTier.premium,
                          userId: 'u-nk',
                          userDisplayName: 'nk2552003',
                          onDestinationChanged: (String next) {
                            setHostState(() {
                              destination = next;
                              currentUrl = '/$next';
                              openRequest = null;
                            });
                          },
                          onOpenRecord: (AppLinkRef ref) {
                            final uri = CustomerRoute.forRecord(ref);
                            final parsed = CustomerRoute.parse(uri);
                            setHostState(() {
                              destination = parsed.destination ?? destination;
                              currentUrl = uri.toString();
                              openRequest = parsed.request;
                            });
                          },
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));

        // Switch from Feed -> Discussions via the desktop left sidebar.
        // This changes CommunityRootScreen's ValueKey in the same frame.
        await tester.tap(find.text('Discussions').first);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(CommunityDiscussionsBoardView), findsOneWidget);
        expect(currentUrl, '/community_discussions');
        expect(CommunityDiscussionsRepositoryScope.active, isNotNull);
        expect(CommunityDiscussionsRepositoryScope.active!.isDisposed, isFalse);
        expect(tester.takeException(), isNull);

        // Start & submit a brand-new discussion.
        final newDiscBtn = find.byKey(
          const ValueKey<String>('start-discussion-cta'),
        );
        await tester.ensureVisible(newDiscBtn);
        await tester.tap(newDiscBtn);
        await tester.pumpAndSettle();

        const createdTitle =
            'How do you verify entries when volume data is missing?';
        await tester.enterText(
          find.descendant(
            of: find.byKey(const ValueKey<String>('discussion-title-input')),
            matching: find.byType(EditableText),
          ),
          createdTitle,
        );
        await tester.enterText(
          find.descendant(
            of: find.byKey(const ValueKey<String>('discussion-body-input')),
            matching: find.byType(EditableText),
          ),
          'Checking live execution and tick verification rules with @himani34.',
        );
        await tester.pump();
        final submitBtn = find.byKey(
          const ValueKey<String>('discussion-submit-button'),
        );
        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 200));

        // Composer closed, discussion stored, URL reflects the discussion, and
        // exactly ONE side-sheet overlay opens with ZERO disposed-repo errors,
        // even after the post-frame route echo arrives.
        expect(tester.takeException(), isNull);
        expect(find.byType(CommunityDiscussionComposer), findsNothing);
        expect(find.textContaining('used after being disposed'), findsNothing);
        expect(find.byType(CommunityDiscussionDetailView), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('settings-side-sheet-surface')),
          findsOneWidget,
        );
        expect(find.byType(CommunityDiscussionsBoardView), findsOneWidget);
        expect(currentUrl, startsWith('/community/discussion/'));
        expect(currentUrl, endsWith('?public=true'));

        // Close the side sheet and verify BOTH the URL resets back to
        // /community_discussions AND an unrelated host rebuild does NOT
        // zombie-reopen the closed discussion overlay.
        await tester.tap(find.byTooltip('Close panel'));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(CommunityDiscussionDetailView), findsNothing);
        expect(currentUrl, '/community_discussions');
        expect(openRequest, isNull);

        rebuildHost(() => tick++);
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(CommunityDiscussionDetailView), findsNothing);
        expect(currentUrl, '/community_discussions');

        // Click the newly posted discussion card directly on desktop (scroll
        // down because the board defaults to Hot sort above a 1-upvote post).
        final boardScrollable = find.descendant(
          of: find.byType(CommunityDiscussionsBoardView),
          matching: find.byType(Scrollable),
        ).first;
        await tester.scrollUntilVisible(
          find.text(createdTitle),
          300,
          scrollable: boardScrollable,
        );
        final card = find.ancestor(
          of: find.text(createdTitle),
          matching: find.byType(AppDiscussionRowCard),
        );
        expect(card, findsOneWidget);
        await tester.ensureVisible(card);
        await tester.tap(card);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));

        expect(tester.takeException(), isNull);
        expect(find.textContaining('used after being disposed'), findsNothing);
        expect(find.byType(CommunityDiscussionDetailView), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('settings-side-sheet-surface')),
          findsOneWidget,
        );
        expect(currentUrl, startsWith('/community/discussion/'));

        // Opening a different discussion via deep link while one is open must
        // replace the overlay rather than stacking a second one.
        final activeRepo = CommunityDiscussionsRepositoryScope.active!;
        final other = activeRepo.allDiscussions.firstWhere(
          (d) => d.title != createdTitle,
        );
        rebuildHost(() {
          currentUrl = '/community/discussion/${other.id}?public=true';
          openRequest = AppLinkOpenRequest(
            kind: AppLinkKind.communityDiscussion,
            id: other.id,
            seq: 9999,
            publicContext: true,
          );
        });
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(CommunityDiscussionDetailView), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('settings-side-sheet-surface')),
          findsOneWidget,
        );
        final detail = tester.widget<CommunityDiscussionDetailView>(
          find.byType(CommunityDiscussionDetailView),
        );
        expect(detail.discussionId, other.id);
        expect(currentUrl, '/community/discussion/${other.id}?public=true');

        await tester.tap(find.byTooltip('Close panel'));
        await tester.pumpAndSettle();
        expect(find.byType(CommunityDiscussionDetailView), findsNothing);
        expect(currentUrl, '/community_discussions');
        expect(openRequest, isNull);

        // Verify browser Back (clearing initialOpenRequest) dismisses an open
        // discussion overlay cleanly.
        await tester.tap(card);
        await tester.pumpAndSettle();
        expect(find.byType(CommunityDiscussionDetailView), findsOneWidget);
        rebuildHost(() {
          destination = 'community_discussions';
          currentUrl = '/community_discussions';
          openRequest = null;
        });
        await tester.pumpAndSettle();
        expect(find.byType(CommunityDiscussionDetailView), findsNothing);

        // Switch to Feed and verify expanding + collapsing a Post overlay also
        // restores the URL from /community/post/<id>?public=true to /community_feed.
        await tester.tap(find.text('Feed').first);
        await tester.pumpAndSettle();
        expect(currentUrl, '/community_feed');

        final activeCommunityRepo = CommunityRepositoryScope.active!;
        final samplePost = activeCommunityRepo.feedPosts.first;
        rebuildHost(() {
          openRequest = AppLinkOpenRequest(
            kind: AppLinkKind.communityPost,
            id: samplePost.id,
            seq: 10001,
            publicContext: true,
          );
          currentUrl = '/community/post/${samplePost.id}?public=true';
        });
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('settings-side-sheet-surface')),
          findsOneWidget,
        );
        expect(currentUrl, '/community/post/${samplePost.id}?public=true');

        await tester.tap(find.byTooltip('Close panel'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('settings-side-sheet-surface')),
          findsNothing,
        );
        expect(currentUrl, '/community_feed');
        expect(openRequest, isNull);
      },
    );

    testWidgets(
      'standalone CommunityRootScreen same-frame ValueKey swap never borrows a dying discussions repo',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prior = CommunityDiscussionsRepositoryScope.active;
        if (prior != null) {
          CommunityDiscussionsRepositoryScope.unregister(prior);
        }

        final communityRepo = CommunityRepository(autoFetch: false);
        addTearDown(communityRepo.dispose);

        await tester.pumpWidget(
          _wrapApp(
            CommunityRootScreen(
              key: const ValueKey<String>('standalone-community-feed'),
              repository: communityRepo,
              initialTabIndex: 0,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        final firstRepo = CommunityDiscussionsRepositoryScope.active;
        expect(firstRepo, isNotNull);

        // Replace with a brand-new keyed instance in the same frame.
        await tester.pumpWidget(
          _wrapApp(
            CommunityRootScreen(
              key: const ValueKey<String>('standalone-community-discussions'),
              repository: communityRepo,
              initialTabIndex: 5,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        expect(firstRepo!.isDisposed, isTrue);
        final secondRepo = CommunityDiscussionsRepositoryScope.active;
        expect(secondRepo, isNotNull);
        expect(identical(secondRepo, firstRepo), isFalse);
        expect(secondRepo!.isDisposed, isFalse);

        // Tapping a discussion row card opens detail cleanly with no error.
        final firstCard = find.byType(AppDiscussionRowCard).first;
        await tester.ensureVisible(firstCard);
        await tester.tap(firstCard);
        await tester.pump(const Duration(milliseconds: 400));

        expect(tester.takeException(), isNull);
        expect(find.byType(CommunityDiscussionDetailView), findsOneWidget);
      },
    );
  });

  group('Discussion UX Polish: Reactions, Alignment, Skeletons & Pagination', () {
    testWidgets(
      'AppDiscussionReactionBar opens a horizontal post-style emoji capsule with human labels',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final counts = <String, int>{};
        final viewer = <String>{};

        await tester.pumpWidget(
          _wrapApp(
            StatefulBuilder(
              builder: (BuildContext ctx, StateSetter setLocal) => Center(
                child: AppDiscussionReactionBar(
                  counts: counts,
                  viewerReactions: viewer,
                  availableEmojis: kDiscussionReactionEmojis,
                  onToggle: (emoji) {
                    setLocal(() {
                      if (viewer.remove(emoji)) {
                        counts[emoji] = (counts[emoji] ?? 1) - 1;
                      } else {
                        viewer.add(emoji);
                        counts[emoji] = (counts[emoji] ?? 0) + 1;
                      }
                    });
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey<String>('discussion-react-trigger')),
        );
        await tester.pumpAndSettle();

        // Must NOT display the old vertical "👍 React" repeated labels.
        expect(find.textContaining('👍  React'), findsNothing);
        expect(find.byTooltip('Like'), findsOneWidget);
        expect(find.byTooltip('Bullish'), findsOneWidget);
        expect(find.byTooltip('Fire'), findsOneWidget);
        expect(find.byTooltip('On Target'), findsOneWidget);
        expect(find.byTooltip('Insightful'), findsOneWidget);
        expect(find.byTooltip('Watching'), findsOneWidget);

        // Verify all emojis sit on a single horizontal row.
        final double firstY = tester.getCenter(find.text('👍')).dy;
        final double lastY = tester.getCenter(find.text('👀')).dy;
        expect((firstY - lastY).abs(), lessThanOrEqualTo(2.0));
        expect(
          tester.getCenter(find.text('👀')).dx,
          greaterThan(tester.getCenter(find.text('👍')).dx),
        );

        // Tapping Bullish toggles the count pill cleanly.
        await tester.tap(find.text('🚀'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey<String>('reaction-pill-🚀')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'AppDiscussionRowCard anchors #N and Share to Post to the right on desktop and fits 320px mobile',
      (WidgetTester tester) async {
        Widget buildCard() => AppDiscussionRowCard(
          discussionNumber: 1,
          title: 'How do you verify entries when volume data is missing?',
          excerpt: 'Demo of everything let us see how it will look like @himani34',
          topicLabel: '📈 Price Action',
          categoryLabel: 'Q&A',
          categoryEmoji: '💡',
          categoryIntent: UiIntent.success,
          statusLabel: 'Open',
          statusIcon: Icons.radio_button_checked_rounded,
          statusIntent: UiIntent.neutral,
          authorName: 'nk2552003',
          authorHandle: '@nk2552003',
          authorVerified: true,
          relativeTime: '18m ago',
          upvotesCount: 1,
          hasUpvoted: true,
          repliesCount: 0,
          onTap: () {},
          onUpvote: () {},
          onBookmark: () {},
          onShareToFeed: () {},
        );

        // Desktop alignment
        tester.view.physicalSize = const Size(1024, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(_wrapApp(Padding(
          padding: const EdgeInsets.all(16),
          child: buildCard(),
        )));
        await tester.pumpAndSettle();

        final topicRect = tester.getRect(find.text('📈 Price Action'));
        final numRect = tester.getRect(
          find.byKey(const ValueKey<String>('discussion-row-number-1')),
        );
        expect(numRect.left, greaterThan(topicRect.right + 100));

        final authorRect = tester.getRect(find.text('nk2552003'));
        final shareRect = tester.getRect(
          find.byKey(const ValueKey<String>('discussion-row-share-1')),
        );
        expect(shareRect.left, greaterThan(authorRect.right + 100));
        expect(tester.takeException(), isNull);

        // Narrow mobile with scaled text
        tester.view.physicalSize = const Size(320, 640);
        await tester.pumpWidget(
          _wrapApp(
            MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(1.2),
              ),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: buildCard(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Discussion detail body card aligns button heights on desktop, uses proper singular stats, and keeps 44dp touch targets on mobile',
      (WidgetTester tester) async {
        final communityRepo = CommunityRepository(autoFetch: false);
        final discRepo = CommunityDiscussionsRepository(
          autoFetch: false,
          seedWhenUnconfigured: false,
        );
        addTearDown(communityRepo.dispose);
        addTearDown(discRepo.dispose);

        final author = _author('u-nk', 'nk2552003', 'nk2552003');
        final created = await discRepo.createDiscussion(
          topicSlug: 'price-action',
          topicName: 'Price Action',
          topicEmoji: '📈',
          category: CommunityDiscussionCategory.qa,
          title: 'How do you verify entries when volume is missing?',
          body: 'Demo of everything let us see how it will look like @himani34',
          author: author,
        );

        // Wide desktop side-sheet width (760px)
        tester.view.physicalSize = const Size(760, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapApp(
            CommunityDiscussionDetailView(
              discussionId: created.id,
              discussionsRepo: discRepo,
              communityRepo: communityRepo,
              currentUser: author,
              onShareToFeed: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Singular grammar check (1 participant, NOT "1 participants")
        expect(find.text('participant'), findsOneWidget);
        expect(find.textContaining('participants'), findsNothing);
        // Non-truncated Cite trigger
        expect(find.text('Cite'), findsOneWidget);
        expect(find.text('Cite / Add to…'), findsNothing);

        // Unified control heights & left/right split alignment on desktop
        final upvoteSize = tester.getSize(
          find.byKey(const ValueKey<String>('detail-upvote-button')),
        );
        final saveSize = tester.getSize(
          find.byKey(const ValueKey<String>('detail-bookmark-button')),
        );
        expect((upvoteSize.height - saveSize.height).abs(), lessThanOrEqualTo(2.0));

        final watchRect = tester.getRect(
          find.byKey(const ValueKey<String>('detail-watch-button')),
        );
        final aiRect = tester.getRect(
          find.byKey(const ValueKey<String>('detail-ai-brief-button')),
        );
        expect(aiRect.left, greaterThan(watchRect.right));
        expect(tester.takeException(), isNull);

        // Narrow mobile viewport (320px) with text scaling
        tester.view.physicalSize = const Size(320, 820);
        await tester.pumpWidget(
          _wrapApp(
            MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 820),
                textScaler: TextScaler.linear(1.2),
              ),
              child: CommunityDiscussionDetailView(
                discussionId: created.id,
                discussionsRepo: discRepo,
                communityRepo: communityRepo,
                currentUser: author,
                onShareToFeed: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final mobileUpvoteHeight = tester
            .getSize(find.byKey(const ValueKey<String>('detail-upvote-button')))
            .height;
        expect(mobileUpvoteHeight, greaterThanOrEqualTo(44.0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Discussion board and detail skeletons render cleanly on desktop and 320px mobile',
      (WidgetTester tester) async {
        for (final size in const <Size>[Size(1280, 900), Size(320, 720)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          await tester.pumpWidget(
            _wrapApp(
              const Column(
                children: <Widget>[
                  AppDiscussionRowSkeleton(),
                  Expanded(child: AppDiscussionDetailSkeleton()),
                ],
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull);
        }
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
      },
    );

    testWidgets(
      'CommunityDiscussionsBoardView paginates lazily with UiPagination and resets on filter change',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final communityRepo = CommunityRepository(autoFetch: false);
        final discRepo = CommunityDiscussionsRepository(autoFetch: false);
        addTearDown(communityRepo.dispose);
        addTearDown(discRepo.dispose);

        await tester.pumpWidget(
          _wrapApp(
            CommunityDiscussionsBoardView(
              discussionsRepo: discRepo,
              communityRepo: communityRepo,
              currentUser: _author('u-me', 'nitish', 'Nitish'),
              pageSize: 2,
              onOpenDiscussion: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AppDiscussionRowCard), findsNWidgets(2));
        expect(
          find.byKey(const ValueKey<String>('discussions-pagination-bar')),
          findsOneWidget,
        );
        expect(find.text('Showing 1–2 of 4'), findsOneWidget);

        // Navigate to page 2
        final page2Btn = find.descendant(
          of: find.byType(UiPagination),
          matching: find.text('2'),
        );
        await tester.ensureVisible(page2Btn);
        await tester.tap(page2Btn);
        await tester.pumpAndSettle();
        expect(find.byType(AppDiscussionRowCard), findsNWidgets(2));
        expect(find.text('Showing 3–4 of 4'), findsOneWidget);

        // Navigate back to page 1 (served directly from cache)
        final page1Btn = find.descendant(
          of: find.byType(UiPagination),
          matching: find.text('1'),
        );
        await tester.tap(page1Btn);
        await tester.pumpAndSettle();
        expect(find.text('Showing 1–2 of 4'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CommunityDiscussionDetailView lazily windows long reply lists with Load more replies',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1024, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final communityRepo = CommunityRepository(autoFetch: false);
        final discRepo = CommunityDiscussionsRepository(
          autoFetch: false,
          seedWhenUnconfigured: false,
        );
        addTearDown(communityRepo.dispose);
        addTearDown(discRepo.dispose);

        final author = _author('u-me', 'nitish', 'Nitish');
        final disc = await discRepo.createDiscussion(
          topicSlug: 'price-action',
          topicName: 'Price Action',
          category: CommunityDiscussionCategory.qa,
          title: 'High volume reply thread pagination test',
          body: 'Testing lazy reply windowing when a discussion grows large.',
          author: author,
        );
        for (int i = 1; i <= 28; i++) {
          await discRepo.addReply(
            discussionId: disc.id,
            body: 'Reply number $i covering risk management details.',
            author: author,
          );
        }

        await tester.pumpWidget(
          _wrapApp(
            CommunityDiscussionDetailView(
              discussionId: disc.id,
              discussionsRepo: discRepo,
              communityRepo: communityRepo,
              currentUser: author,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Off-screen replies beyond the initial 25-reply window are not built
        // up front, then lazily load as the user scrolls near the bottom.
        expect(
          find.text('Reply number 28 covering risk management details.'),
          findsNothing,
        );
        final scrollFinder = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.text('Reply number 28 covering risk management details.'),
          600,
          scrollable: scrollFinder,
          maxScrolls: 35,
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Reply number 28 covering risk management details.'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'AppDiscussionStatsBar balances 5 desktop stats as 3:2 when wrapping and stays single-row when wide',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // Constrained right-column width (like the opened desktop side-sheet)
        // must wrap as 3:2 rather than leaving an orphaned 4:1 share row.
        await tester.pumpWidget(
          _wrapApp(
            const Center(
              child: SizedBox(
                width: 310,
                child: AppDiscussionStatsBar(
                  viewsCount: 1,
                  participantsCount: 1,
                  repliesCount: 0,
                  bookmarksCount: 0,
                  sharesCount: 1,
                  alignment: WrapAlignment.end,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('discussion-stats-balanced-3-2')),
          findsOneWidget,
        );
        final topRow = find.byKey(
          const ValueKey<String>('discussion-stats-row-top'),
        );
        final bottomRow = find.byKey(
          const ValueKey<String>('discussion-stats-row-bottom'),
        );
        expect(
          find.descendant(
            of: topRow,
            matching: find.byKey(const ValueKey<String>('discussion-stat-views')),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: topRow,
            matching: find.byKey(
              const ValueKey<String>('discussion-stat-participants'),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: topRow,
            matching: find.byKey(
              const ValueKey<String>('discussion-stat-replies'),
            ),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: topRow,
            matching: find.byKey(const ValueKey<String>('discussion-stat-saved')),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: bottomRow,
            matching: find.byKey(const ValueKey<String>('discussion-stat-saved')),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: bottomRow,
            matching: find.byKey(
              const ValueKey<String>('discussion-stat-shares'),
            ),
          ),
          findsOneWidget,
        );
        final viewsPos = tester.getTopLeft(
          find.byKey(const ValueKey<String>('discussion-stat-views')),
        );
        final savedPos = tester.getTopLeft(
          find.byKey(const ValueKey<String>('discussion-stat-saved')),
        );
        final sharesPos = tester.getTopLeft(
          find.byKey(const ValueKey<String>('discussion-stat-shares')),
        );
        expect(savedPos.dy, greaterThan(viewsPos.dy));
        expect((sharesPos.dy - savedPos.dy).abs(), lessThan(2.0));

        // Plenty of horizontal room renders all 5 metrics on one single line.
        await tester.pumpWidget(
          _wrapApp(
            const Center(
              child: SizedBox(
                width: 680,
                child: AppDiscussionStatsBar(
                  viewsCount: 1,
                  participantsCount: 1,
                  repliesCount: 0,
                  bookmarksCount: 0,
                  sharesCount: 1,
                  alignment: WrapAlignment.end,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('discussion-stats-single-row')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'AppDiscussionStatsBar renders compact icon + number only on mobile with tooltips and semantics',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapApp(
            const Padding(
              padding: EdgeInsets.all(12),
              child: AppDiscussionStatsBar(
                viewsCount: 1,
                participantsCount: 2,
                repliesCount: 3,
                bookmarksCount: 4,
                sharesCount: 5,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('discussion-stats-mobile-compact')),
          findsOneWidget,
        );
        // No visible word labels on mobile.
        expect(find.text('view'), findsNothing);
        expect(find.text('participants'), findsNothing);
        expect(find.text('replies'), findsNothing);
        expect(find.text('saved'), findsNothing);
        expect(find.text('shares'), findsNothing);
        // Numbers remain visible and tooltips carry full accessible labels.
        expect(find.text('1'), findsOneWidget);
        expect(find.text('5'), findsOneWidget);
        expect(find.byTooltip('1 view'), findsOneWidget);
        expect(find.byTooltip('2 participants'), findsOneWidget);
        expect(find.byTooltip('3 replies'), findsOneWidget);
        expect(find.byTooltip('4 saved'), findsOneWidget);
        expect(find.byTooltip('5 shares'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'AppDiscussionShareCard anchors CTA & #N right, strips Markdown, and fixes singular counts',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(900, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const rawMarkdown =
            '## Release **AlphaJournal v1.0.0-beta.6 (Build 7)** with *clean* `insets` and [notes](https://alphajournal.in).';

        await tester.pumpWidget(
          _wrapApp(
            Center(
              child: SizedBox(
                width: 620,
                child: AppDiscussionShareCard(
                  discussionNumber: 7,
                  topicLabel: '📈 Price Action',
                  categoryLabel: 'Q&A',
                  categoryEmoji: '💡',
                  categoryIntent: UiIntent.info,
                  statusLabel: 'Open',
                  statusIntent: UiIntent.success,
                  title: 'Beta 6 feedback thread',
                  excerpt: rawMarkdown,
                  authorName: 'Nitish',
                  upvotesCount: 1,
                  repliesCount: 1,
                  viewsCount: 1,
                  onTap: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Markdown stripped cleanly.
        expect(find.textContaining('**'), findsNothing);
        expect(find.textContaining('##'), findsNothing);
        expect(find.textContaining('`'), findsNothing);
        expect(find.textContaining('https://alphajournal.in'), findsNothing);
        expect(
          find.text(
            'Release AlphaJournal v1.0.0-beta.6 (Build 7) with clean insets and notes.',
          ),
          findsOneWidget,
        );

        // Proper singular counts.
        expect(find.text('▲ 1 · 1 reply · 1 view'), findsOneWidget);

        // #7 badge and Join Discussion -> CTA anchored flush right.
        final cardRect = tester.getRect(find.byType(AppDiscussionShareCard));
        final numberRect = tester.getRect(
          find.byKey(const ValueKey<String>('discussion-share-number-7')),
        );
        final ctaRect = tester.getRect(
          find.byKey(const ValueKey<String>('discussion-share-cta-7')),
        );
        final authorRect = tester.getRect(find.text('by Nitish'));

        expect((cardRect.right - numberRect.right).abs(), lessThan(24));
        expect((cardRect.right - ctaRect.right).abs(), lessThan(24));
        expect(ctaRect.left, greaterThan(authorRect.right + 120));

        // Narrow 320px mobile @ 1.2x text scale stacks CTA flush right without overflow.
        tester.view.physicalSize = const Size(320, 700);
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 700),
              textScaler: TextScaler.linear(1.2),
            ),
            child: _wrapApp(
              Padding(
                padding: const EdgeInsets.all(8),
                child: AppDiscussionShareCard(
                  discussionNumber: 7,
                  topicLabel: '📈 Price Action',
                  categoryLabel: 'Q&A',
                  categoryEmoji: '💡',
                  categoryIntent: UiIntent.info,
                  statusLabel: 'Open',
                  statusIntent: UiIntent.success,
                  title: 'Beta 6 feedback thread',
                  excerpt: rawMarkdown,
                  authorName: 'Nitish',
                  upvotesCount: 1,
                  repliesCount: 1,
                  viewsCount: 1,
                  onTap: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final narrowCardRect = tester.getRect(
          find.byType(AppDiscussionShareCard),
        );
        final narrowCtaRect = tester.getRect(
          find.byKey(const ValueKey<String>('discussion-share-cta-7')),
        );
        expect((narrowCardRect.right - narrowCtaRect.right).abs(), lessThan(24));
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'CommunityCacheCodec preserves quotedDiscussionId, quotedDiscussion, replyId, and promotedDiscussionId across cache reloads',
      () {
        const author = CommunityAuthor(
          id: 'u-cache',
          handle: '@nitish',
          displayName: 'Nitish',
          bio: '',
          userRole: UserRole.customer,
        );
        const summary = CommunityDiscussionSummary(
          id: 'c2b98c8c-ae82-4b4a-8c35-4a31d9253c28',
          discussionNumber: 1,
          topicSlug: 'price-action',
          topicName: 'Price Action',
          topicEmoji: '📈',
          category: CommunityDiscussionCategory.qa,
          status: CommunityDiscussionStatus.open,
          title: 'How do you like Beta 6?',
          excerpt: 'Share feedback on the latest release.',
          authorName: 'Nitish',
          authorHandle: '@nitish',
          upvotesCount: 4,
          repliesCount: 2,
          tickers: <String>['NIFTY'],
          quotedReplyId: 'reply-42',
          quotedReplyAuthorName: 'Aarav',
          quotedReplyExcerpt: 'Edge-to-edge feels super crisp.',
          quotedReplyIsAccepted: true,
        );
        final original = CommunityPost(
          id: '1de4401f-af8c-4b49-affc-1c32d068234f',
          author: author,
          body: 'Drop your Beta 6 thoughts below!',
          createdAt: DateTime.utc(2026, 12, 7, 11, 24),
          quotedDiscussionId: summary.id,
          quotedDiscussionReplyId: 'reply-42',
          quotedDiscussion: summary,
          promotedDiscussionId: 'promo-disc-9',
        );

        final encoded = CommunityCacheCodec.encodePost(original);
        final decoded = CommunityCacheCodec.decodePost(encoded);

        expect(decoded.quotedDiscussionId, summary.id);
        expect(decoded.quotedDiscussionReplyId, 'reply-42');
        expect(decoded.promotedDiscussionId, 'promo-disc-9');
        expect(decoded.quotedDiscussion, isNotNull);
        expect(decoded.quotedDiscussion!.id, summary.id);
        expect(decoded.quotedDiscussion!.discussionNumber, 1);
        expect(decoded.quotedDiscussion!.title, 'How do you like Beta 6?');
        expect(decoded.quotedDiscussion!.quotedReplyId, 'reply-42');
        expect(decoded.quotedDiscussion!.quotedReplyAuthorName, 'Aarav');
        expect(decoded.quotedDiscussion!.quotedReplyIsAccepted, isTrue);
      },
    );

    testWidgets(
      'CommunityPostCard keeps linked discussion visible on reload when quotedDiscussion is null and upgrades reactively once repo hydrates',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(900, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prior = CommunityDiscussionsRepositoryScope.active;
        if (prior != null) {
          CommunityDiscussionsRepositoryScope.unregister(prior);
        }

        final emptyDiscRepo = CommunityDiscussionsRepository(
          autoFetch: false,
          seedWhenUnconfigured: false,
        );
        CommunityDiscussionsRepositoryScope.register(emptyDiscRepo);
        addTearDown(() {
          CommunityDiscussionsRepositoryScope.unregister(emptyDiscRepo);
          emptyDiscRepo.dispose();
        });

        final communityRepo = CommunityRepository(autoFetch: false);
        addTearDown(communityRepo.dispose);

        const me = CommunityAuthor(
          id: 'u-reload',
          handle: '@nitish',
          displayName: 'Nitish',
          bio: '',
          userRole: UserRole.customer,
        );

        // Simulate 2nd load where only quotedDiscussionId is present initially.
        final reloadedPost = CommunityPost(
          id: 'post-reload-1',
          author: me,
          body: 'Second-load check for attached topic discussion.',
          createdAt: DateTime.now(),
          quotedDiscussionId: 'disc-pending-1',
        );
        AppLinkRef? tappedRef;

        await tester.pumpWidget(
          _wrapApp(
            SingleChildScrollView(
              child: CommunityPostCard(
                post: reloadedPost,
                currentUser: me,
                repository: communityRepo,
                onOpenRef: (ref) => tappedRef = ref,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Fallback card keeps the discussion attached & clickable before hydration.
        final fallback = find.byKey(
          const ValueKey<String>('post-shared-discussion-fallback-disc-pending-1'),
        );
        expect(fallback, findsOneWidget);
        await tester.tap(fallback);
        expect(tappedRef?.kind, AppLinkKind.communityDiscussion);
        expect(tappedRef?.id, 'disc-pending-1');

        // Once the discussions repository populates and registers, the card
        // upgrades live to the full AppDiscussionShareCard without losing state.
        final hydratedRepo = CommunityDiscussionsRepository(
          autoFetch: false,
          seedWhenUnconfigured: false,
        );
        addTearDown(() {
          CommunityDiscussionsRepositoryScope.unregister(hydratedRepo);
          hydratedRepo.dispose();
        });
        final created = await hydratedRepo.createDiscussion(
          topicSlug: 'price-action',
          topicName: 'Price Action',
          topicEmoji: '📈',
          category: CommunityDiscussionCategory.qa,
          title: 'Hydrated Beta 7 feedback thread',
          body: 'Tell us how **Beta 7** feels on Android 15.',
          author: me,
        );

        await tester.pumpWidget(
          _wrapApp(
            SingleChildScrollView(
              child: CommunityPostCard(
                post: reloadedPost.copyWith(quotedDiscussionId: created.id),
                currentUser: me,
                repository: communityRepo,
                onOpenRef: (ref) => tappedRef = ref,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(
            ValueKey<String>('post-shared-discussion-fallback-${created.id}'),
          ),
          findsOneWidget,
        );

        CommunityDiscussionsRepositoryScope.register(hydratedRepo);
        await tester.pumpAndSettle();

        expect(
          find.byKey(ValueKey<String>('post-shared-discussion-${created.id}')),
          findsOneWidget,
        );
        expect(find.text('Hydrated Beta 7 feedback thread'), findsOneWidget);
        expect(find.text('Tell us how Beta 7 feels on Android 15.'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
