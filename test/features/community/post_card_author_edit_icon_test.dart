import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart' hide CommunityPostCard;
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/views/community_post_detail_view.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_widgets.dart';

CommunityAuthor _author({
  required String id,
  required String handle,
  required String name,
}) {
  return CommunityAuthor(
    id: id,
    handle: handle,
    displayName: name,
    userRole: UserRole.customer,
    verified: false,
    tier: AppTier.free,
    followers: 10,
    following: 5,
  );
}

CommunityPost _post({
  required CommunityAuthor author,
  String? repostedBy,
}) {
  return CommunityPost(
    id: 'post-edit-icon-1',
    author: author,
    repostedBy: repostedBy,
    body: 'Clean breakout above weekly VWAP with tight risk.',
    createdAt: DateTime.now().subtract(const Duration(minutes: 15)),
    tickers: const <String>['NVDA'],
  );
}

Widget _wrap(Widget child, {Size size = const Size(1280, 900)}) {
  return UiThemeScope(
    theme: UiTheme.dark(),
    child: MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
}

void main() {
  group('Post card author edit icon', () {
    testWidgets(
      'shows icon-only edit button right beside AI icon for original author (header & compact modes)',
      (WidgetTester tester) async {
        final author = _author(
          id: 'usr-author-1',
          handle: '@originaltrader',
          name: 'Original Trader',
        );
        final post = _post(author: author);

        for (final showHeader in <bool>[true, false]) {
          for (final size in const <Size>[Size(1280, 900), Size(390, 844)]) {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);

            await tester.pumpWidget(
              _wrap(
                CommunityPostCard(
                  post: post,
                  currentUser: author,
                  showAuthorHeader: showHeader,
                ),
                size: size,
              ),
            );
            await tester.pump();

            final editBtn = find.byKey(
              const ValueKey<String>('community-post-edit-button'),
            );
            final aiIcon = find.byIcon(Icons.auto_awesome_outlined);

            expect(editBtn, findsOneWidget);
            expect(tester.widget(editBtn), isA<UiIconButton>());
            expect(
              find.descendant(
                of: editBtn,
                matching: find.byIcon(Icons.edit_outlined),
              ),
              findsOneWidget,
            );
            expect(find.byTooltip('Edit post'), findsOneWidget);
            expect(find.text('Edit'), findsNothing);
            expect(find.text('Edit Post'), findsNothing);
            expect(aiIcon, findsOneWidget);

            final editRect = tester.getRect(editBtn);
            final aiRect = tester.getRect(aiIcon);
            expect(
              editRect.center.dx,
              lessThan(aiRect.center.dx),
              reason: 'Edit icon should appear directly beside the AI icon.',
            );
            expect(
              (editRect.center.dy - aiRect.center.dy).abs(),
              lessThanOrEqualTo(4.0),
              reason: 'Edit icon should align vertically with the AI icon.',
            );
            expect(
              aiRect.left - editRect.right,
              lessThanOrEqualTo(24.0),
              reason:
                  'Edit icon should sit right next to the AI icon without other buttons between them.',
            );
          }
        }
      },
    );

    testWidgets(
      'hides edit icon for non-authors, reposters, and empty-handle guests',
      (WidgetTester tester) async {
        final originalAuthor = _author(
          id: 'usr-orig-1',
          handle: '@origauthor',
          name: 'Original Author',
        );
        final reposter = _author(
          id: 'usr-reposter-2',
          handle: '@reposter',
          name: 'Reposter',
        );
        final repostedPost = _post(
          author: originalAuthor,
          repostedBy: reposter.displayName,
        );

        await tester.pumpWidget(
          _wrap(
            CommunityPostCard(
              post: repostedPost,
              currentUser: reposter,
            ),
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey<String>('community-post-edit-button')),
          findsNothing,
        );
        expect(find.byIcon(Icons.edit_outlined), findsNothing);
        expect(find.byIcon(Icons.auto_awesome_outlined), findsOneWidget);

        // Guard against empty-handle false matches
        final anonymousAuthor = _author(
          id: 'usr-other-3',
          handle: '',
          name: 'Other Trader',
        );
        final guestUser = _author(
          id: 'usr_current_trader',
          handle: '',
          name: '',
        );
        await tester.pumpWidget(
          _wrap(
            CommunityPostCard(
              post: _post(author: anonymousAuthor),
              currentUser: guestUser,
            ),
          ),
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey<String>('community-post-edit-button')),
          findsNothing,
        );
        expect(find.byIcon(Icons.edit_outlined), findsNothing);
      },
    );

    testWidgets(
      'CommunityPostDetailView uses icon-only edit button beside AI icon on mobile and desktop',
      (WidgetTester tester) async {
        final repo = CommunityRepository();
        addTearDown(repo.dispose);
        final author = _author(
          id: 'usr-detail-author',
          handle: '@detailauthor',
          name: 'Detail Author',
        );
        final post = _post(author: author);

        for (final size in const <Size>[Size(1280, 900), Size(390, 844)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            UiThemeScope(
              theme: UiTheme.dark(),
              child: MaterialApp(
                home: MediaQuery(
                  data: MediaQueryData(size: size),
                  child: CommunityPostDetailView(
                    post: post,
                    repository: repo,
                    currentUser: author,
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          final detailEdit = find.byKey(
            const ValueKey<String>('community-post-detail-edit-button'),
          );
          final aiHeaderIcon = find.byIcon(Icons.auto_awesome_rounded);

          expect(detailEdit, findsOneWidget);
          expect(tester.widget(detailEdit), isA<UiIconButton>());
          expect(find.text('Edit'), findsNothing);
          expect(find.text('Edit Post'), findsNothing);
          expect(aiHeaderIcon, findsOneWidget);

          final editRect = tester.getRect(detailEdit);
          final aiRect = tester.getRect(aiHeaderIcon);
          expect(editRect.center.dx, lessThan(aiRect.center.dx));
          expect((editRect.center.dy - aiRect.center.dy).abs(), lessThan(4.0));
        }
      },
    );
  });
}
