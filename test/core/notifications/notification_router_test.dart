import 'package:flutter_test/flutter_test.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/data/app_entitlements.dart';
import 'package:alphajournal/core/navigation/customer_routes.dart';
import 'package:alphajournal/core/notifications/market_calendar_helper.dart';
import 'package:alphajournal/core/notifications/notification_router.dart';
import 'package:alphajournal/core/notifications/notification_target.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/models/community_models.dart';

void main() {
  late DateTime now;
  late bool isAuth;
  late AppTier tier;
  late UserRole role;
  late List<String> events;
  late List<String> markedRead;
  late List<AppEntitlement> upgrades;
  late List<String> denials;
  late int externalRejections;
  late NotificationRouter router;

  NotificationRouterHost buildHost() => NotificationRouterHost(
    isAuthenticated: () => isAuth,
    tier: () => tier,
    role: () => role,
    onNavigateDestination: (d) => events.add('dest:$d'),
    onOpenPost: (id, {commentId}) => events.add('post:$id:${commentId ?? ''}'),
    onOpenDiscussion: (id, {replyId}) =>
        events.add('disc:$id:${replyId ?? ''}'),
    onOpenProfile: ({userId, handle}) =>
        events.add('profile:${userId ?? ''}:${handle ?? ''}'),
    onOpenConversation: (id) => events.add('dm:${id ?? ''}'),
    onOpenLiveRoom: (id) => events.add('live:${id ?? ''}'),
    onOpenTicker: (sym) => events.add('ticker:$sym'),
    onOpenRecord: (kind, id) => events.add('rec:${kind.name}:${id ?? ''}'),
    onOpenReviewSheet: (_) => events.add('sheet:review'),
    onOpenMilestoneSheet: (_) => events.add('sheet:milestone'),
    onOpenSecuritySheet: (_) => events.add('sheet:security'),
    onOpenDigestSheet: (_) => events.add('sheet:digest'),
    onOpenWhatsNewSheet: (_) => events.add('sheet:whats_new'),
    onUpgradeRequired: (e) => upgrades.add(e),
    onAccessDenied: (r) => denials.add(r),
    onMarkRead: (id) async => markedRead.add(id),
    onExternalRejected: () => externalRejections++,
  );

  setUp(() {
    now = DateTime.utc(2026, 6, 15, 10, 0, 0);
    isAuth = true;
    tier = AppTier.premium;
    role = UserRole.customer;
    events = <String>[];
    markedRead = <String>[];
    upgrades = <AppEntitlement>[];
    denials = <String>[];
    externalRejections = 0;
    router = NotificationRouter.instance
      ..resetForTest()
      ..configureForTest(clock: () => now)
      ..attachHost(buildHost());
  });

  tearDown(() {
    router.resetForTest();
  });

  group('NotificationTarget deep-link allowlist & parsing', () {
    test('accepts all 6 approved HTTPS origins and alphajournal:// scheme', () {
      for (final origin in const [
        'https://alphajournal.in/community/post/p1',
        'https://www.alphajournal.in/open/review',
        'https://app.alphajournal.in/open/notification/n-123',
        'https://community.alphajournal.in/@quant_alpha',
        'https://affiliate.alphajournal.in/payouts',
        'https://admin.alphajournal.in/admin_console',
        'alphajournal://open/review',
        '/journal/j-42',
      ]) {
        expect(
          NotificationTarget.parseAllowedUri(origin),
          isNotNull,
          reason: 'Expected allowed URI: $origin',
        );
      }
    });

    test('rejects untrusted external, cleartext, credentialed, and JS URIs', () {
      for (final bad in const [
        'https://evil.example/open/review',
        'https://alphajournal.in.evil.com/post/1',
        'http://app.alphajournal.in/messages/1',
        'https://user:pass@app.alphajournal.in/workspace',
        'javascript:alert(1)',
        'data:text/html,<script>alert(1)</script>',
        '//evil.example/redirect',
      ]) {
        expect(
          NotificationTarget.parseAllowedUri(bad),
          isNull,
          reason: 'Expected rejected URI: $bad',
        );
      }
    });

    test('CustomerRoute.parse supports /open/notification/:id and /open/review', () {
      final webReview = CustomerRoute.parse(
        Uri.parse('https://app.alphajournal.in/open/review'),
      );
      expect(webReview.valid, isTrue);
      expect(webReview.openReviewSheet, isTrue);

      final webNotif = CustomerRoute.parse(
        Uri.parse('https://app.alphajournal.in/open/notification/abc-99'),
      );
      expect(webNotif.valid, isTrue);
      expect(webNotif.notificationId, 'abc-99');

      final nativeReview = CustomerRoute.parse(
        Uri.parse('alphajournal://open/review'),
      );
      expect(nativeReview.valid, isTrue);
      expect(nativeReview.openReviewSheet, isTrue);

      final nativeNotif = CustomerRoute.parse(
        Uri.parse('alphajournal://open/notification/xyz-77'),
      );
      expect(nativeNotif.valid, isTrue);
      expect(nativeNotif.notificationId, 'xyz-77');
    });
  });

  group('NotificationRouter routing & security/entitlement negative guards', () {
    test('routes every core target kind for an eligible paid user', () async {
      final cases = <(Map<String, dynamic>, String)>[
        ({'target_kind': 'post', 'target_id': 'p1', 'comment_id': 'c2'}, 'post:p1:c2'),
        ({'target_kind': 'community_discussion', 'target_id': 'd1', 'reply_id': 'r4'}, 'disc:d1:r4'),
        ({'target_kind': 'profile', 'handle': '@arjun'}, 'profile::arjun'),
        ({'target_kind': 'live_room', 'target_id': 'r7'}, 'live:r7'),
        ({'target_kind': 'conversation', 'target_id': 't9'}, 'dm:t9'),
        ({'target_kind': 'ticker', 'target_id': 'RELIANCE.NS'}, 'ticker:RELIANCE.NS'),
        ({'target_kind': 'market'}, 'dest:market'),
        ({'target_kind': 'journal', 'target_id': 'j1'}, 'rec:journal:j1'),
        ({'target_kind': 'note', 'target_id': 'n1'}, 'rec:note:n1'),
        ({'target_kind': 'strategy', 'target_id': 's1'}, 'rec:strategy:s1'),
        ({'target_kind': 'ai_copilot'}, 'dest:ai_copilot'),
        ({'target_kind': 'billing'}, 'dest:settings_billing'),
        ({'target_kind': 'affiliate'}, 'dest:affiliate_application'),
        ({'target_kind': 'privacy_export'}, 'dest:settings_privacy'),
        ({'target_kind': 'security'}, 'sheet:security'),
        ({'target_kind': 'app_review'}, 'sheet:review'),
        ({'target_kind': 'milestone'}, 'sheet:milestone'),
        ({'target_kind': 'follower_digest'}, 'sheet:digest'),
        ({'target_kind': 'whats_new'}, 'sheet:whats_new'),
        ({'target_kind': 'workspace'}, 'dest:workspace'),
      ];

      for (final (payload, expected) in cases) {
        events.clear();
        now = now.add(const Duration(seconds: 10));
        final outcome = await router.openPayload(payload);
        expect(outcome, NotificationRouteOutcome.routed, reason: '$payload');
        expect(events, [expected]);
      }
    });

    test('NEGATIVE: Free user cannot bypass Messages or Market Intelligence gates', () async {
      tier = AppTier.free;

      final dmOutcome = await router.openPayload({
        'notification_id': 'n-dm',
        'target_kind': 'conversation',
        'target_id': 'thread-secret',
      });
      expect(dmOutcome, NotificationRouteOutcome.blockedEntitlement);
      expect(events, isEmpty);
      expect(upgrades, [AppEntitlement.messages]);
      expect(markedRead, ['n-dm']);

      now = now.add(const Duration(seconds: 10));
      final tickerOutcome = await router.openPayload({
        'notification_id': 'n-mkt',
        'target_kind': 'ticker',
        'target_id': 'INFY.NS',
      });
      expect(tickerOutcome, NotificationRouteOutcome.blockedEntitlement);
      expect(events, isEmpty);
      expect(upgrades, [AppEntitlement.messages, AppEntitlement.marketIntelligence]);
    });

    test('NEGATIVE: non-admin customer/affiliate cannot open admin notifications', () async {
      role = UserRole.customer;
      final out1 = await router.openPayload({
        'notification_id': 'n-adm-1',
        'target_kind': 'admin',
      });
      expect(out1, NotificationRouteOutcome.blockedRole);
      expect(events, isEmpty);
      expect(denials, hasLength(1));

      role = UserRole.userAdmin;
      now = now.add(const Duration(seconds: 10));
      final out2 = await router.openPayload({
        'notification_id': 'n-adm-2',
        'target_kind': 'admin',
      });
      expect(out2, NotificationRouteOutcome.routed);
      expect(events, ['dest:admin_console']);
    });

    test('NEGATIVE: external untrusted deep_link is rejected cleanly', () async {
      final outcome = await router.openPayload({
        'notification_id': 'n-phish',
        'deep_link': 'https://evil.example/steal-session',
      });
      expect(outcome, NotificationRouteOutcome.rejectedExternal);
      expect(externalRejections, 1);
      expect(events, isEmpty);
    });

    test('deduplicates rapid identical taps within 3 seconds', () async {
      final first = await router.openPayload({
        'notification_id': 'n-dup',
        'target_kind': 'post',
        'target_id': 'post-1',
      });
      final second = await router.openPayload({
        'notification_id': 'n-dup',
        'target_kind': 'post',
        'target_id': 'post-1',
      });
      now = now.add(const Duration(seconds: 4));
      final third = await router.openPayload({
        'notification_id': 'n-dup',
        'target_kind': 'post',
        'target_id': 'post-1',
      });
      expect(first, NotificationRouteOutcome.routed);
      expect(second, NotificationRouteOutcome.deduplicated);
      expect(third, NotificationRouteOutcome.routed);
      expect(events, ['post:post-1:', 'post:post-1:']);
    });

    test('auth replay queue replays within 10m and clears on sign-out', () async {
      isAuth = false;
      final queued = await router.openPayload({
        'notification_id': 'n-auth',
        'target_kind': 'post',
        'target_id': 'p-auth',
      });
      expect(queued, NotificationRouteOutcome.queuedForAuth);
      expect(router.pendingAuthTarget, isNotNull);

      // Sign-out wipes User A's queued notification before User B enters.
      router.clearForSignOut();
      isAuth = true;
      expect(await router.replayPendingIfEligible(), isNull);
      expect(events, isEmpty);

      // Fresh queue within TTL replays accurately.
      isAuth = false;
      await router.openPayload({
        'notification_id': 'n-auth-2',
        'target_kind': 'post',
        'target_id': 'p-auth-2',
      });
      now = now.add(const Duration(minutes: 5));
      isAuth = true;
      final replayed = await router.replayPendingIfEligible();
      expect(replayed, NotificationRouteOutcome.routed);
      expect(events, ['post:p-auth-2:']);

      // Expired queue (> 10m) is dropped silently.
      events.clear();
      isAuth = false;
      await router.openPayload({
        'notification_id': 'n-auth-3',
        'target_kind': 'post',
        'target_id': 'p-expired',
      });
      now = now.add(const Duration(minutes: 11));
      isAuth = true;
      expect(await router.replayPendingIfEligible(), isNull);
      expect(events, isEmpty);
    });

    test('hydrates authoritative row fields via openById', () async {
      router.configureForTest(
        clock: () => now,
        rowFetcher: (id) async => id == 'nid-42'
            ? <String, dynamic>{
                'id': 'nid-42',
                'type': 'follower_setup',
                'target_kind': 'post',
                'target_id': 'setup-99',
              }
            : null,
      );
      final outcome = await router.openById('nid-42');
      expect(outcome, NotificationRouteOutcome.routed);
      expect(events, ['post:setup-99:']);
      expect(markedRead, ['nid-42']);
    });

    test('active context suppresses matching foreground banner', () {
      router.updateActiveContext(
        const NotificationActiveContext(
          destination: 'messages',
          activeConversationId: 'thread-7',
        ),
      );
      final sameThread = CommunityNotificationItem(
        id: 'm1',
        type: CommunityNotificationType.message,
        targetKind: 'conversation',
        targetId: 'thread-7',
        createdAt: now,
      );
      final otherThread = CommunityNotificationItem(
        id: 'm2',
        type: CommunityNotificationType.message,
        targetKind: 'conversation',
        targetId: 'thread-8',
        createdAt: now,
      );
      expect(router.shouldSuppressBanner(sameThread), isTrue);
      expect(router.shouldSuppressBanner(otherThread), isFalse);
    });

    test('routes discussion notification subtypes and suppresses active discussion', () async {
      // 1. discussion_shared payload with BOTH discussion_id and post_id must
      //    route to the discussion (never hijacked by post_id).
      final sharedItem = CommunityNotificationItem(
        id: 'nd-1',
        type: CommunityNotificationType.discussionShared,
        rawType: 'discussion_shared',
        targetKind: 'community_discussion',
        targetId: 'disc-42',
        postId: 'post-99',
        deepLink: 'https://community.alphajournal.in/community/discussion/disc-42',
        data: const <String, dynamic>{
          'discussion_id': 'disc-42',
          'post_id': 'post-99',
        },
        createdAt: now,
      );
      expect(sharedItem.discussionId, 'disc-42');
      final sharedOut = await router.openItem(sharedItem);
      expect(sharedOut, NotificationRouteOutcome.routed);
      expect(events, ['disc:disc-42:']);

      // 2. Deep-link URI parsing for HTTPS & native scheme discussion links
      events.clear();
      now = now.add(const Duration(seconds: 10));
      final uriOutcome = await router.openPayload({
        'notification_id': 'nd-2',
        'type': 'discussion_reply',
        'deep_link': 'alphajournal://discussion/disc-77?reply=rep-8',
      });
      expect(uriOutcome, NotificationRouteOutcome.routed);
      expect(events, ['disc:disc-77:rep-8']);

      // 3. Inferred discussion target when only type + discussion_id are present
      events.clear();
      now = now.add(const Duration(seconds: 10));
      final inferredOut = await router.openPayload({
        'notification_id': 'nd-3',
        'type': 'discussion_accepted_answer',
        'discussion_id': 'disc-88',
        'reply_id': 'rep-12',
      });
      expect(inferredOut, NotificationRouteOutcome.routed);
      expect(events, ['disc:disc-88:rep-12']);

      // 4. Active discussion context suppresses banner for that discussion only
      router.updateActiveContext(
        const NotificationActiveContext(
          destination: 'community_discussions',
          activeDiscussionId: 'disc-42',
        ),
      );
      expect(router.shouldSuppressBanner(sharedItem), isTrue);
      final otherDiscItem = CommunityNotificationItem(
        id: 'nd-4',
        type: CommunityNotificationType.discussionMention,
        targetKind: 'community_discussion',
        targetId: 'disc-99',
        createdAt: now,
      );
      expect(router.shouldSuppressBanner(otherDiscItem), isFalse);
    });
  });

  group('MarketCalendarHelper IST weekend & NSE holiday awareness', () {
    test('skips weekends and Republic Day (2026-01-26)', () {
      // Friday 2026-01-23 at 16:00 IST (10:30 UTC)
      final fridayCloseUtc = DateTime.utc(2026, 1, 23, 10, 30);
      final next = MarketCalendarHelper.nextTradingSlotUtc(
        after: fridayCloseUtc,
        hour: 8,
        minute: 45,
        skipHolidays: true,
      );
      final nextIst = MarketCalendarHelper.toIstWallClock(next);
      // Sat 24, Sun 25, Mon 26 (Republic Day) skipped -> Tuesday 2026-01-27 08:45 IST
      expect(MarketCalendarHelper.isoDateKey(nextIst), '2026-01-27');
      expect(nextIst.hour, 8);
      expect(nextIst.minute, 45);
    });
  });
}
