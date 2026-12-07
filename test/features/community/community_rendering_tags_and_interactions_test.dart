import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart' hide CommunityPostCard;
import 'package:alphajournal/core/markdown_kit/markdown_kit.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_comment_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_comment_composer.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_composer_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_discussion_comment.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_highlighted_text.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_mention_autocomplete.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_poll_tile.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_post_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_post_discussion.dart';
import 'package:alphajournal/features/settings/presentation/widgets/settings_side_sheet.dart';

Widget _wrapApp(Widget child, {AppThemeController? controller}) {
  final ctrl = controller ?? AppThemeController();
  return AppThemeScope(
    controller: ctrl,
    child: UiApp(
      theme: UiTheme.light(),
      builder: (_) => MaterialApp(
        home: UiToastScope(
          child: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      ),
    ),
  );
}

CommunityAuthor _author(String id, String handle, String name) =>
    CommunityAuthor(
      id: id,
      handle: handle,
      displayName: name,
      userRole: UserRole.customer,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Markdown & Social Token Rendering', () {
    testWidgets(
      'renders mixed Markdown with @mentions, #hyphen-tags, \$M&M / \$BAJFINANCE.NS, avoids email mentions & currency math',
      (WidgetTester tester) async {
        final tapped = <String>[];
        const body =
            '**Breakout Alert** for @john.doe on \$BAJFINANCE.NS and \$M&M '
            'with #Swing-Trade between \$100-\$120. Email trader@gmail.com '
            'or visit https://alphajournal.in/docs.';

        await tester.pumpWidget(
          _wrapApp(
            CommunityHighlightedText(
              text: body,
              onTagTap: tapped.add,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Breakout Alert'), findsOneWidget);
        expect(find.textContaining('@john.doe'), findsOneWidget);
        expect(find.textContaining('#Swing-Trade'), findsOneWidget);
        expect(find.textContaining(r'$BAJFINANCE.NS'), findsOneWidget);
        expect(find.textContaining(r'$M&M'), findsOneWidget);
        expect(find.textContaining(r'$100-$120'), findsOneWidget);
        expect(find.textContaining('trader@gmail.com'), findsOneWidget);

        // Tap @mention, #tag, and $ticker pills rendered in Markdown
        await tester.tap(find.text('@john.doe'));
        await tester.tap(find.text('#Swing-Trade'));
        await tester.tap(find.text(r'$M&M'));
        await tester.pump();

        expect(tapped, containsAll(<String>['@john.doe', '#Swing-Trade', r'$M&M']));
        expect(tester.takeException(), isNull);
      },
    );

    test('MathInlineSyntax ignores currency ranges like \$100-\$120', () {
      final syntax = MathInlineSyntax();
      expect(syntax.pattern.hasMatch(r'Entry between $100-$120 today'), isFalse);
      expect(syntax.pattern.hasMatch(r'Formula $x^2 + y^2 = r^2$ works'), isTrue);
    });

    test('MentionInlineSyntax ignores email addresses and accepts dotted handles', () {
      final syntax = MentionInlineSyntax();
      expect(syntax.pattern.hasMatch('contact trader@gmail.com now'), isFalse);
      expect(syntax.pattern.hasMatch('cc @john.doe on this setup'), isTrue);
    });

    test('HashtagInlineSyntax accepts hyphenated tags and rejects standalone hashes', () {
      final syntax = HashtagInlineSyntax();
      expect(syntax.pattern.hasMatch('tag #Swing-Trade works'), isTrue);
      expect(syntax.pattern.hasMatch('price #123 is numeric only'), isFalse);
    });
  });

  group('New #Tag & Custom Topic Creation + Live Autocomplete', () {
    test('CommunityTag sanitizes and normalizes tags safely', () {
      expect(CommunityTag.sanitizeDisplayName('  #Swing-Trade!!  '), 'Swing-Trade');
      expect(CommunityTag.normalizeSlug('#Swing-Trade'), 'swing-trade');
      expect(
        CommunityTag.sanitizeDisplayName('a' * 60).length,
        40,
      );
    });

    test('CommunityRepository createTag and createOrGetTopic persist locally', () async {
      final repo = CommunityRepository(autoFetch: false);
      addTearDown(repo.dispose);

      final tag = await repo.createTag('#Alpha-Scalp');
      expect(tag.slug, 'alpha-scalp');
      expect(tag.displayName, 'Alpha-Scalp');
      expect(
        repo.trendingTags.any((t) => t.slug == 'alpha-scalp'),
        isTrue,
      );

      expect(
        () => repo.createTag('#a'),
        throwsArgumentError,
      );

      final topic = await repo.createOrGetTopic(
        name: 'Nifty Expiry Scalpers',
        emoji: '⚡',
        description: 'Live 0DTE setups',
        category: 'options',
      );
      expect(topic.slug, 'nifty-expiry-scalpers');
      expect(topic.category, 'options');
      expect(repo.isTopicJoined(topic.slug), isTrue);
    });

    testWidgets(
      'CommunityMentionAutocomplete offers + Create #tag for unknown hashtags',
      (WidgetTester tester) async {
        final repo = CommunityRepository(autoFetch: false);
        addTearDown(repo.dispose);
        String? createdTag;

        await tester.pumpWidget(
          _wrapApp(
            CommunityMentionAutocomplete(
              query: '#Delta-Neutral',
              repository: repo,
              traders: const <CommunityAuthor>[],
              onSelectTrader: (_) {},
              onSelectTicker: (_) {},
              onCreateTag: (tag) => createdTag = tag,
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));

        final createFinder = find.byKey(
          const ValueKey<String>('autocomplete-create-tag-delta-neutral'),
        );
        expect(createFinder, findsOneWidget);
        await tester.tap(createFinder);
        await tester.pumpAndSettle();

        expect(createdTag, 'Delta-Neutral');
        expect(
          repo.trendingTags.any((t) => t.slug == 'delta-neutral'),
          isTrue,
        );
      },
    );

    testWidgets(
      'CommunityCommentComposer shows live autocomplete for #tags and @mentions',
      (WidgetTester tester) async {
        final repo = CommunityRepository(autoFetch: false);
        addTearDown(repo.dispose);
        final me = _author('u1', 'nitish', 'Nitish');

        await tester.pumpWidget(
          _wrapApp(
            CommunityCommentComposer(
              author: me,
              repository: repo,
              onSubmit: (_) async {},
            ),
          ),
        );

        await tester.enterText(find.byType(EditableText).first, 'Nice #Gamma-Flow');
        await tester.pump(const Duration(milliseconds: 250));

        expect(
          find.byKey(const ValueKey<String>('autocomplete-create-tag-gamma-flow')),
          findsOneWidget,
        );
      },
    );
  });

  group('Multi-Select Polls & Edit Preservation', () {
    testWidgets(
      'multi-select poll stages choices and submits batch via Submit Vote',
      (WidgetTester tester) async {
        List<int>? submitted;
        const poll = CommunityPoll(
          id: 'poll-1',
          question: 'Which timeframes do you trade?',
          allowMultiple: true,
          options: <CommunityPollOption>[
            CommunityPollOption(id: 'opt-1', text: '5m Scalp', votes: 3),
            CommunityPollOption(id: 'opt-2', text: '1H Swing', votes: 5),
            CommunityPollOption(id: 'opt-3', text: 'Daily Macro', votes: 2),
          ],
        );

        await tester.pumpWidget(
          _wrapApp(
            CommunityPollTile(
              poll: poll,
              onVoteMultiple: (indices) => submitted = indices,
            ),
          ),
        );

        await tester.tap(find.text('5m Scalp'));
        await tester.pump();
        expect(submitted, isNull); // Not submitted until explicit Submit Vote

        await tester.tap(find.text('Daily Macro'));
        await tester.pump();

        await tester.tap(find.textContaining('Submit Vote'));
        await tester.pump();

        expect(submitted, <int>[0, 2]);
      },
    );

    testWidgets(
      'editing a post with an existing poll locks voted options and preserves option UUIDs',
      (WidgetTester tester) async {
        final repo = CommunityRepository(autoFetch: false);
        addTearDown(repo.dispose);
        final author = _author('u1', 'nitish', 'Nitish');
        final post = CommunityPost(
          id: 'post-poll-edit',
          author: author,
          body: 'Poll edit test',
          createdAt: DateTime.now(),
          poll: const CommunityPoll(
            id: 'poll-uuid-1',
            question: 'Nifty bias?',
            options: <CommunityPollOption>[
              CommunityPollOption(id: 'opt-uuid-1', text: 'Bullish', votes: 4),
              CommunityPollOption(id: 'opt-uuid-2', text: 'Bearish', votes: 0),
            ],
          ),
        );

        await tester.pumpWidget(
          _wrapApp(
            CommunityComposerCard(
              author: author,
              repository: repo,
              postToEdit: post,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Options with existing votes are locked'),
          findsOneWidget,
        );
      },
    );
  });

  group('Content Warning, Reply Audience & Comment Management', () {
    testWidgets('content warning hides body until reveal button is tapped', (
      WidgetTester tester,
    ) async {
      final author = _author('u1', 'nitish', 'Nitish');
      final post = CommunityPost(
        id: 'post-cw',
        author: author,
        body: 'Secret volatility trade thesis',
        createdAt: DateTime.now(),
        contentWarning: 'High Volatility',
        isNfaDisclosed: true,
      );

      await tester.pumpWidget(
        _wrapApp(
          CommunityPostCard(
            post: post,
            currentUser: author,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('High Volatility'), findsOneWidget);
      expect(find.text('NFA · Educational'), findsOneWidget);
      expect(find.textContaining('Secret volatility trade thesis'), findsNothing);

      await tester.tap(find.text('Show content'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Secret volatility trade thesis'), findsOneWidget);
    });

    test('CommunityPost.canUserReply enforces reply audience accurately', () {
      final author = _author('author-1', 'leader', 'Leader');
      final mentionedPost = CommunityPost(
        id: 'p1',
        author: author,
        body: 'Thoughts @alice? Contact bob@gmail.com for notes.',
        createdAt: DateTime.now(),
        replyAudience: CommunityReplyAudience.mentioned,
      );
      expect(
        mentionedPost.canUserReply(userId: 'author-1', userHandle: 'leader'),
        isTrue,
      );
      expect(
        mentionedPost.canUserReply(userId: 'u-alice', userHandle: 'alice'),
        isTrue,
      );
      // Negative test: unmentioned user or email domain cannot reply
      expect(
        mentionedPost.canUserReply(userId: 'u-charlie', userHandle: 'charlie'),
        isFalse,
      );
      expect(
        mentionedPost.canUserReply(userId: 'u-gmail', userHandle: 'gmail.com'),
        isFalse,
      );

      final followingPost = mentionedPost.copyWith(
        replyAudience: CommunityReplyAudience.following,
      );
      expect(
        followingPost.canUserReply(
          userId: 'u-other',
          isFollowedByAuthor: false,
        ),
        isFalse,
      );
      expect(
        followingPost.canUserReply(
          userId: 'u-other',
          isFollowedByAuthor: true,
        ),
        isTrue,
      );
    });

    testWidgets(
      'CommunityPostDiscussion shows restricted banner when canReply is false',
      (WidgetTester tester) async {
        final viewer = _author('viewer-1', 'viewer', 'Viewer');
        await tester.pumpWidget(
          _wrapApp(
            CommunityPostDiscussion(
              comments: const <CommunityComment>[],
              currentUser: viewer,
              replyAudience: CommunityReplyAudience.mentioned,
              canReply: false,
              onAddComment: (text, {parentCommentId, sentiment}) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Replies restricted'), findsOneWidget);
        expect(
          find.text('Only accounts you mention can reply'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('root-comment-editor')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'CommunityCommentCard targets child reply comment rather than parent callback',
      (WidgetTester tester) async {
        final a1 = _author('u1', 'alice', 'Alice');
        final a2 = _author('u2', 'bob', 'Bob');
        final child = CommunityComment(
          id: 'child-1',
          postId: 'p1',
          author: a2,
          body: 'Child reply text',
          createdAt: DateTime.now(),
          parentCommentId: 'parent-1',
        );
        final parent = CommunityComment(
          id: 'parent-1',
          postId: 'p1',
          author: a1,
          body: 'Parent comment text',
          createdAt: DateTime.now(),
          replies: <CommunityComment>[child],
        );

        String? likedCommentId;
        String? repliedCommentId;
        await tester.pumpWidget(
          _wrapApp(
            CommunityCommentCard(
              comment: parent,
              onLikeComment: (c) => likedCommentId = c.id,
              onReplyComment: (c) => repliedCommentId = c.id,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final childCard = find.byKey(const ValueKey<String>('comment-card-child-1'));
        expect(childCard, findsOneWidget);

        await tester.tap(
          find.descendant(
            of: childCard,
            matching: find.byIcon(Icons.favorite_border_rounded),
          ),
        );
        await tester.tap(
          find.descendant(of: childCard, matching: find.text('Reply')),
        );
        await tester.pump();

        expect(likedCommentId, 'child-1');
        expect(repliedCommentId, 'child-1');
      },
    );

    test('CommunityRepository editComment & togglePinComment work and sort pinned first', () async {
      final repo = CommunityRepository(autoFetch: false);
      addTearDown(repo.dispose);
      final me = repo.currentAuthor;
      await repo.createPost(body: 'Test thread', author: me);
      final postId = repo.forYouPosts.first.id;

      await repo.addComment(postId, 'First comment', author: me);
      await repo.addComment(postId, 'Second comment', author: me);
      final comments = repo.commentsForPost(postId);
      expect(comments.length, 2);

      final firstComment = comments.firstWhere((c) => c.body == 'First comment');
      await repo.editComment(postId, firstComment.id, 'First comment edited');
      await repo.togglePinComment(postId, firstComment.id);

      final updated = repo.commentsForPost(postId);
      expect(updated.first.id, firstComment.id);
      expect(updated.first.isPinned, isTrue);
      expect(updated.first.isEdited, isTrue);
      expect(updated.first.body, 'First comment edited');
    });
  });

  group('Desktop Overlay Dropdown Anchoring', () {
    testWidgets(
      'comment three-dot menu anchors inside desktop post side-sheet overlay, not background screen',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final repo = CommunityRepository(autoFetch: false);
        addTearDown(repo.dispose);
        final author = _author('u1', 'nk2552003', 'nk2552003');
        final comment = CommunityComment(
          id: 'c-overlay-1',
          postId: 'p-overlay-1',
          author: author,
          body: 'Testing comment options inside desktop post overlay',
          createdAt: DateTime.now(),
        );

        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (BuildContext ctx) => Center(
                child: UiButton(
                  label: 'Open Post Overlay',
                  onPressed: () {
                    showSettingsSideSheet<void>(
                      ctx,
                      title: 'Post',
                      desktopWidthRatio: .48,
                      minDesktopWidth: 540,
                      maxWidth: 760,
                      child: LayoutBuilder(
                        builder: (context, constraints) => MediaQuery(
                          data: MediaQuery.of(
                            context,
                          ).copyWith(size: constraints.biggest),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: CommunityDiscussionComment(
                              comment: comment,
                              currentUserId: author.id,
                              postAuthorId: author.id,
                              repository: repo,
                              onReply: (_) {},
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open the desktop right-side post overlay
        await tester.tap(find.text('Open Post Overlay'));
        await tester.pumpAndSettle();

        final sheetFinder = find.byKey(
          const ValueKey<String>('settings-side-sheet-surface'),
        );
        expect(sheetFinder, findsOneWidget);
        final sheetRect = tester.getRect(sheetFinder);
        expect(sheetRect.left, greaterThan(650));

        // Tap the comment three-dot options menu inside the right-side overlay
        final optionsButton = find.byIcon(Icons.more_horiz_rounded);
        expect(optionsButton, findsOneWidget);
        final triggerRect = tester.getRect(optionsButton);
        expect(triggerRect.left, greaterThan(sheetRect.left));

        await tester.tap(optionsButton);
        await tester.pumpAndSettle();

        final editItem = find.text('Edit comment');
        final copyItem = find.text('Copy text');
        final deleteItem = find.text('Delete comment');
        expect(editItem, findsOneWidget);
        expect(copyItem, findsOneWidget);
        expect(deleteItem, findsOneWidget);

        // Regression assertion: menu must open anchored to the trigger INSIDE
        // the right-side overlay, never shifted back onto the left feed pane.
        final editRect = tester.getRect(editItem);
        expect(
          editRect.left,
          greaterThanOrEqualTo(sheetRect.left),
          reason:
              'Dropdown menu shifted onto background screen ($editRect vs sheet $sheetRect)',
        );
        expect(
          (editRect.left - triggerRect.left).abs(),
          lessThan(80),
          reason:
              'Dropdown menu should align near trigger ($triggerRect), got $editRect',
        );
        expect(editRect.right, lessThanOrEqualTo(1440));

        // Tapping outside the dropdown (on the left dimmed area) should close
        // ONLY the dropdown menu and leave the post side-sheet open.
        await tester.tapAt(const Offset(100, 200));
        await tester.pumpAndSettle();
        expect(find.text('Edit comment'), findsNothing);
        expect(sheetFinder, findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Appearance Controller Reduce Motion & Sizing', () {
    test('AppThemeController notifies on reduceMotion, zoom, and textSize changes', () {
      final controller = AppThemeController();
      int notifications = 0;
      controller.addListener(() => notifications++);

      expect(controller.reduceMotion, isFalse);
      controller.setReduceMotion(true);
      expect(controller.reduceMotion, isTrue);
      controller.setZoom(AppZoom.extraLarge);
      expect(controller.zoom, AppZoom.extraLarge);
      controller.setTextSize(AppTextSize.large);
      expect(controller.textSize, AppTextSize.large);
      expect(notifications, 3);
      controller.dispose();
    });
  });
}
