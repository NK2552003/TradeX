import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/engagement/app_usage_tracker.dart';
import 'package:alphajournal/core/engagement/engagement_prompt_coordinator.dart';

Widget _wrap(Widget child, {double textScale = 1.0}) => UiThemeScope(
  theme: UiTheme.dark(),
  child: MaterialApp(
    theme: ThemeData.dark(),
    builder: (context, body) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
      ),
      child: UiToastScope(child: body ?? const SizedBox()),
    ),
    home: Scaffold(body: child),
  ),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppEngagementPromptCoordinator.instance.resetSession();
  });

  tearDown(() async {
    await AppUsageTracker.instance.resetForSignOut();
  });

  group('AppUsageTracker', () {
    test('counts foreground-only time, pauses when hidden, caps sleep spikes', () async {
      var now = DateTime.utc(2026, 6, 15, 9, 0, 0);
      final tracker = AppUsageTracker.instance;
      tracker.configureForTest(
        clock: () => now,
        userId: 'user-a',
        snapshot: const AppUsageSnapshot(sessionCount: 1),
        visible: true,
      );

      // 90s active foreground
      now = now.add(const Duration(seconds: 90));
      await tracker.flushForegroundSlice();
      expect(tracker.snapshot.cumulativeActiveSeconds, 90);

      // Pause while hidden for 1 hour -> adds 0s
      tracker.simulateVisibilityForTest(false);
      now = now.add(const Duration(hours: 1));
      await tracker.flushForegroundSlice();
      expect(tracker.snapshot.cumulativeActiveSeconds, 90);

      // Resume & simulate OS sleep jump (10 min) -> capped at maxSingleDeltaSeconds (180s)
      tracker.simulateVisibilityForTest(true);
      now = now.add(const Duration(minutes: 10));
      await tracker.flushForegroundSlice();
      expect(
        tracker.snapshot.cumulativeActiveSeconds,
        90 + AppUsageTracker.maxSingleDeltaSeconds,
      );

      await tracker.recordAction(AppMeaningfulAction.tradeLogged);
      expect(tracker.snapshot.tradesLogged, 1);
      expect(tracker.snapshot.summaryBadgeText, contains('trade'));

      await tracker.resetForSignOut();
      expect(tracker.userId, isNull);
      expect(tracker.snapshot.cumulativeActiveSeconds, 0);
    });
  });

  group('AppEngagementPromptCoordinator', () {
    final baseTime = DateTime.utc(2026, 6, 20, 12, 0);
    const eligibleSnapshot = AppUsageSnapshot(
      cumulativeActiveSeconds: 7200, // exactly 2h
      sessionCount: 2,
      meaningfulActions: 3,
    );
    const quietScreen = EngagementScreenContext(
      appVersion: '1.0.0',
      pushStatus: 'subscribed',
    );

    test('enforces strict 2h / 2 sessions / 3 actions threshold', () {
      final coord = AppEngagementPromptCoordinator.instance;
      expect(
        coord.evaluate(
          snapshot: eligibleSnapshot.copyWith(cumulativeActiveSeconds: 7199),
          screen: quietScreen,
          now: baseTime,
        ),
        isNull,
      );
      expect(
        coord.evaluate(
          snapshot: eligibleSnapshot.copyWith(sessionCount: 1),
          screen: quietScreen,
          now: baseTime,
        ),
        isNull,
      );
      expect(
        coord.evaluate(
          snapshot: eligibleSnapshot.copyWith(meaningfulActions: 2),
          screen: quietScreen,
          now: baseTime,
        ),
        isNull,
      );
      expect(
        coord.evaluate(
          snapshot: eligibleSnapshot,
          screen: quietScreen,
          now: baseTime,
        ),
        EngagementPromptKind.experienceReview,
      );
    });

    test('enforces priority order: whatsNew > pushOptIn > milestone > review', () {
      final coord = AppEngagementPromptCoordinator.instance;
      expect(
        coord.evaluate(
          snapshot: eligibleSnapshot,
          screen: const EngagementScreenContext(
            appVersion: '1.1.0',
            hasWhatsNew: true,
            pushStatus: 'default',
            pendingMilestoneKey: 'streak_7',
          ),
          now: baseTime,
        ),
        EngagementPromptKind.whatsNew,
      );
      expect(
        coord.evaluate(
          snapshot: eligibleSnapshot,
          screen: const EngagementScreenContext(
            appVersion: '1.1.0',
            pushStatus: 'default',
            pendingMilestoneKey: 'streak_7',
          ),
          now: baseTime,
        ),
        EngagementPromptKind.pushOptIn,
      );
      expect(
        coord.evaluate(
          snapshot: eligibleSnapshot,
          screen: const EngagementScreenContext(
            appVersion: '1.1.0',
            pushStatus: 'subscribed',
            pendingMilestoneKey: 'streak_7',
          ),
          now: baseTime,
        ),
        EngagementPromptKind.milestone,
      );
    });

    test('enforces 24h friction grace, 72h gap, 1/session, snooze, dismiss, submit & opt-out', () {
      final coord = AppEngagementPromptCoordinator.instance;

      // Friction within 24h suppresses
      expect(
        coord.evaluate(
          snapshot: eligibleSnapshot.copyWith(
            lastFrictionAt: baseTime.subtract(const Duration(hours: 23)),
          ),
          screen: quietScreen,
          now: baseTime,
        ),
        isNull,
      );
      // Global 72h gap suppresses
      expect(
        coord.evaluate(
          snapshot: eligibleSnapshot.copyWith(
            lastPromptShownAt: baseTime.subtract(const Duration(hours: 71)),
          ),
          screen: quietScreen,
          now: baseTime,
        ),
        isNull,
      );
      // Active 14d snooze suppresses
      expect(
        coord.evaluate(
          snapshot: eligibleSnapshot.copyWith(
            reviewSnoozedUntil: baseTime.add(const Duration(days: 1)),
          ),
          screen: quietScreen,
          now: baseTime,
        ),
        isNull,
      );
      // 30d dismiss cooldown & max 2/version
      expect(
        coord.evaluate(
          snapshot: eligibleSnapshot.copyWith(
            reviewDismissedAt: baseTime.subtract(const Duration(days: 29)),
            reviewDismissVersion: '1.0.0',
            reviewDismissCountForVersion: 1,
          ),
          screen: quietScreen,
          now: baseTime,
        ),
        isNull,
      );
      expect(
        coord.evaluate(
          snapshot: eligibleSnapshot.copyWith(
            reviewDismissedAt: baseTime.subtract(const Duration(days: 45)),
            reviewDismissVersion: '1.0.0',
            reviewDismissCountForVersion: 2,
          ),
          screen: quietScreen,
          now: baseTime,
        ),
        isNull,
      );
      // 180d post-submit cooldown
      expect(
        coord.evaluate(
          snapshot: eligibleSnapshot.copyWith(
            reviewSubmittedAt: baseTime.subtract(const Duration(days: 179)),
            reviewSubmittedVersion: '0.9.0',
          ),
          screen: quietScreen,
          now: baseTime,
        ),
        isNull,
      );
      // Permanent opt-out
      expect(
        coord.evaluate(
          snapshot: eligibleSnapshot.copyWith(reviewOptedOut: true),
          screen: quietScreen,
          now: baseTime,
        ),
        isNull,
      );
      // Busy states suppress (keyboard / editor / voice / live room / checkout / modal)
      expect(
        coord.evaluate(
          snapshot: eligibleSnapshot,
          screen: const EngagementScreenContext(
            appVersion: '1.0.0',
            pushStatus: 'subscribed',
            isKeyboardOpen: true,
          ),
          now: baseTime,
        ),
        isNull,
      );
      // Once shown in session, never shows a second prompt
      coord.markShownInSession();
      expect(
        coord.evaluate(
          snapshot: eligibleSnapshot,
          screen: quietScreen,
          now: baseTime,
        ),
        isNull,
      );
    });
  });

  group('AppExperienceReviewSheet store-policy & responsive compliance', () {
    testWidgets(
      'ZERO REVIEW GATING: shows EQUAL Play Store rating & private save buttons for ALL stars 1★..5★',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrap(
            AppExperienceReviewSheet(
              usageSummaryBadge: '2h 14m · 6 trades',
              storeDisplayName: 'Play Store',
              onSubmit: ({
                required int rating,
                required List<String> tags,
                required String comment,
                required bool launchStore,
              }) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('2h 14m · 6 trades'), findsOneWidget);

        // Verify EVERY single star level 1★ through 5★ renders BOTH equal buttons.
        for (var star = 1; star <= 5; star++) {
          await tester.tap(find.byKey(ValueKey<String>('review-star-$star')));
          await tester.pumpAndSettle();

          expect(
            find.byKey(const ValueKey<String>('review-submit-store')),
            findsOneWidget,
            reason: 'Store rating CTA must appear for $star★ (no review gating)',
          );
          expect(
            find.text('Submit & Rate on Play Store'),
            findsOneWidget,
            reason: 'Store rating label must stay equal for $star★',
          );
          expect(
            find.byKey(const ValueKey<String>('review-save-private')),
            findsOneWidget,
            reason: 'Private save CTA must appear for $star★',
          );
        }
      },
    );

    testWidgets(
      'does NOT silently copy review text; copies only on explicit user button tap',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? copiedClipboard;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                final args = call.arguments as Map<dynamic, dynamic>;
                copiedClipboard = args['text']?.toString();
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        await tester.pumpWidget(
          _wrap(
            AppExperienceReviewSheet(
              initialRating: 4,
              initialComment: 'Great journaling speed and calculators.',
              storeDisplayName: 'Play Store',
              onSubmit: ({
                required int rating,
                required List<String> tags,
                required String comment,
                required bool launchStore,
              }) async {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final saveBtn = find.byKey(const ValueKey<String>('review-save-private'));
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        // Clipboard untouched after submit!
        expect(copiedClipboard, isNull);

        // User explicitly taps "Copy review text"
        final copyBtn = find.byKey(const ValueKey<String>('review-copy-text'));
        expect(copyBtn, findsOneWidget);
        await tester.tap(copyBtn);
        await tester.pumpAndSettle();
        expect(copiedClipboard, 'Great journaling speed and calculators.');
      },
    );

    for (final (label, size, scale) in const [
      ('320px narrow mobile', Size(320, 568), 1.0),
      ('390px mobile @ 1.5x text scale', Size(390, 844), 1.5),
      ('768px tablet', Size(768, 1024), 1.0),
      ('740x320 landscape mobile', Size(740, 320), 1.0),
    ]) {
      testWidgets('AppExperienceReviewSheet has no overflow on $label', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrap(
            const AppExperienceReviewSheet(
              initialRating: 5,
              usageSummaryBadge: '2h 10m · 5 trades',
              storeDisplayName: 'Play Store',
            ),
            textScale: scale,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
