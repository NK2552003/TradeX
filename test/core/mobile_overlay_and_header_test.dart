import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/widgets/app_notifications_overlay.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/views/community_follow_view.dart';
import 'package:alphajournal/features/settings/presentation/widgets/settings_side_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const Size mobileSize = Size(390, 844);

  void configureMobileViewport(WidgetTester tester) {
    tester.view.physicalSize = mobileSize;
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 47, bottom: 34);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPadding();
      tester.view.resetViewPadding();
    });
  }

  testWidgets(
    'showSettingsSideSheet attaches flush to bottom edge on mobile screens',
    (WidgetTester tester) async {
      configureMobileViewport(tester);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => UiButton(
                label: 'Open Sheet',
                onPressed: () {
                  showSettingsSideSheet<void>(
                    context,
                    title: 'Overview of Intel Corporation (INTC)',
                    showHeader: false,
                    child: const Center(child: Text('Note Body')),
                  );
                },
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Sheet'));
      await tester.pumpAndSettle();

      final Finder sheetFinder = find.byKey(
        const ValueKey<String>('settings-side-sheet-surface'),
      );
      expect(sheetFinder, findsOneWidget);
      final Rect rect = tester.getRect(sheetFinder);
      expect(rect.bottom, closeTo(mobileSize.height, 0.5));
      expect(rect.left, closeTo(0.0, 0.5));
      expect(rect.right, closeTo(mobileSize.width, 0.5));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('UiDrawer.show attaches flush to bottom edge on mobile screens', (
    WidgetTester tester,
  ) async {
    configureMobileViewport(tester);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => UiButton(
              label: 'Open Drawer',
              onPressed: () {
                UiDrawer.show<void>(
                  context,
                  title: 'Inspector',
                  child: const Text('Drawer Content'),
                );
              },
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Drawer'));
    await tester.pumpAndSettle();

    final Finder drawerFinder = find.byKey(const ValueKey('ui-drawer-surface'));
    expect(drawerFinder, findsOneWidget);
    final Rect rect = tester.getRect(drawerFinder);
    expect(rect.bottom, closeTo(mobileSize.height, 0.5));
    expect(rect.left, closeTo(0.0, 0.5));
    expect(rect.right, closeTo(mobileSize.width, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('UiDialog.show attaches flush to bottom edge on mobile screens', (
    WidgetTester tester,
  ) async {
    configureMobileViewport(tester);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => UiButton(
              label: 'Open Dialog',
              onPressed: () {
                UiDialog.show<void>(
                  context,
                  child: const UiDialog(
                    title: 'Confirm Action',
                    description: 'Mobile sheet should sit flush at the bottom.',
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Dialog'));
    await tester.pumpAndSettle();

    final Finder dialogFinder = find.byKey(const ValueKey('ui-dialog-surface'));
    expect(dialogFinder, findsOneWidget);
    final Rect rect = tester.getRect(dialogFinder);
    expect(rect.bottom, closeTo(mobileSize.height, 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'AppNotificationsOverlay attaches flush to bottom edge on mobile screens',
    (WidgetTester tester) async {
      configureMobileViewport(tester);
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final CommunityRepository repo = CommunityRepository();
      addTearDown(repo.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => UiButton(
                label: 'Open Notifications',
                onPressed: () {
                  AppNotificationsOverlay.show(context, repository: repo);
                },
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Notifications'));
      await tester.pumpAndSettle();

      final Finder overlayFinder = find.byKey(
        const ValueKey<String>('app-notifications-overlay-surface'),
      );
      expect(overlayFinder, findsOneWidget);
      final Rect rect = tester.getRect(overlayFinder);
      expect(rect.bottom, closeTo(mobileSize.height, 0.5));
      expect(rect.left, closeTo(0.0, 0.5));
      expect(rect.right, closeTo(mobileSize.width, 0.5));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'UiHeader centers stacked action icons horizontally on mobile screens',
    (WidgetTester tester) async {
      configureMobileViewport(tester);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: UiHeader(
                key: const ValueKey<String>('mobile-detail-header'),
                title: 'Overview of Intel Corporation (INTC)',
                leading: UiIconButton(
                  icon: Icons.arrow_back_rounded,
                  tooltip: 'Back',
                  onPressed: () {},
                ),
                actions: <Widget>[
                  UiIconButton(
                    key: const ValueKey<String>('header-action-0'),
                    icon: Icons.auto_awesome_outlined,
                    tooltip: 'AI',
                    onPressed: () {},
                  ),
                  UiIconButton(
                    key: const ValueKey<String>('header-action-1'),
                    icon: Icons.bookmark_border_rounded,
                    tooltip: 'Save',
                    onPressed: () {},
                  ),
                  UiIconButton(
                    key: const ValueKey<String>('header-action-2'),
                    icon: Icons.share_outlined,
                    tooltip: 'Share',
                    onPressed: () {},
                  ),
                  UiIconButton(
                    key: const ValueKey<String>('header-action-3'),
                    icon: Icons.public_rounded,
                    tooltip: 'Publish',
                    onPressed: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Rect headerRect = tester.getRect(
        find.byKey(const ValueKey<String>('mobile-detail-header')),
      );
      final Rect firstActionRect = tester.getRect(
        find.byKey(const ValueKey<String>('header-action-0')),
      );
      final Rect lastActionRect = tester.getRect(
        find.byKey(const ValueKey<String>('header-action-3')),
      );
      final double actionsCenterX =
          (firstActionRect.left + lastActionRect.right) / 2.0;

      expect(actionsCenterX, closeTo(headerRect.center.dx, 1.5));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('CommunityFollowView omits Refreshing network banner text', (
    WidgetTester tester,
  ) async {
    configureMobileViewport(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final CommunityRepository repo = CommunityRepository();
    addTearDown(repo.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CommunityFollowView(repository: repo)),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Refreshing network'), findsNothing);

    await tester.pumpAndSettle();
    expect(find.textContaining('Refreshing network'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'AppNotificationsOverlay follows Appearance zoom, text size, and NotoSans font on mobile',
    (WidgetTester tester) async {
      configureMobileViewport(tester);
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final CommunityRepository repo = CommunityRepository()
        ..setNotificationsForTesting(<CommunityNotificationItem>[
          CommunityNotificationItem(
            id: 'notif-font-1',
            actor: const CommunityAuthor(
              id: 'author-1',
              handle: 'meera_fx',
              displayName: 'Meera Shah',
              userRole: UserRole.customer,
            ),
            type: CommunityNotificationType.liveRoomStarted,
            title: 'Meera is LIVE',
            body: 'NIFTY breakout tape reading',
            postSnippet: 'Watching 24,800 spot reclaim with volume confirmation.',
            createdAt: DateTime.now().subtract(const Duration(minutes: 4)),
            read: false,
          ),
        ]);
      addTearDown(repo.dispose);

      final UiTheme zoomedDark = UiTheme.dark().copyWith(
        zoom: AppZoom.extraLarge.factor,
      );
      final TextScaler expectedScaler = AppTextSize.extraLarge.resolve(
        TextScaler.noScaling,
      );

      await tester.pumpWidget(
        UiApp(
          theme: zoomedDark,
          builder: (BuildContext context) => MaterialApp(
            theme: zoomedDark.toThemeData(),
            builder: (BuildContext context, Widget? child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: expectedScaler),
              child: child ?? const SizedBox.shrink(),
            ),
            home: Scaffold(
              body: Builder(
                builder: (BuildContext context) => UiButton(
                  label: 'Open Notifications',
                  onPressed: () {
                    AppNotificationsOverlay.show(context, repository: repo);
                  },
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Notifications'));
      await tester.pumpAndSettle();

      final Finder headerFinder = find.text('Notifications');
      expect(headerFinder, findsOneWidget);
      final Text headerText = tester.widget<Text>(headerFinder);
      expect(headerText.style?.fontFamily, 'NotoSans');
      expect(
        headerText.style?.fontSize,
        closeTo(17 * AppZoom.extraLarge.factor, 0.05),
      );

      final Finder bucketFinder = find.text('NEW');
      expect(bucketFinder, findsOneWidget);
      final Text bucketText = tester.widget<Text>(bucketFinder);
      expect(bucketText.style?.fontFamily, 'NotoSans');
      expect(
        bucketText.style?.fontSize,
        closeTo(11 * AppZoom.extraLarge.factor, 0.05),
      );

      final Finder tileBodyFinder = find.textContaining(
        'NIFTY breakout tape reading',
      );
      expect(tileBodyFinder, findsOneWidget);
      final Text tileRichText = tester.widget<Text>(tileBodyFinder);
      expect(tileRichText.textSpan?.style?.fontFamily, 'NotoSans');
      expect(
        tileRichText.textSpan?.style?.fontSize,
        closeTo(13.5 * AppZoom.extraLarge.factor, 0.05),
      );

      // Verify DefaultTextStyle and MediaQuery textScaler inside the dialog overlay.
      final Element overlayElement = tester.element(headerFinder);
      expect(DefaultTextStyle.of(overlayElement).style.fontFamily, 'NotoSans');
      expect(
        DefaultTextStyle.of(overlayElement).style.decoration,
        TextDecoration.none,
      );
      expect(
        MediaQuery.textScalerOf(overlayElement).scale(14),
        closeTo(14 * AppTextSize.extraLarge.factor!, 0.01),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AppLiveNotificationBanner and AppCompactBottomSheet inherit Appearance zoom and NotoSans font on mobile',
    (WidgetTester tester) async {
      configureMobileViewport(tester);

      final UiTheme zoomedLight = UiTheme.light().copyWith(
        zoom: AppZoom.large.factor,
      );
      final TextScaler expectedScaler = AppTextSize.large.resolve(
        TextScaler.noScaling,
      );
      final CommunityNotificationItem liveItem = CommunityNotificationItem(
        id: 'live-banner-font-1',
        type: CommunityNotificationType.priceAlert,
        title: 'Price Alert: RELIANCE',
        body: 'Crossed above 3,020.00 on high volume',
        createdAt: DateTime.now(),
      );

      await tester.pumpWidget(
        UiApp(
          theme: zoomedLight,
          builder: (BuildContext context) => MaterialApp(
            theme: zoomedLight.toThemeData(),
            builder: (BuildContext context, Widget? child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: expectedScaler),
              child: child ?? const SizedBox.shrink(),
            ),
            home: Scaffold(
              body: Builder(
                builder: (BuildContext context) => Column(
                  children: <Widget>[
                    AppLiveNotificationBanner(
                      item: liveItem,
                      onTap: () {},
                      onDismiss: () {},
                    ),
                    UiButton(
                      label: 'Open Sheet',
                      onPressed: () {
                        AppCompactBottomSheet.show<void>(
                          context,
                          builder: (_) => const AppCompactBottomSheet(
                            title: 'Alert Controls',
                            child: Text('Customize alerts'),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      final Text bannerTitle = tester.widget<Text>(
        find.text('Price Alert: RELIANCE'),
      );
      expect(bannerTitle.style?.fontFamily, 'NotoSans');
      expect(
        bannerTitle.style?.fontSize,
        closeTo(13.5 * AppZoom.large.factor, 0.05),
      );

      await tester.tap(find.text('Open Sheet'));
      await tester.pumpAndSettle();

      final Finder sheetTitleFinder = find.text('Alert Controls');
      expect(sheetTitleFinder, findsOneWidget);
      final Text sheetTitle = tester.widget<Text>(sheetTitleFinder);
      expect(sheetTitle.style?.fontFamily, 'NotoSans');
      expect(
        sheetTitle.style?.fontSize,
        closeTo(16 * AppZoom.large.factor, 0.05),
      );
      expect(
        DefaultTextStyle.of(
          tester.element(find.text('Customize alerts')),
        ).style.fontFamily,
        'NotoSans',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AppNotificationsOverlay floats with outer padding and smooth fade-in / fade-out on desktop',
    (WidgetTester tester) async {
      const Size desktopSize = Size(1440, 900);
      tester.view.physicalSize = desktopSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final CommunityRepository repo = CommunityRepository(autoFetch: false);
      addTearDown(repo.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => UiButton(
                label: 'Open Notifications',
                onPressed: () {
                  AppNotificationsOverlay.show(context, repository: repo);
                },
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Notifications'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));

      final Finder overlayFinder = find.byKey(
        const ValueKey<String>('app-notifications-overlay-surface'),
      );
      expect(overlayFinder, findsOneWidget);

      // Mid-entrance: smooth FadeTransition should be animating in (< 1.0).
      final FadeTransition enterFade = tester.widget<FadeTransition>(
        find.ancestor(of: overlayFinder, matching: find.byType(FadeTransition)).first,
      );
      expect(enterFade.opacity.value, greaterThan(0.0));
      expect(enterFade.opacity.value, lessThan(1.0));

      await tester.pumpAndSettle();
      expect(enterFade.opacity.value, closeTo(1.0, 0.001));

      // Floating outer padding on top, right, and bottom edges on desktop.
      final Rect rect = tester.getRect(overlayFinder);
      expect(rect.top, greaterThanOrEqualTo(12.0));
      expect(rect.right, lessThanOrEqualTo(desktopSize.width - 12.0));
      expect(rect.bottom, lessThanOrEqualTo(desktopSize.height - 12.0));

      final UiCard card = tester.widget<UiCard>(overlayFinder);
      expect(card.borderRadius, isNotNull);

      // Click outside (barrier) -> smooth fade-out animation before removal.
      await tester.tapAt(const Offset(100, 200));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(overlayFinder, findsOneWidget);
      final FadeTransition exitFade = tester.widget<FadeTransition>(
        find.ancestor(of: overlayFinder, matching: find.byType(FadeTransition)).first,
      );
      expect(exitFade.opacity.value, lessThan(1.0));
      expect(exitFade.opacity.value, greaterThan(0.0));

      await tester.pumpAndSettle();
      expect(overlayFinder, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AppLiveNotificationBanner floats in the top-right corner on desktop and tablet, centered on phones',
    (WidgetTester tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1.0;
      final CommunityNotificationItem item = CommunityNotificationItem(
        id: 'live-banner-pos-1',
        type: CommunityNotificationType.priceAlert,
        title: 'Alex liked your post',
        body: 'Counts should now be live',
        createdAt: DateTime.now(),
      );

      Widget host() => UiApp(
        theme: UiTheme.light(),
        builder: (BuildContext context) => MaterialApp(
          home: Scaffold(
            body: AppLiveNotificationBanner(
              item: item,
              onTap: () {},
              onDismiss: () {},
            ),
          ),
        ),
      );

      for (final Size size in const <Size>[Size(1440, 900), Size(820, 1180)]) {
        tester.view.physicalSize = size;
        await tester.pumpWidget(host());
        await tester.pump(const Duration(milliseconds: 400));
        final Rect rect = tester.getRect(find.byType(ClipRRect).first);
        expect(rect.right, greaterThan(size.width - 40), reason: '$size');
        expect(rect.right, lessThanOrEqualTo(size.width - 8), reason: '$size');
        expect(rect.left, greaterThan(size.width * 0.4), reason: '$size');
        await tester.pumpWidget(const SizedBox.shrink());
      }

      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpWidget(host());
      await tester.pump(const Duration(milliseconds: 400));
      final Rect phone = tester.getRect(find.byType(ClipRRect).first);
      expect((phone.center.dx - 195).abs(), lessThan(8));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
}
