import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrapApp(
  Widget child, {
  ThemeMode mode = ThemeMode.dark,
  double textScale = 1.0,
}) {
  return MaterialApp(
    themeMode: mode,
    theme: ThemeData.light(useMaterial3: true),
    darkTheme: ThemeData.dark(useMaterial3: true),
    home: MediaQuery(
      data: MediaQueryData(
        size: const Size(1280, 800),
        textScaler: TextScaler.linear(textScale),
      ),
      child: Builder(
        builder: (BuildContext context) {
          final Size viewSize = View.of(context).physicalSize /
              View.of(context).devicePixelRatio;
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(
              size: viewSize,
              textScaler: TextScaler.linear(textScale),
            ),
            child: Scaffold(
              body: SafeArea(child: child),
            ),
          );
        },
      ),
    ),
  );
}

void main() {
  group('UiSelect dropdown arrow spacing', () {
    testWidgets(
      'right-anchors chevron away from short label inside bounded pill',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapApp(
            Padding(
              padding: const EdgeInsets.all(24),
              child: Wrap(
                spacing: 8,
                children: <Widget>[
                  UiSelect<String>(
                    value: 'hot',
                    minWidth: 148,
                    size: UiSize.sm,
                    leadingIcon: Icons.swap_vert_rounded,
                    options: const <UiOption<String>>[
                      UiOption<String>(value: 'hot', label: 'Hot'),
                      UiOption<String>(value: 'recent', label: 'Recent'),
                    ],
                    onChanged: (_) {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Rect selectRect = tester.getRect(find.byType(UiSelect<String>));
        final Rect textRect = tester.getRect(find.text('Hot'));
        final Rect arrowRect = tester.getRect(
          find.descendant(
            of: find.byType(UiSelect<String>),
            matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
          ),
        );

        // Chevron is anchored cleanly near the trailing edge, never cramped
        // right next to the short "Hot" label.
        expect(arrowRect.left - textRect.right, greaterThanOrEqualTo(24.0));
        expect(selectRect.right - arrowRect.right, lessThanOrEqualTo(24.0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'renders safely inside unbounded horizontal SingleChildScrollView',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapApp(
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  UiSelect<String>(
                    value: 'hot',
                    minWidth: 148,
                    size: UiSize.sm,
                    leadingIcon: Icons.swap_vert_rounded,
                    options: const <UiOption<String>>[
                      UiOption<String>(value: 'hot', label: 'Hot'),
                      UiOption<String>(value: 'top', label: 'Top'),
                    ],
                    onChanged: (_) {},
                  ),
                  const SizedBox(width: 8),
                  UiSelectNative<String>(
                    value: 'opt1',
                    options: const <UiOption<String>>[
                      UiOption<String>(value: 'opt1', label: 'All'),
                      UiOption<String>(value: 'opt2', label: 'Unread'),
                    ],
                    onChanged: (_) {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Rect textRect = tester.getRect(find.text('Hot'));
        final Rect arrowRect = tester.getRect(
          find.descendant(
            of: find.byType(UiSelect<String>),
            matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
          ),
        );
        expect(arrowRect.left - textRect.right, greaterThanOrEqualTo(12.0));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('UiCallout responsive alert redesign', () {
    testWidgets(
      'desktop wide aligns action button on the right in a single row',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        int retryCount = 0;
        int closeCount = 0;

        await tester.pumpWidget(
          _wrapApp(
            Padding(
              padding: const EdgeInsets.all(24),
              child: UiCallout(
                title: 'Sync notice',
                message: 'Could not load discussions right now.',
                intent: UiIntent.warning,
                action: UiButton(
                  label: 'Retry',
                  size: UiSize.xs,
                  variant: UiVariant.outline,
                  onPressed: () => retryCount++,
                ),
                onClose: () => closeCount++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Rect calloutRect = tester.getRect(find.byType(UiCallout));
        final Rect msgRect = tester.getRect(
          find.text('Could not load discussions right now.'),
        );
        final Finder retryFinder = find.widgetWithText(UiButton, 'Retry');
        final Rect retryRect = tester.getRect(retryFinder);

        // Right-aligned beside the copy on desktop, not dropped below or stretched.
        expect(retryRect.left, greaterThan(msgRect.left));
        expect(retryRect.top, lessThan(msgRect.bottom));
        expect(retryRect.width, lessThan(calloutRect.width * 0.35));

        await tester.tap(retryFinder);
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();
        expect(retryCount, 1);
        expect(closeCount, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'narrow desktop drawer (<460dp) stacks full-width action cleanly below text',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapApp(
            Align(
              alignment: Alignment.topRight,
              child: SizedBox(
                width: 400,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: UiCallout(
                    title: 'Turn on web push notifications',
                    message:
                        'Get instant alerts from followed traders, live rooms, and price targets.',
                    intent: UiIntent.info,
                    onClose: () {},
                    action: UiButton(
                      label: 'Enable',
                      size: UiSize.sm,
                      variant: UiVariant.primary,
                      rounded: true,
                      onPressed: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Rect calloutRect = tester.getRect(find.byType(UiCallout));
        final Rect msgRect = tester.getRect(
          find.textContaining('Get instant alerts'),
        );
        final Rect enableRect = tester.getRect(
          find.widgetWithText(UiButton, 'Enable'),
        );
        final Rect closeRect = tester.getRect(find.byIcon(Icons.close_rounded));

        expect(enableRect.top, greaterThanOrEqualTo(msgRect.bottom));
        expect(enableRect.width, greaterThanOrEqualTo(calloutRect.width - 48));
        expect(closeRect.top, lessThan(enableRect.top));
        expect(tester.takeException(), isNull);
      },
    );

    for (final Size viewport in const <Size>[Size(390, 844), Size(320, 844)]) {
      testWidgets(
        'mobile ${viewport.width.toInt()}px stacks full-width >=44dp button without overflow',
        (WidgetTester tester) async {
          tester.view.physicalSize = viewport;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            _wrapApp(
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    UiCallout(
                      title: 'Sync notice',
                      message: 'Could not load discussions right now.',
                      intent: UiIntent.warning,
                      onClose: () {},
                      action: UiButton(
                        label: 'Retry',
                        size: UiSize.xs,
                        variant: UiVariant.outline,
                        onPressed: () {},
                      ),
                    ),
                    const SizedBox(height: 16),
                    UiCallout(
                      title: 'Your draft is safe',
                      message: 'Could not reach server.',
                      intent: UiIntent.danger,
                      action: Wrap(
                        spacing: 8,
                        children: <Widget>[
                          UiButton(
                            label: 'Save again',
                            size: UiSize.sm,
                            onPressed: () {},
                          ),
                          UiButton(
                            label: 'Load saved',
                            variant: UiVariant.outline,
                            size: UiSize.sm,
                            onPressed: () {},
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              textScale: 1.15,
            ),
          );
          await tester.pumpAndSettle();

          final Finder firstCallout = find.byType(UiCallout).first;
          final Rect calloutRect = tester.getRect(firstCallout);
          final Rect msgRect = tester.getRect(
            find.text('Could not load discussions right now.'),
          );
          final Rect retryRect = tester.getRect(
            find.widgetWithText(UiButton, 'Retry'),
          );

          expect(retryRect.top, greaterThanOrEqualTo(msgRect.bottom));
          expect(retryRect.width, greaterThanOrEqualTo(calloutRect.width - 48));
          expect(retryRect.height, greaterThanOrEqualTo(44.0));

          final Rect saveRect = tester.getRect(
            find.widgetWithText(UiButton, 'Save again'),
          );
          final Rect loadRect = tester.getRect(
            find.widgetWithText(UiButton, 'Load saved'),
          );
          expect(saveRect.height, greaterThanOrEqualTo(44.0));
          expect(loadRect.height, greaterThanOrEqualTo(44.0));
          expect(loadRect.top, greaterThanOrEqualTo(saveRect.bottom));
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'works cleanly inside IntrinsicHeight card grid rows',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapApp(
            Padding(
              padding: const EdgeInsets.all(24),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Expanded(
                      child: UiCallout(
                        title: 'No trades filed yet',
                        message:
                            'File a journal entry under this playbook to populate metrics.',
                        intent: UiIntent.info,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: UiCallout(
                        title: 'Sync notice',
                        message: 'Could not sync right now.',
                        intent: UiIntent.warning,
                        action: UiButton(
                          label: 'Retry',
                          variant: UiVariant.outline,
                          onPressed: () {},
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('No trades filed yet'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('UiToast and AppLiveNotificationBanner responsive actions', () {
    testWidgets(
      'UiToast aligns action on right on desktop and full-width >=44dp on mobile',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final UiToastData toastData = UiToastData(
          title: 'Connection restored',
          message: 'Your trades are syncing again.',
          intent: UiIntent.success,
          actionLabel: 'View',
          onAction: () {},
        );

        await tester.pumpWidget(
          _wrapApp(
            Center(
              child: UiToast(data: toastData, onDismiss: () {}),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Rect desktopMsgRect = tester.getRect(
          find.text('Your trades are syncing again.'),
        );
        final Rect desktopBtnRect = tester.getRect(find.text('View'));
        expect(desktopBtnRect.left, greaterThan(desktopMsgRect.left));
        expect(desktopBtnRect.top, lessThan(desktopMsgRect.bottom));
        expect(tester.takeException(), isNull);

        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpWidget(
          _wrapApp(
            Padding(
              padding: const EdgeInsets.all(16),
              child: UiToast(data: toastData, onDismiss: () {}),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Rect mobileCardRect = tester.getRect(find.byType(UiToast));
        final Rect mobileMsgRect = tester.getRect(
          find.text('Your trades are syncing again.'),
        );
        final Rect mobileBtnRect = tester.getRect(
          find.ancestor(
            of: find.text('View'),
            matching: find.byType(AnimatedContainer),
          ),
        );
        expect(mobileBtnRect.top, greaterThanOrEqualTo(mobileMsgRect.bottom));
        expect(
          mobileBtnRect.width,
          greaterThanOrEqualTo(mobileCardRect.width - 48),
        );
        expect(mobileBtnRect.height, greaterThanOrEqualTo(44.0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'AppLiveNotificationBanner aligns action right on desktop and full-width on mobile',
      (WidgetTester tester) async {
        final CommunityNotificationItem item = CommunityNotificationItem(
          id: 'notif-1',
          type: CommunityNotificationType.discussionReply,
          createdAt: DateTime(2026, 12, 7, 10, 0),
          title: 'New reply in NVDA Setup',
          body: 'Trader shared updated risk-reward levels.',
        );

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapApp(
            AppLiveNotificationBanner(
              item: item,
              actionLabel: 'Open',
              onAction: () {},
              onTap: () {},
              onDismiss: () {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 350));

        final Rect desktopBodyRect = tester.getRect(
          find.text('Trader shared updated risk-reward levels.'),
        );
        final Rect desktopBtnRect = tester.getRect(
          find.widgetWithText(UiButton, 'Open'),
        );
        expect(desktopBtnRect.left, greaterThan(desktopBodyRect.left));
        expect(desktopBtnRect.top, lessThan(desktopBodyRect.bottom));
        expect(tester.takeException(), isNull);

        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpWidget(
          _wrapApp(
            AppLiveNotificationBanner(
              key: const ValueKey<String>('mobile-live-banner'),
              item: item,
              actionLabel: 'Open',
              onAction: () {},
              onTap: () {},
              onDismiss: () {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 350));

        final Rect mobileBodyRect = tester.getRect(
          find.text('Trader shared updated risk-reward levels.'),
        );
        final Rect mobileBtnRect = tester.getRect(
          find.widgetWithText(UiButton, 'Open'),
        );
        expect(mobileBtnRect.top, greaterThanOrEqualTo(mobileBodyRect.bottom));
        expect(mobileBtnRect.height, greaterThanOrEqualTo(44.0));
        expect(mobileBtnRect.width, greaterThanOrEqualTo(300.0));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
