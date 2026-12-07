import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/data/app_session.dart';
import 'package:alphajournal/core/widgets/app_scaffold.dart';
import 'package:alphajournal/features/calculators/ui/calculators_screen.dart';
import 'package:alphajournal/features/calculators/ui/position_size_screen.dart';

void main() {
  const mobilePrimary = <AppNavItem>[
    AppNavItem(
      id: 'workspace',
      label: 'Writing Desk',
      icon: Icons.edit_note_outlined,
    ),
    AppNavItem(
      id: 'community',
      label: 'Community',
      icon: Icons.forum_outlined,
    ),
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
    required Widget child,
    String? pageTitle,
    VoidCallback? onBack,
    double textScale = 1.0,
    EdgeInsets padding = EdgeInsets.zero,
  }) {
    return UiApp(
      theme: UiTheme.dark(),
      builder: (_) => MaterialApp(
        builder: (context, inner) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            padding: padding,
          ),
          child: inner!,
        ),
        home: AppShell(
          sections: const <AppNavSection>[
            AppNavSection(title: 'Workspace', items: mobilePrimary),
          ],
          mobilePrimaryItems: mobilePrimary,
          mobileMoreItems: const <AppNavItem>[],
          selectedId: 'calculators',
          pageTitle: pageTitle,
          onBack: onBack,
          onSelect: (_) {},
          child: child,
        ),
      ),
    );
  }

  testWidgets(
    'Opened calculator on mobile uses floating tab shell below global header with zero overlap',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      AppSession.instance.changeTier(AppTier.premium);

      String? subpageTitle;
      VoidCallback? subpageBack;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => buildShell(
            pageTitle: subpageTitle,
            onBack: subpageBack,
            padding: const EdgeInsets.only(top: 44, bottom: 34),
            child: CalculatorsScreen(
              initialCalculatorId: 'position_size',
              initiallyOpened: true,
              onSubpageChanged: (title, icon, onBack) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!context.mounted) return;
                  if (subpageTitle != title || subpageBack != onBack) {
                    setState(() {
                      subpageTitle = title;
                      subpageBack = onBack;
                    });
                  }
                });
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(PositionSizeCalculatorScreen), findsOneWidget);
      expect(find.byType(AppFloatingTabShell), findsOneWidget);
      expect(find.byType(AppPillTabBar), findsOneWidget);

      final Rect headerRect = tester.getRect(
        find.byKey(const ValueKey<String>('app-header-surface')),
      );
      final Rect tabBarRect = tester.getRect(
        find.byKey(const ValueKey<String>('calculator-mobile-tabs')),
      );
      final Rect readoutRect = tester.getRect(find.text('QUANTITY TO TRADE'));

      // Floating pill tab bar must sit cleanly below the floating global header.
      expect(tabBarRect.top, greaterThanOrEqualTo(headerRect.bottom));
      // Scrollable readout content must start cleanly below the floating pill tab bar.
      expect(readoutRect.top, greaterThanOrEqualTo(tabBarRect.bottom));

      // No BackdropFilter inside AppPillTabBar to keep scrolling GPU-smooth.
      expect(
        find.descendant(
          of: find.byType(AppPillTabBar),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );

      // Switching tabs keeps readout below the floating pill tab bar without overflow.
      for (final label in const <String>['Output', 'Visuals', 'Method', 'Inputs']) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        final Rect updatedReadout = tester.getRect(
          find.text('QUANTITY TO TRADE'),
        );
        expect(updatedReadout.top, greaterThanOrEqualTo(tabBarRect.bottom));
      }

      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Opened calculator fits 320px mobile width at 1.5x text scale without overlap or overflow',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      AppSession.instance.changeTier(AppTier.premium);

      await tester.pumpWidget(
        buildShell(
          pageTitle: 'Position Size',
          textScale: 1.5,
          padding: const EdgeInsets.only(top: 24, bottom: 16),
          child: CalculatorsScreen(
            initialCalculatorId: 'position_size',
            initiallyOpened: true,
            onSubpageChanged: (_, _, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Rect headerRect = tester.getRect(
        find.byKey(const ValueKey<String>('app-header-surface')),
      );
      final Rect tabBarRect = tester.getRect(
        find.byKey(const ValueKey<String>('calculator-mobile-tabs')),
      );
      expect(tabBarRect.top, greaterThanOrEqualTo(headerRect.bottom));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Opened calculator on tablet dock shell clears floating global header',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(768, 1024);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      AppSession.instance.changeTier(AppTier.premium);

      await tester.pumpWidget(
        buildShell(
          pageTitle: 'Position Size',
          padding: const EdgeInsets.only(top: 24, bottom: 20),
          child: CalculatorsScreen(
            initialCalculatorId: 'position_size',
            initiallyOpened: true,
            onSubpageChanged: (_, _, _) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Rect headerRect = tester.getRect(
        find.byKey(const ValueKey<String>('app-header-surface')),
      );
      final Rect readoutRect = tester.getRect(find.text('QUANTITY TO TRADE'));
      expect(readoutRect.top, greaterThanOrEqualTo(headerRect.bottom));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'First tap on a calculator in AppScaffold stays open without flashing back to Tools',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      AppSession.instance.changeTier(AppTier.premium);

      await tester.pumpWidget(
        UiApp(
          theme: UiTheme.dark(),
          builder: (_) => const MaterialApp(
            home: AppScaffold(initialDestination: 'workspace'),
          ),
        ),
      );
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();

      // Switch to Calculators from the bottom dock (first visit in session).
      await tester.tap(find.byIcon(Icons.calculate_outlined).last);
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();

      expect(find.text('Tools'), findsOneWidget);
      expect(find.text('Position Size'), findsOneWidget);

      // Single tap must open Position Size AND survive AppScaffold's
      // post-frame _onSubpageChanged setState without remounting back to Tools.
      await tester.tap(find.text('Position Size'));
      await tester.pump();
      expect(find.byType(PositionSizeCalculatorScreen), findsOneWidget);

      await tester.pumpAndSettle();
      expect(find.byType(PositionSizeCalculatorScreen), findsOneWidget);
      expect(find.text('QUANTITY TO TRADE'), findsOneWidget);
      expect(find.text('Tools'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Mobile inputs and calculator fields maintain >= 44dp height and standard UiSize.md sizing',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        UiApp(
          theme: UiTheme.dark(),
          builder: (_) => MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    const UiInput(
                      key: ValueKey<String>('mobile-compact-input'),
                      size: UiSize.sm,
                      density: UiDensity.compact,
                      hintText: 'Compact input',
                    ),
                    const SizedBox(height: 12),
                    UiSelect<String>(
                      key: const ValueKey<String>('mobile-select-input'),
                      value: 'INR',
                      size: UiSize.sm,
                      options: const <UiOption<String>>[
                        UiOption<String>(value: 'INR', label: 'INR'),
                        UiOption<String>(value: 'USD', label: 'USD'),
                      ],
                      onChanged: (_) {},
                    ),
                    const SizedBox(height: 12),
                    AppCalcNumberField(
                      key: const ValueKey<String>('calc-number-field'),
                      label: 'Account capital',
                      value: 100000,
                      prefix: '₹',
                      onChanged: (_) {},
                    ),
                    const SizedBox(height: 12),
                    AppCalculatorFilterBlock(
                      query: '',
                      onQueryChanged: (_) {},
                      category: null,
                      onCategoryChanged: (_) {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester
            .getSize(find.byKey(const ValueKey<String>('mobile-compact-input')))
            .height,
        greaterThanOrEqualTo(44.0),
      );
      expect(
        tester
            .getSize(find.byKey(const ValueKey<String>('mobile-select-input')))
            .height,
        greaterThanOrEqualTo(44.0),
      );

      final UiInput calcInput = tester.widget<UiInput>(
        find.descendant(
          of: find.byKey(const ValueKey<String>('calc-number-field')),
          matching: find.byType(UiInput),
        ),
      );
      expect(calcInput.size, UiSize.md);
      expect(calcInput.density, UiDensity.comfortable);
      expect(
        tester
            .getSize(
              find.descendant(
                of: find.byKey(const ValueKey<String>('calc-number-field')),
                matching: find.byType(UiInput),
              ),
            )
            .height,
        greaterThanOrEqualTo(44.0),
      );

      final UiInput filterSearch = tester.widget<UiInput>(
        find.byKey(const ValueKey<String>('calculator_tool_search')),
      );
      expect(filterSearch.size, UiSize.md);
      expect(filterSearch.density, UiDensity.comfortable);
      expect(
        tester
            .getSize(
              find.byKey(const ValueKey<String>('calculator_tool_search')),
            )
            .height,
        greaterThanOrEqualTo(44.0),
      );

      expect(tester.takeException(), isNull);
    },
  );
}
