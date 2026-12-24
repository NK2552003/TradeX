import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/data/app_entitlements.dart';
import 'package:alphajournal/core/notifications/notification_router.dart';
import 'package:alphajournal/core/notifications/notification_target.dart';
import 'package:alphajournal/core/utils/app_image_picker.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/auth/models/user_profile_model.dart';
import 'package:alphajournal/features/community/data/community_cache_codec.dart';
import 'package:alphajournal/features/community/data/community_discussions_repository.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/views/trader_connections_page.dart';
import 'package:alphajournal/features/settings/data/repositories/notification_prefs_repository.dart';
import 'package:alphajournal/features/settings/data/repositories/profile_settings_repository.dart';

void main() {
  group('AppFollowBellSplitButton (YouTube-style combined follow + bell)', () {
    testWidgets(
      'renders single Follow capsule when not following and split bell | Following pill when following',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final UiTheme theme = UiTheme.dark();
        int followTaps = 0;
        int bellTaps = 0;

        await tester.pumpWidget(
          MaterialApp(
            theme: theme.toThemeData(),
            home: UiThemeScope(
              theme: theme,
              child: Scaffold(
                body: Center(
                  child: AppFollowBellSplitButton(
                    isFollowing: false,
                    onFollowTap: () => followTaps++,
                    onNotifyTap: () => bellTaps++,
                    handleLabel: '@arjun',
                  ),
                ),
              ),
            ),
          ),
        );

        expect(find.text('Follow'), findsOneWidget);
        expect(find.byIcon(Icons.notifications_none_rounded), findsNothing);

        await tester.tap(find.text('Follow'));
        await tester.pump();
        expect(followTaps, 1);
        expect(bellTaps, 0);

        await tester.pumpWidget(
          MaterialApp(
            theme: theme.toThemeData(),
            home: UiThemeScope(
              theme: theme,
              child: Scaffold(
                body: Center(
                  child: AppFollowBellSplitButton(
                    isFollowing: true,
                    preference: const TraderNotifyPreference(
                      traderId: 'u-1',
                      handle: 'arjun',
                      level: TraderNotifyLevel.all,
                    ),
                    onFollowTap: () => followTaps++,
                    onNotifyTap: () => bellTaps++,
                    handleLabel: '@arjun',
                  ),
                ),
              ),
            ),
          ),
        );

        expect(find.text('Following'), findsOneWidget);
        expect(find.byIcon(Icons.notifications_active_rounded), findsOneWidget);

        await tester.tap(find.byIcon(Icons.notifications_active_rounded));
        await tester.pump();
        expect(bellTaps, 1);
        expect(followTaps, 1);

        await tester.tap(find.text('Following'));
        await tester.pump();
        expect(followTaps, 2);
      },
    );

    testWidgets(
      'renders icon-only split controls on mobile viewports when iconOnlyOnMobile is true',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final UiTheme theme = UiTheme.light();
        await tester.pumpWidget(
          MaterialApp(
            theme: theme.toThemeData(),
            home: UiThemeScope(
              theme: theme,
              child: Scaffold(
                body: Center(
                  child: AppFollowBellSplitButton(
                    isFollowing: true,
                    iconOnlyOnMobile: true,
                    preference: const TraderNotifyPreference(
                      traderId: 'u-2',
                      handle: 'priya',
                      level: TraderNotifyLevel.highlights,
                    ),
                    onFollowTap: () {},
                    onNotifyTap: () {},
                    handleLabel: '@priya',
                  ),
                ),
              ),
            ),
          ),
        );

        expect(find.text('Following'), findsNothing);
        expect(find.byIcon(Icons.notifications_rounded), findsOneWidget);
        expect(find.byIcon(Icons.how_to_reg_rounded), findsOneWidget);
      },
    );
  });

  group('NotificationTarget & NotificationRouter tile tap routing', () {
    test(
      'falls back to actor profile when notification lacks targetId and supports skipDedup repeat taps',
      () async {
        const CommunityAuthor actor = CommunityAuthor(
          id: 'actor-42',
          handle: 'arjun',
          displayName: 'Arjun',
          userRole: UserRole.customer,
        );
        final CommunityNotificationItem item = CommunityNotificationItem(
          id: 'notif-99',
          type: CommunityNotificationType.follow,
          title: 'Arjun started following you',
          body: 'Tap to view profile',
          createdAt: DateTime.utc(2026, 12, 23),
          actor: actor,
        );

        final NotificationTarget target = NotificationRouter.targetFromItem(
          item,
        );
        expect(target.kind, NotificationTargetKind.profile);
        expect(target.targetId, 'actor-42');
        expect(target.handle, 'arjun');

        int profileOpens = 0;
        final NotificationRouter router = NotificationRouter.instance;
        final NotificationRouterHost host = NotificationRouterHost(
          isAuthenticated: () => true,
          tier: () => AppTier.enterprise,
          role: () => UserRole.customer,
          onNavigateDestination: (_) {},
          onOpenPost: (_, {String? commentId}) {},
          onOpenDiscussion: (_, {String? replyId}) {},
          onOpenProfile: ({String? userId, String? handle}) {
            if (userId == 'actor-42') profileOpens++;
          },
          onOpenConversation: (_) {},
          onOpenLiveRoom: (_) {},
          onOpenTicker: (_) {},
          onOpenRecord: (_, _) {},
          onOpenReviewSheet: (_) {},
          onOpenMilestoneSheet: (_) {},
          onOpenSecuritySheet: (_) {},
          onOpenDigestSheet: (_) {},
          onOpenWhatsNewSheet: (_) {},
          onUpgradeRequired: (_) {},
          onAccessDenied: (_) {},
        );
        router.attachHost(host);
        addTearDown(() => router.detachHost(host));

        expect(
          await router.openItem(item, skipDedup: true),
          NotificationRouteOutcome.routed,
        );
        expect(
          await router.openItem(item, skipDedup: true),
          NotificationRouteOutcome.routed,
        );
        expect(profileOpens, 2);
      },
    );
  });

  group('CommunityDiscussions author lifecycle & strategy topic creation', () {
    test(
      'allows author to close/reopen and edit topic/category, blocks non-author and moderator-lock bypass',
      () async {
        final CommunityDiscussionsRepository repo =
            CommunityDiscussionsRepository();
        const CommunityAuthor author = CommunityAuthor(
          id: 'author-1',
          handle: 'quant_dev',
          displayName: 'Quant Dev',
          userRole: UserRole.customer,
        );
        final CommunityDiscussion created = await repo.createDiscussion(
          author: author,
          topicSlug: 'nifty-options',
          topicName: 'Nifty Options',
          topicEmoji: '📊',
          category: CommunityDiscussionCategory.qa,
          title: 'VWAP Breakout Entry Timing',
          body: 'Should we wait for a 5m close above VWAP before entering?',
        );

        // Non-author cannot close or edit
        await expectLater(
          () => repo.setDiscussionStatus(
            discussionId: created.id,
            status: CommunityDiscussionStatus.closed,
            actorUserId: 'other-user',
          ),
          throwsStateError,
        );
        await expectLater(
          () => repo.editDiscussion(
            discussionId: created.id,
            title: 'Tampered Title',
            body: 'Attempted unauthorized edit by non-author.',
            actorUserId: 'other-user',
          ),
          throwsStateError,
        );

        // Author cannot moderator-lock
        await expectLater(
          () => repo.setDiscussionStatus(
            discussionId: created.id,
            status: CommunityDiscussionStatus.locked,
            actorUserId: author.id,
          ),
          throwsStateError,
        );

        // Author can close and reopen their own discussion
        await repo.setDiscussionStatus(
          discussionId: created.id,
          status: CommunityDiscussionStatus.closed,
          actorUserId: author.id,
        );
        expect(
          repo.findById(created.id)?.status,
          CommunityDiscussionStatus.closed,
        );

        await repo.setDiscussionStatus(
          discussionId: created.id,
          status: CommunityDiscussionStatus.open,
          actorUserId: author.id,
        );
        expect(
          repo.findById(created.id)?.status,
          CommunityDiscussionStatus.open,
        );

        // Author can edit topic, category, and status
        await repo.editDiscussion(
          discussionId: created.id,
          title: 'VWAP Breakout Strategy Review',
          body: 'Updated playbook details for 5m close confirmation.',
          actorUserId: author.id,
          topicSlug: 'vwap-orb',
          topicName: 'VWAP ORB Strategy',
          topicEmoji: '🎯',
          category: CommunityDiscussionCategory.strategyLab,
          status: CommunityDiscussionStatus.closed,
        );
        final CommunityDiscussion edited = repo.findById(created.id)!;
        expect(edited.topicSlug, 'vwap-orb');
        expect(edited.category, CommunityDiscussionCategory.strategyLab);
        expect(edited.status, CommunityDiscussionStatus.closed);

        // Admin locks thread -> author cannot unlock
        await repo.setDiscussionStatus(
          discussionId: created.id,
          status: CommunityDiscussionStatus.locked,
          lockReason: 'Resolved duplicate thread',
          actorUserId: 'admin-1',
          isAdmin: true,
        );
        await expectLater(
          () => repo.setDiscussionStatus(
            discussionId: created.id,
            status: CommunityDiscussionStatus.open,
            actorUserId: author.id,
          ),
          throwsStateError,
        );
      },
    );

    test(
      'creates strategy-linked topic with linkedStrategyId metadata',
      () async {
        final CommunityRepository communityRepo = CommunityRepository();
        final CommunityTopic topic = await communityRepo.createOrGetTopic(
          name: 'Opening Range Breakout',
          emoji: '🎯',
          description: 'Live playbook discussion for ORB setups.',
          category: 'Strategy',
          linkedStrategyId: 'strat-orb-101',
          isStrategyTopic: true,
        );
        expect(topic.slug, 'opening-range-breakout');
        expect(topic.linkedStrategyId, 'strat-orb-101');
        expect(topic.isStrategyTopic, isTrue);
      },
    );
  });

  group('SubscriptionBadgePolicy (7-day unpaid badge removal)', () {
    final DateTime now = DateTime.utc(2026, 12, 23, 12, 0, 0);

    test('keeps verified badge while active or within 6 days of expiry', () {
      expect(
        SubscriptionBadgePolicy.unpaidGracePeriod,
        const Duration(days: 7),
      );
      expect(
        SubscriptionBadgePolicy.isVerifiedBadgeActive(
          role: UserRole.customer,
          rawTier: AppTier.enterprise,
          subscriptionExpiresAt: now.add(const Duration(days: 10)),
          now: now,
        ),
        isTrue,
      );
      expect(
        SubscriptionBadgePolicy.isVerifiedBadgeActive(
          role: UserRole.customer,
          rawTier: AppTier.premium,
          subscriptionExpiresAt: now.subtract(const Duration(days: 6)),
          now: now,
        ),
        isTrue,
      );
    });

    test(
      'removes verified badge and downgrades plan label once unpaid >= 7 days',
      () {
        expect(
          SubscriptionBadgePolicy.isVerifiedBadgeActive(
            role: UserRole.customer,
            rawTier: AppTier.premium,
            subscriptionExpiresAt: now.subtract(const Duration(days: 7)),
            now: now,
          ),
          isFalse,
        );
        final DateTime lapsedAt = DateTime.now().toUtc().subtract(
          const Duration(days: 8),
        );
        final CommunityAuthor lapsedAuthor = CommunityAuthor(
          id: 'cust-1',
          handle: 'swing_trader',
          displayName: 'Swing Trader',
          userRole: UserRole.customer,
          tier: AppTier.enterprise,
          subscriptionTier: 'enterprise',
          subscriptionExpiresAt: lapsedAt,
          verified: true,
        );

        expect(lapsedAuthor.isSubscriptionBadgeLapsed, isTrue);
        expect(lapsedAuthor.verified, isFalse);
        expect(lapsedAuthor.effectiveTier, AppTier.free);
        expect(lapsedAuthor.roleBadgeText, 'FREE PLAN');
        expect(lapsedAuthor.roleBadgeIntent, UiIntent.neutral);

        // Cache codec preserves expiry metadata across disk round-trip
        final Map<String, dynamic> encoded = CommunityCacheCodec.encodeAuthor(
          lapsedAuthor,
        );
        final CommunityAuthor decoded = CommunityCacheCodec.decodeAuthor(
          encoded,
        );
        expect(decoded.verified, isFalse);
        expect(decoded.effectiveTier, AppTier.free);
        expect(decoded.subscriptionExpiresAt, isNotNull);

        // UserProfileModel honors the same 7-day rule on JSON hydration
        final UserProfileModel profile =
            UserProfileModel.fromJson(<String, dynamic>{
              'id': 'cust-1',
              'handle': 'swing_trader',
              'email': 'trader@gmail.com',
              'display_name': 'Swing Trader',
              'role': 'customer',
              'subscription_tier': 'premium',
              'subscription_expires_at': lapsedAt.toIso8601String(),
              'verified': true,
            });
        expect(profile.verified, isFalse);
        expect(profile.hasActiveVerifiedBadge, isFalse);
        expect(profile.effectiveTier, AppTier.free);
      },
    );

    test('never revokes Affiliate or Desk Superadmin role badges', () {
      final DateTime oldExpiry = now.subtract(const Duration(days: 90));
      for (final UserRole privileged in const <UserRole>[
        UserRole.affiliate,
        UserRole.userAdmin,
      ]) {
        expect(
          SubscriptionBadgePolicy.isBadgeLapsed(
            role: privileged,
            tier: AppTier.free,
            subscriptionExpiresAt: oldExpiry,
            now: now,
          ),
          isFalse,
        );
        expect(
          SubscriptionBadgePolicy.isVerifiedBadgeActive(
            role: privileged,
            rawTier: AppTier.free,
            subscriptionExpiresAt: oldExpiry,
            now: now,
          ),
          isTrue,
        );
      }
    });
  });

  group('Mutual-follow Followers & Following privacy', () {
    test(
      'allows self and mutual followers, blocks one-way or unrelated viewers',
      () async {
        final CommunityRepository repo = CommunityRepository();
        const CommunityAuthor alice = CommunityAuthor(
          id: 'trader-alice',
          handle: 'alice_fx',
          displayName: 'Alice FX',
          userRole: UserRole.customer,
        );
        const CommunityAuthor bob = CommunityAuthor(
          id: 'trader-bob',
          handle: 'bob_nifty',
          displayName: 'Bob Nifty',
          userRole: UserRole.customer,
        );

        // One-way follow: viewer follows Alice, but Alice does NOT follow viewer
        repo.seedConnectionsForTest(
          followingIds: <String>[alice.id],
          followerIds: const <String>[],
          knownAuthors: <CommunityAuthor>[alice, bob],
        );

        final ProfileConnectionsResult oneWayRes = await repo
            .fetchProfileConnections(
              profileUserId: alice.id,
              kind: 'followers',
            );
        expect(oneWayRes.allowed, isFalse);
        expect(oneWayRes.viewerFollowsTarget, isTrue);
        expect(oneWayRes.targetFollowsViewer, isFalse);
        expect(oneWayRes.traders, isEmpty);

        // Mutual follow: viewer and Alice follow each other -> allowed
        repo.seedConnectionsForTest(
          followingIds: <String>[alice.id],
          followerIds: <String>[alice.id],
          knownAuthors: <CommunityAuthor>[alice, bob],
        );

        final ProfileConnectionsResult mutualRes = await repo
            .fetchProfileConnections(
              profileUserId: alice.id,
              kind: 'following',
            );
        expect(mutualRes.allowed, isTrue);
        expect(mutualRes.viewerFollowsTarget, isTrue);
        expect(mutualRes.targetFollowsViewer, isTrue);

        // Self profile is always allowed
        final ProfileConnectionsResult selfRes = await repo
            .fetchProfileConnections(
              profileUserId: repo.currentAuthor.id,
              kind: 'following',
            );
        expect(selfRes.allowed, isTrue);
        expect(selfRes.traders.map((a) => a.id), contains(alice.id));
      },
    );

    testWidgets(
      'TraderConnectionsPage shows Mutual Followers Only lock when non-mutual and only Followers/Following tabs when mutual',
      (tester) async {
        tester.view.physicalSize = const Size(430, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final UiTheme theme = UiTheme.dark();
        final CommunityRepository repo = CommunityRepository();
        const CommunityAuthor target = CommunityAuthor(
          id: 'trader-target',
          handle: 'dev_quant',
          displayName: 'Dev Quant',
          userRole: UserRole.customer,
        );

        // Non-mutual -> privacy locked
        repo.seedConnectionsForTest(
          followingIds: const <String>[],
          followerIds: <String>[target.id],
          knownAuthors: <CommunityAuthor>[target],
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: theme.toThemeData(),
            home: UiThemeScope(
              theme: theme,
              child: TraderConnectionsPage(
                profileUserId: target.id,
                displayName: target.displayName,
                handle: target.cleanHandle,
                repository: repo,
                isCurrentUser: false,
                followersCount: 12,
                followingCount: 4,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Mutual Followers Only'), findsOneWidget);
        expect(find.text('Follow Back @dev_quant'), findsOneWidget);
        expect(find.textContaining('Followers ('), findsNothing);

        // Mutual -> shows ONLY Followers & Following tabs
        repo.seedConnectionsForTest(
          followingIds: <String>[target.id],
          followerIds: <String>[target.id],
          knownAuthors: <CommunityAuthor>[target],
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: theme.toThemeData(),
            home: UiThemeScope(
              theme: theme,
              child: TraderConnectionsPage(
                key: const ValueKey<String>('mutual-connections'),
                profileUserId: target.id,
                displayName: target.displayName,
                handle: target.cleanHandle,
                repository: repo,
                isCurrentUser: false,
                followersCount: 12,
                followingCount: 4,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Mutual Followers Only'), findsNothing);
        expect(find.textContaining('Followers ('), findsOneWidget);
        expect(find.textContaining('Following ('), findsOneWidget);
      },
    );
    testWidgets(
      'shows the privacy state if either connections request is denied',
      (tester) async {
        tester.view.physicalSize = const Size(430, 860);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final UiTheme theme = UiTheme.dark();
        final _FollowingDeniedRepository repo = _FollowingDeniedRepository();
        addTearDown(repo.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: theme.toThemeData(),
            home: UiThemeScope(
              theme: theme,
              child: TraderConnectionsPage(
                profileUserId: 'target-user',
                displayName: 'Target User',
                handle: 'target',
                repository: repo,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Mutual Followers Only'), findsOneWidget);
        expect(find.text('Could not load connections'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Profile avatar upload validation & progress', () {
    test(
      'rejects empty and oversized (> 10 MB) avatar uploads before upload',
      () async {
        final ProfileSettingsRepositoryImpl repo =
            ProfileSettingsRepositoryImpl();
        await expectLater(
          () => repo.uploadAvatar(Uint8List(0), 'image/png'),
          throwsFormatException,
        );
        await expectLater(
          () =>
              repo.uploadAvatar(Uint8List(10 * 1024 * 1024 + 1), 'image/jpeg'),
          throwsFormatException,
        );
      },
    );
  });

  group('Subscription lifecycle notifications', () {
    test(
      'parses wire types, matches Billing inbox filter, and routes to billing settings',
      () {
        expect(
          CommunityNotificationType.fromWire('subscription_expiring_soon'),
          CommunityNotificationType.subscriptionExpiringSoon,
        );
        expect(
          CommunityNotificationType.fromWire('subscription_badge_expired'),
          CommunityNotificationType.subscriptionBadgeRevoked,
        );
        expect(
          CommunityNotificationType.fromWire('badge_revoked'),
          CommunityNotificationType.subscriptionBadgeRevoked,
        );
        expect(
          CommunityNotificationType.fromWire('payment_failed'),
          CommunityNotificationType.paymentFailed,
        );

        final CommunityNotificationItem revoked = CommunityNotificationItem(
          id: 'sub-1',
          type: CommunityNotificationType.subscriptionBadgeRevoked,
          title: 'Verified badge removed',
          body: 'Renew to restore your verified badge.',
          createdAt: DateTime.utc(2026, 12, 24),
        );
        final CommunityNotificationItem expiring = CommunityNotificationItem(
          id: 'sub-2',
          type: CommunityNotificationType.subscriptionExpiringSoon,
          title: 'Subscription renewing soon',
          body: 'Expires in 3 days.',
          createdAt: DateTime.utc(2026, 12, 24),
        );

        expect(revoked.type.isSubscriptionAlert, isTrue);
        expect(expiring.type.isSubscriptionAlert, isTrue);
        expect(NotificationInboxFilter.billing.matches(revoked), isTrue);
        expect(NotificationInboxFilter.billing.matches(expiring), isTrue);
        expect(NotificationInboxFilter.system.matches(revoked), isTrue);

        expect(
          NotificationTarget.inferKindFromType(
            'subscription_expiring_soon',
            null,
          ),
          NotificationTargetKind.billing,
        );
        expect(
          NotificationTarget.inferKindFromType(
            'subscription_badge_expired',
            null,
          ),
          NotificationTargetKind.billing,
        );
        expect(
          NotificationTarget.inferKindFromType('badge_revoked', null),
          NotificationTargetKind.billing,
        );
        expect(
          NotificationPrefsRepositoryImpl.instance.shouldSurfaceInApp(
            CommunityNotificationType.subscriptionBadgeRevoked,
          ),
          isTrue,
        );
      },
    );
  });

  group('AppImagePicker magic-byte detection and validation', () {
    test('detects JPEG/PNG/WebP/GIF headers and strips scaled_ prefix', () {
      final Uint8List jpegHeader = Uint8List.fromList(<int>[
        0xFF,
        0xD8,
        0xFF,
        0xE0,
        0x00,
        0x10,
      ]);
      final Uint8List pngHeader = Uint8List.fromList(<int>[
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
      ]);
      final Uint8List webpHeader = Uint8List.fromList(<int>[
        0x52,
        0x49,
        0x46,
        0x46,
        0x12,
        0x00,
        0x00,
        0x00,
        0x57,
        0x45,
        0x42,
        0x50,
      ]);

      final AppPickedImage jpeg = AppImagePicker.normalizePickedBytes(
        bytes: jpegHeader,
        rawFilename: 'scaled_lil__flower__by_sid.jpg',
      );
      expect(jpeg.mimeType, 'image/jpeg');
      expect(jpeg.filename, 'lil__flower__by_sid.jpg');

      final AppPickedImage png = AppImagePicker.normalizePickedBytes(
        bytes: pngHeader,
        rawFilename: 'camera_capture',
      );
      expect(png.mimeType, 'image/png');
      expect(png.filename, 'camera_capture.png');

      final AppPickedImage webp = AppImagePicker.normalizePickedBytes(
        bytes: webpHeader,
        rawFilename: 'chart.webp',
      );
      expect(webp.mimeType, 'image/webp');
      expect(webp.filename, 'chart.webp');
    });

    test('rejects empty, oversized, and non-image payloads cleanly', () {
      expect(
        () => AppImagePicker.normalizePickedBytes(
          bytes: Uint8List(0),
          rawFilename: 'empty.jpg',
        ),
        throwsFormatException,
      );
      expect(
        () => AppImagePicker.normalizePickedBytes(
          bytes: Uint8List.fromList(<int>[0x25, 0x50, 0x44, 0x46]),
          rawFilename: 'statement.pdf',
        ),
        throwsFormatException,
      );
      expect(
        () => AppImagePicker.normalizePickedBytes(
          bytes: Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]),
          rawFilename: 'huge.jpg',
          maxBytes: 4,
        ),
        throwsFormatException,
      );
    });
  });
}

class _FollowingDeniedRepository extends CommunityRepository {
  @override
  Future<ProfileConnectionsResult> fetchProfileConnections({
    required String profileUserId,
    required String kind,
    int limit = 60,
    int offset = 0,
  }) async => ProfileConnectionsResult(
    allowed: kind == 'followers',
    viewerFollowsTarget: kind == 'followers',
    targetFollowsViewer: kind == 'followers',
    traders: const <CommunityAuthor>[],
  );
}
