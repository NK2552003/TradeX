import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart' hide CommunityPostCard;
import 'package:alphajournal/core/linking/link_graph.dart';
import 'package:alphajournal/core/navigation/share_links.dart';
import 'package:alphajournal/core/notifications/notification_router.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/data/community_discussions_repository.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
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
        expect(find.text('TOPIC DISCUSSION #101'), findsOneWidget);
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
}
