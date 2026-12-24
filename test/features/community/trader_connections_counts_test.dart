import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/presentation/views/trader_connections_page.dart';

class _PagedConnectionsRepository extends CommunityRepository {
  _PagedConnectionsRepository() : super(autoFetch: false);

  final requests = <({String kind, int offset})>[];

  @override
  Future<ProfileConnectionsResult> fetchProfileConnections({
    required String profileUserId,
    required String kind,
    int limit = 60,
    int offset = 0,
  }) async {
    requests.add((kind: kind, offset: offset));
    return ProfileConnectionsResult(
      allowed: true,
      viewerFollowsTarget: true,
      targetFollowsViewer: true,
      traders: List.generate(offset == 0 ? limit : 2, (index) {
        final id = '$kind-${offset + index}';
        return CommunityAuthor(
          id: id,
          handle: id,
          displayName: id,
          userRole: UserRole.customer,
        );
      }),
    );
  }
}

void main() {
  testWidgets('connection tabs retain profile totals and load more results', (
    tester,
  ) async {
    final repo = _PagedConnectionsRepository();
    addTearDown(repo.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: TraderConnectionsPage(
          profileUserId: 'target',
          displayName: 'Trader',
          handle: 'trader',
          repository: repo,
          followersCount: 62,
          followingCount: 90,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Followers (62)'), findsOneWidget);
    expect(find.text('Following (90)'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Load more'),
      600,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(repo.requests, contains((kind: 'followers', offset: 60)));
    expect(find.text('Followers (62)'), findsOneWidget);
    await tester.tap(find.text('Following (90)'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Load more'),
      600,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(repo.requests, contains((kind: 'following', offset: 60)));
    expect(find.text('Following (90)'), findsOneWidget);
  });
}
