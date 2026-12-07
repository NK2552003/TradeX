import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/linking/discussion_embed_registry.dart';
import 'package:alphajournal/core/linking/link_graph.dart';
import 'package:alphajournal/core/markdown_kit/markdown_kit.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/data/community_discussions_repository.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/views/community_discussion_detail_view.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_composer_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrapApp(Widget child) {
  return MaterialApp(
    themeMode: ThemeMode.dark,
    darkTheme: ThemeData.dark(useMaterial3: true),
    theme: ThemeData.light(useMaterial3: true),
    home: Builder(
      builder: (BuildContext context) {
        final Size viewSize =
            View.of(context).physicalSize / View.of(context).devicePixelRatio;
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(size: viewSize),
          child: Scaffold(body: SafeArea(child: child)),
        );
      },
    ),
  );
}

AppDiscussionLinkSummary _sampleSummary({
  String id = 'disc_nvda_42',
  int number = 42,
  String title = 'NVDA base breakout — accumulation or bull trap?',
  String statusLabel = 'Open',
  UiIntent statusIntent = UiIntent.info,
  bool isAnswered = false,
  bool isPinned = true,
}) {
  return AppDiscussionLinkSummary(
    id: id,
    discussionNumber: number,
    title: title,
    excerpt: 'Weekly accumulation base holding above 20-EMA with rising volume.',
    topicSlug: 'price-action',
    topicName: 'Price Action',
    topicEmoji: '📈',
    categoryLabel: 'Thesis',
    categoryEmoji: '📊',
    categoryIntent: UiIntent.info,
    statusLabel: statusLabel,
    statusIntent: statusIntent,
    authorName: 'Aarav Mehta',
    authorHandle: 'aarav',
    upvotesCount: 34,
    repliesCount: 12,
    viewsCount: 280,
    isPinned: isPinned,
    isAnswered: isAnswered,
    tickers: const <String>['NVDA', 'SMH'],
    bullVotes: 34,
    neutralVotes: 6,
    bearVotes: 10,
    setupTicker: 'NVDA',
    setupSide: 'LONG',
    setupEntry: 138.50,
    setupStopLoss: 131.20,
    setupTarget: 156.00,
    setupTimeframe: '1D',
    pollQuestion: 'Where does NVDA close this week?',
    pollTotalVotes: 42,
    acceptedReplyAuthor: isAnswered ? 'Priya Rao' : null,
    acceptedReplyExcerpt: isAnswered
        ? 'Volume expansion above 140 confirms institutional demand.'
        : null,
    updatedAt: DateTime(2026, 12, 7, 9, 0),
  );
}

void main() {
  tearDown(AppDiscussionEmbedRegistry.clear);

  group('AppLinkGraph universal discussion linking', () {
    test(
      'indexes standalone links, HTTPS URLs, and fenced discussion blocks into bundles & backlinks',
      () {
        final AppDiscussionLinkSummary d1 = _sampleSummary(
          id: 'disc_nvda_42',
          number: 42,
        );
        final AppDiscussionLinkSummary d2 = _sampleSummary(
          id: 'disc_nifty_88',
          number: 88,
          title: 'Weekly NIFTY strangle gamma hedge',
          statusLabel: 'Answered',
          statusIntent: UiIntent.success,
          isAnswered: true,
        );
        final AppDiscussionLinkSummary d3 = _sampleSummary(
          id: 'disc_fed_99',
          number: 99,
          title: 'RBI & Fed liquidity outlook',
        );

        final DateTime now = DateTime(2026, 12, 7);
        final AppNote note = AppNote(
          id: 'note-1',
          title: 'Pre-market Semis Plan',
          content:
              '${AppDeepLink.discussionEmbedMarkdown(id: d1.id, title: d1.title, discussionNumber: d1.discussionNumber)}'
              'Also check https://community.alphajournal.in/community/discussion/${d2.id}\n\n'
              '```discussion\n{"id": "${d3.id}", "title": "${d3.title}"}\n```',
          createdAt: now,
          updatedAt: now,
        );

        final AppLinkGraph graph = AppLinkGraph(
          notes: <AppNote>[note],
          discussions: <AppDiscussionLinkSummary>[d1, d2, d3],
        );

        // Picker options list and filter discussions with live status metadata.
        final List<AppLinkRef> allOpts = graph.options(
          AppLinkKind.communityDiscussion,
        );
        expect(allOpts.length, 3);
        expect(
          graph
              .options(AppLinkKind.communityDiscussion, query: 'NVDA')
              .map((r) => r.id),
          contains('disc_nvda_42'),
        );
        final AppLinkRef resolved = graph.refFor(
          AppLinkKind.communityDiscussion,
          'disc_nifty_88',
        );
        expect(resolved.title, '#88 Weekly NIFTY strangle gamma hedge');
        expect(resolved.subtitle, contains('Answered'));
        expect(resolved.meta, contains('▲ 34'));

        // Outgoing links from the note include all 3 cited discussions.
        final AppLinkBundle noteBundle = graph.bundleForNote(note);
        expect(
          noteBundle.discussions.map((r) => r.id),
          containsAll(<String>['disc_nvda_42', 'disc_nifty_88', 'disc_fed_99']),
        );

        // Two-way automatic backlinks: discussion knows which notes cite it.
        final AppLinkBundle discBacklinks = graph.bundleFor(
          AppLinkKind.communityDiscussion,
          'disc_nvda_42',
        );
        expect(discBacklinks.notes.map((r) => r.id), contains('note-1'));

        // Ticker bundle includes discussions tagged with $NVDA.
        final AppLinkBundle nvdaBundle = graph.bundleForTicker('NVDA');
        expect(
          nvdaBundle.discussions.map((r) => r.id),
          contains('disc_nvda_42'),
        );
      },
    );
  });

  group('RichMarkdownPreview live discussion embed cards', () {
    testWidgets(
      'renders live status, R:R setup, consensus, poll, live updates, and click-to-open on desktop and 320px mobile',
      (WidgetTester tester) async {
        AppDiscussionLinkSummary current = _sampleSummary(
          statusLabel: 'Open',
          statusIntent: UiIntent.info,
          isAnswered: false,
        );

        AppDiscussionEmbedRegistry.register(
          lookup: (String id) => id == current.id ? current : null,
          fetch: (String id) async => id == current.id ? current : null,
        );

        AppLinkRef? opened;
        final String markdown =
            '## Trade Review\n\n'
            '${AppDeepLink.discussionEmbedMarkdown(id: current.id, title: current.title, discussionNumber: current.discussionNumber)}'
            '```discussion\n{"id": "disc_offline_7", "title": "Offline cached thread", "status": "Locked"}\n```';

        for (final Size viewport in const <Size>[
          Size(1280, 800),
          Size(320, 844),
        ]) {
          tester.view.physicalSize = viewport;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            _wrapApp(
              SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: RichMarkdownPreview(
                  data: markdown,
                  onOpenRef: (AppLinkRef ref) => opened = ref,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Live preview card displays status, pinned badge, R:R setup, consensus, poll.
          expect(
            find.byKey(const ValueKey<String>('discussion-embed-disc_nvda_42')),
            findsOneWidget,
          );
          expect(find.text('Open'), findsOneWidget);
          expect(find.text('Pinned'), findsOneWidget);
          expect(find.textContaining('R:R 1 : 2.40'), findsOneWidget);
          expect(find.text('68% Bull'), findsOneWidget);
          expect(find.text('20% Bear'), findsOneWidget);
          expect(find.textContaining('Poll: Where does NVDA close'), findsOneWidget);

          // Offline fallback fenced discussion block also renders cleanly.
          expect(find.text('Offline cached thread'), findsOneWidget);
          expect(find.text('Locked'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }

        // Live status update propagates automatically into the mounted preview card.
        current = _sampleSummary(
          statusLabel: 'Answered',
          statusIntent: UiIntent.success,
          isAnswered: true,
        );
        AppDiscussionEmbedRegistry.notifyChanged();
        await tester.pumpAndSettle();

        expect(find.text('Answered'), findsOneWidget);
        expect(find.textContaining('Accepted Answer · Priya Rao'), findsOneWidget);

        // Tapping the embedded card opens the discussion.
        await tester.tap(
          find.byKey(const ValueKey<String>('discussion-embed-disc_nvda_42')),
        );
        await tester.pumpAndSettle();
        expect(opened, isNotNull);
        expect(opened!.kind, AppLinkKind.communityDiscussion);
        expect(opened!.id, 'disc_nvda_42');
      },
    );
  });

  group('Linked Panel, Post Composer Picker & Discussion Detail Cite Menu', () {
    testWidgets(
      'AppLinkedRecordsPanel displays Topic Discussions section and handles add/open',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(420, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        bool addCalled = false;
        AppLinkRef? opened;
        final AppLinkGraph graph = AppLinkGraph(
          discussions: <AppDiscussionLinkSummary>[_sampleSummary()],
        );
        final AppLinkBundle bundle = AppLinkBundle(
          discussions: <AppLinkRef>[
            graph.refFor(AppLinkKind.communityDiscussion, 'disc_nvda_42'),
          ],
        );

        await tester.pumpWidget(
          _wrapApp(
            SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: AppLinkedRecordsPanel(
                bundle: bundle,
                onOpen: (r) => opened = r,
                onAddDiscussion: () => addCalled = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('TOPIC DISCUSSIONS'), findsOneWidget);
        expect(
          find.text('#42 NVDA base breakout — accumulation or bull trap?'),
          findsOneWidget,
        );
        await tester.tap(
          find.text('#42 NVDA base breakout — accumulation or bull trap?'),
        );
        await tester.pumpAndSettle();
        expect(opened?.kind, AppLinkKind.communityDiscussion);
        expect(opened?.id, 'disc_nvda_42');

        await tester.tap(find.byTooltip('Link topic discussion'));
        await tester.pumpAndSettle();
        expect(addCalled, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CommunityComposerCard can browse & attach a Community Discussion directly into a post',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final CommunityRepository communityRepo = CommunityRepository(
          autoFetch: false,
        );
        final CommunityDiscussionsRepository discRepo =
            CommunityDiscussionsRepository(autoFetch: false);
        CommunityDiscussionsRepositoryScope.register(discRepo);
        addTearDown(() {
          CommunityDiscussionsRepositoryScope.unregister(discRepo);
          discRepo.dispose();
          communityRepo.dispose();
        });

        await tester.pumpWidget(
          _wrapApp(
            SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: CommunityComposerCard(
                repository: communityRepo,
                author: const CommunityAuthor(
                  id: 'u-1',
                  handle: 'nitish',
                  displayName: 'Nitish',
                  userRole: UserRole.customer,
                ),
                onPostCreated: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap the Discussion pill in the composer toolbar -> opens picker
        final Finder pill = find.byKey(
          const ValueKey<String>('composer-link-discussion-pill'),
        );
        await tester.ensureVisible(pill);
        await tester.tap(pill);
        await tester.pumpAndSettle();

        expect(find.text('Attach Community Discussion'), findsOneWidget);
        final String firstId = discRepo.allDiscussions.first.id;
        final Finder firstItem = find.byKey(
          ValueKey<String>('discussion-picker-item-$firstId'),
        );
        expect(firstItem, findsOneWidget);
        await tester.tap(firstItem);
        await tester.pumpAndSettle();

        // Composer now shows the live AppDiscussionShareCard preview!
        expect(
          find.byKey(ValueKey<String>('composer-shared-discussion-$firstId')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Discussion Detail shows Cite / Add to… menu with all workspace options',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final CommunityRepository communityRepo = CommunityRepository(
          autoFetch: false,
        );
        final CommunityDiscussionsRepository discRepo =
            CommunityDiscussionsRepository(autoFetch: false);
        CommunityDiscussionsRepositoryScope.register(discRepo);
        addTearDown(() {
          CommunityDiscussionsRepositoryScope.unregister(discRepo);
          discRepo.dispose();
          communityRepo.dispose();
        });

        await tester.pumpWidget(
          _wrapApp(
            CommunityDiscussionDetailView(
              discussionId: discRepo.allDiscussions.first.id,
              discussionsRepo: discRepo,
              communityRepo: communityRepo,
              currentUser: const CommunityAuthor(
                id: 'u-1',
                handle: 'nitish',
                displayName: 'Nitish',
                userRole: UserRole.customer,
              ),
              onShareToFeed: (_) {},
              onOpenRef: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Finder citeBtn = find.byKey(
          const ValueKey<String>('detail-cite-everywhere-button'),
        );
        await tester.ensureVisible(citeBtn);
        await tester.tap(citeBtn);
        await tester.pumpAndSettle();

        expect(find.text('Add to Note, Journal, or Strategy'), findsOneWidget);
        expect(find.text('Save as New Research Note'), findsOneWidget);
        expect(find.text('Copy Live Preview Link'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
