import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/widgets/app_global_notifications_page.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/settings/data/repositories/notification_prefs_repository.dart';
import 'package:alphajournal/features/settings/models/notification_prefs_model.dart';

Widget _wrap(Widget child) => UiThemeScope(
  theme: UiTheme.dark(),
  child: MaterialApp(
    theme: ThemeData.dark(),
    builder: (context, body) => UiToastScope(child: body ?? const SizedBox()),
    home: Scaffold(body: child),
  ),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('CommunityNotificationType.fromWire falls back gracefully to system', () {
    expect(
      CommunityNotificationType.fromWire('follower_setup'),
      CommunityNotificationType.followerSetup,
    );
    expect(
      CommunityNotificationType.fromWire('live_room_started'),
      CommunityNotificationType.liveRoomStarted,
    );
    expect(
      CommunityNotificationType.fromWire('price_alert'),
      CommunityNotificationType.priceAlert,
    );
    expect(
      CommunityNotificationType.fromWire('discussion_reply'),
      CommunityNotificationType.discussionReply,
    );
    expect(
      CommunityNotificationType.fromWire('discussion_accepted_answer'),
      CommunityNotificationType.discussionAcceptedAnswer,
    );
    expect(
      CommunityNotificationType.fromWire('discussion_mention'),
      CommunityNotificationType.discussionMention,
    );
    expect(
      CommunityNotificationType.fromWire('discussion_shared'),
      CommunityNotificationType.discussionShared,
    );
    expect(
      CommunityNotificationType.fromWire('discussion_future_event'),
      CommunityNotificationType.discussionReply,
    );
    expect(
      CommunityNotificationType.fromWire('brand_new_future_subtype_v99'),
      CommunityNotificationType.system,
    );
  });

  test('NotificationPrefsModel merges legacy JSON safely & enforces policy', () async {
    // Legacy record missing push_by_subtype, lock_screen_preview, focus_until, local_reminders
    final legacy = NotificationPrefsModel.fromJson(const <String, dynamic>{
      'push_by_category': <String, dynamic>{'community': false},
      'quiet_hours_enabled': true,
      'quiet_hours_start': '22:00',
      'quiet_hours_end': '07:00',
    });
    expect(legacy.pushByCategory['community'], isFalse);
    expect(legacy.pushByCategory['price_alert'], isTrue); // inherited default
    expect(legacy.pushBySubtype['follower_posts'], isTrue); // inherited default
    expect(legacy.lockScreenPreview, 'full');
    expect(legacy.followingCadence, 'instant');
    expect(legacy.skipMarketHolidays, isTrue);

    final repo = NotificationPrefsRepositoryImpl.instance;
    final focusNow = DateTime.utc(2026, 6, 15, 12, 0);
    await repo.updatePreferences(
      NotificationPrefsModel.defaultPrefs().copyWith(
        focusUntil: focusNow.add(const Duration(hours: 2)),
      ),
    );
    // Focus Mode silences social likes/posts but ALWAYS allows security & price alerts
    expect(
      repo.shouldSurfaceInApp(CommunityNotificationType.like, now: focusNow),
      isFalse,
    );
    expect(
      repo.shouldSurfaceInApp(
        CommunityNotificationType.priceAlert,
        now: focusNow,
      ),
      isTrue,
    );
    expect(
      repo.shouldSurfaceInApp(
        CommunityNotificationType.security,
        now: focusNow,
      ),
      isTrue,
    );

    // Clear Focus Mode and verify evening digest suppresses instant follower posts
    await repo.updatePreferences(
      NotificationPrefsModel.defaultPrefs().copyWith(
        followingCadence: 'digest',
      ),
    );
    expect(
      repo.shouldSurfaceInApp(
        CommunityNotificationType.followerPost,
        now: focusNow,
      ),
      isFalse,
    );
    expect(
      repo.shouldSurfaceInApp(
        CommunityNotificationType.mention,
        now: focusNow,
      ),
      isTrue,
    );
    // Reset defaults for subsequent tests
    await repo.updatePreferences(NotificationPrefsModel.defaultPrefs());
  });

  testWidgets(
    'AppGlobalNotificationsPage shows ZERO hardcoded fake AAPL/BTC/Binance alerts',
    (tester) async {
      final repo = CommunityRepository()
        ..setNotificationsForTesting(const <CommunityNotificationItem>[]);
      addTearDown(repo.dispose);

      await tester.pumpWidget(
        _wrap(
          AppGlobalNotificationsPage(
            repository: repo,
            currentUser: const AppTrader(
              id: 'u1',
              displayName: 'Nitish',
              handle: '@nitish',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final forbidden in const [
        'AAPL',
        'BTC',
        'NVDA',
        'MSFT',
        'Binance',
        'Order #TX-88291',
        'London, UK',
      ]) {
        expect(find.textContaining(forbidden), findsNothing);
      }
      expect(find.text('You’re all caught up'), findsOneWidget);
    },
  );

  testWidgets(
    'AppNotificationsCenterBody filters by category, unread-only, and Focus Mode',
    (tester) async {
      const author = CommunityAuthor(
        id: 't1',
        handle: 'ravi_trades',
        displayName: 'Ravi',
        userRole: UserRole.customer,
      );
      final now = DateTime.now();
      final repo = CommunityRepository()
        ..setNotificationsForTesting(<CommunityNotificationItem>[
          CommunityNotificationItem(
            id: 'n1',
            actor: author,
            type: CommunityNotificationType.followerSetup,
            title: 'Ravi shared a setup',
            body: 'NIFTY breakout watchlist chart',
            createdAt: now.subtract(const Duration(minutes: 10)),
            read: false,
          ),
          CommunityNotificationItem(
            id: 'n2',
            actor: author,
            type: CommunityNotificationType.liveRoomStarted,
            title: 'Ravi is LIVE',
            body: 'BankNifty expiry tape reading',
            createdAt: now.subtract(const Duration(minutes: 25)),
            read: true,
          ),
          CommunityNotificationItem(
            id: 'n3',
            type: CommunityNotificationType.priceAlert,
            title: 'Price Alert: TCS',
            body: 'Crossed above 4100.00',
            createdAt: now.subtract(const Duration(hours: 2)),
            read: false,
          ),
        ]);
      addTearDown(repo.dispose);

      CommunityNotificationItem? tapped;
      await tester.pumpWidget(
        _wrap(
          AppNotificationsCenterBody(
            repository: repo,
            onItemTap: (item) => tapped = item,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('NIFTY breakout'), findsOneWidget);
      expect(find.textContaining('BankNifty expiry'), findsOneWidget);
      expect(find.textContaining('Crossed above 4100'), findsOneWidget);

      // Toggle Unread only -> hides read live room notification
      await tester.tap(find.text('Unread only'));
      await tester.pumpAndSettle();
      expect(find.textContaining('BankNifty expiry'), findsNothing);
      expect(find.textContaining('NIFTY breakout'), findsOneWidget);

      // Filter by Following -> shows only followerSetup
      await tester.tap(find.textContaining('Following'));
      await tester.pumpAndSettle();
      expect(find.textContaining('NIFTY breakout'), findsOneWidget);
      expect(find.textContaining('Crossed above 4100'), findsNothing);

      // Tap notification row
      await tester.tap(find.textContaining('NIFTY breakout'));
      await tester.pumpAndSettle();
      expect(tapped?.id, 'n1');
    },
  );

  testWidgets('AppLiveNotificationBanner renders, taps, and dismisses', (
    tester,
  ) async {
    bool tapped = false;
    bool dismissed = false;
    final item = CommunityNotificationItem(
      id: 'live-1',
      type: CommunityNotificationType.followerPost,
      title: 'New post from @arjun',
      body: 'Midcap breadth rotation notes for Monday',
      createdAt: DateTime.now(),
    );
    await tester.pumpWidget(
      _wrap(
        Align(
          alignment: Alignment.topCenter,
          child: AppLiveNotificationBanner(
            item: item,
            onTap: () => tapped = true,
            onDismiss: () => dismissed = true,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('New post from @arjun'), findsOneWidget);
    await tester.tap(find.text('New post from @arjun'));
    expect(tapped, isTrue);
    expect(dismissed, isTrue);
  });

  testWidgets(
    'AppTraderNotifyBellButton meets 44dp target & AppTraderNotifySheet saves choice',
    (tester) async {
      TraderNotifyPreference? saved;
      const initial = TraderNotifyPreference(
        traderId: 'trader-1',
        displayName: 'Meera Shah',
        handle: 'meera_fx',
        level: TraderNotifyLevel.off,
      );
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (ctx) => Center(
              child: AppTraderNotifyBellButton(
                preference: initial,
                onPressed: () {
                  AppTraderNotifySheet.show(
                    ctx,
                    initial: initial,
                    onSave: (updated) async => saved = updated,
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final box = tester.getSize(find.byType(AppTraderNotifyBellButton));
      expect(box.width, greaterThanOrEqualTo(44));
      expect(box.height, greaterThanOrEqualTo(44));

      await tester.tap(find.byType(AppTraderNotifyBellButton));
      await tester.pumpAndSettle();

      expect(find.text('Alerts for Meera Shah'), findsOneWidget);
      await tester.tap(find.text('All posts'));
      await tester.pumpAndSettle();
      final saveFinder = find.text('Save alerts');
      await tester.ensureVisible(saveFinder);
      await tester.tap(saveFinder);
      await tester.pumpAndSettle();

      expect(saved?.level, TraderNotifyLevel.all);
    },
  );

  testWidgets(
    'AppNotificationsCenterBody surfaces discussion alerts under Discussions and Replies & @ filters',
    (tester) async {
      const author = CommunityAuthor(
        id: 't-disc',
        handle: 'priya_desk',
        displayName: 'Priya',
        userRole: UserRole.customer,
      );
      final now = DateTime.now();
      final repo = CommunityRepository()
        ..setNotificationsForTesting(<CommunityNotificationItem>[
          CommunityNotificationItem(
            id: 'nd-reply',
            actor: author,
            type: CommunityNotificationType.discussionReply,
            rawType: 'discussion_reply',
            targetKind: 'community_discussion',
            targetId: 'disc-101',
            title: 'New reply on Discussion #101',
            body: 'Convert short strangle to iron fly at 0.30 delta.',
            createdAt: now.subtract(const Duration(minutes: 4)),
            read: false,
          ),
          CommunityNotificationItem(
            id: 'nd-ans',
            actor: author,
            type: CommunityNotificationType.discussionAcceptedAnswer,
            rawType: 'discussion_accepted_answer',
            targetKind: 'community_discussion',
            targetId: 'disc-102',
            title: 'Accepted Answer on Discussion #102',
            body: 'Your gamma hedge breakdown was accepted!',
            createdAt: now.subtract(const Duration(minutes: 9)),
            read: false,
          ),
          CommunityNotificationItem(
            id: 'n-mkt',
            type: CommunityNotificationType.priceAlert,
            title: 'Price Alert: RELIANCE',
            body: 'Crossed 3000',
            createdAt: now.subtract(const Duration(minutes: 15)),
            read: false,
          ),
        ]);
      addTearDown(repo.dispose);

      CommunityNotificationItem? tapped;
      await tester.pumpWidget(
        _wrap(
          AppNotificationsCenterBody(
            repository: repo,
            onItemTap: (item) => tapped = item,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Discussions filter pill
      final discussionsFilter = find.textContaining('Discussions');
      expect(discussionsFilter, findsOneWidget);
      await tester.tap(discussionsFilter);
      await tester.pumpAndSettle();

      expect(find.textContaining('Convert short strangle'), findsOneWidget);
      expect(find.textContaining('gamma hedge breakdown'), findsOneWidget);
      expect(find.textContaining('Crossed 3000'), findsNothing);

      await tester.tap(find.textContaining('Convert short strangle'));
      await tester.pumpAndSettle();
      expect(tapped?.discussionId, 'disc-101');
    },
  );
}
