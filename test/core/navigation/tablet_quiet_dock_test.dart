import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quiet_dock/quiet_dock.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';

void main() {
  const List<AppNavItem> navItems = <AppNavItem>[
    AppNavItem(
      id: 'workspace',
      label: 'Desk',
      icon: Icons.edit_note_outlined,
      selectedIcon: Icons.edit_note_rounded,
      subItems: <AppNavItem>[
        AppNavItem(
          id: 'journal',
          label: 'Journal',
          icon: Icons.candlestick_chart_outlined,
        ),
        AppNavItem(
          id: 'notes',
          label: 'Notes',
          icon: Icons.description_outlined,
        ),
      ],
    ),
    AppNavItem(
      id: 'journal',
      label: 'Journal',
      icon: Icons.candlestick_chart_outlined,
      selectedIcon: Icons.candlestick_chart_rounded,
    ),
    AppNavItem(
      id: 'community',
      label: 'Community',
      icon: Icons.forum_outlined,
      selectedIcon: Icons.forum_rounded,
    ),
    AppNavItem(
      id: 'market',
      label: 'Markets',
      icon: Icons.insights_outlined,
      selectedIcon: Icons.insights_rounded,
    ),
  ];

  const List<AppNavItem> moreItems = <AppNavItem>[
    AppNavItem(
      id: 'calculators',
      label: 'Calculators',
      icon: Icons.calculate_outlined,
    ),
    AppNavItem(
      id: 'settings',
      label: 'Settings',
      icon: Icons.settings_outlined,
    ),
  ];

  Widget buildShell({
    required ValueChanged<double> onBottomClearance,
    String selectedId = 'workspace',
  }) {
    return UiApp(
      theme: UiTheme.dark(),
      builder: (_) => MaterialApp(
        home: AppShell(
          sections: const <AppNavSection>[
            AppNavSection(title: 'Main', items: navItems),
          ],
          mobilePrimaryItems: navItems,
          mobileMoreItems: moreItems,
          selectedId: selectedId,
          onSelect: (_) {},
          onSearch: () {},
          onNotifications: () {},
          child: Builder(
            builder: (BuildContext context) {
              onBottomClearance(AppMobileDockMetrics.bottomClearance(context));
              return const Center(child: Text('Workspace body'));
            },
          ),
        ),
      ),
    );
  }

  for (final Size tabletSize in const <Size>[
    Size(768, 1024),
    Size(834, 1194),
    Size(1024, 768),
  ]) {
    testWidgets(
      'AppShell renders QuietDock instead of sidebar on tablet ${tabletSize.width.toInt()}x${tabletSize.height.toInt()}',
      (WidgetTester tester) async {
        tester.view.physicalSize = tabletSize;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        double clearance = -1;
        await tester.pumpWidget(
          buildShell(onBottomClearance: (v) => clearance = v),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AppQuietDockScaffold), findsOneWidget);
        expect(find.byType(QuietDock), findsOneWidget);
        expect(find.byType(AppSidebar), findsNothing);
        expect(find.byTooltip('Toggle sidebar'), findsNothing);
        expect(clearance, greaterThan(0));
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'AppShell renders desktop sidebar (not QuietDock) above 1024px',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      double clearance = -1;
      await tester.pumpWidget(
        buildShell(onBottomClearance: (v) => clearance = v),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AppSidebar), findsOneWidget);
      expect(find.byType(AppQuietDockScaffold), findsNothing);
      expect(find.byType(QuietDock), findsNothing);
      expect(find.byTooltip('Toggle sidebar'), findsOneWidget);
      expect(clearance, equals(0));
      expect(tester.takeException(), isNull);
    },
  );
}
