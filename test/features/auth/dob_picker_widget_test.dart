import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/features/auth/presentation/pages/oauth_legal_onboarding_page.dart';
import 'package:alphajournal/features/auth/presentation/pages/signup_page.dart';

Widget _wrapTest(Widget child) {
  return UiThemeScope(
    theme: UiTheme.dark(),
    child: MaterialApp(home: child),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets(
    'SignupPage DOB field supports both manual entry and right-side calendar picker on mobile width',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapTest(
          SignupPage(
            onSignupSuccess: (_, _, {requiresVerification = false}) {},
            onNavigateToLogin: (_) {},
            onNavigateBack: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Finder dobInput = find.byKey(const ValueKey<String>('signup-dob-input'));
      final Finder calendarButton = find.byKey(
        const ValueKey<String>('signup-dob-calendar-button'),
      );

      await tester.drag(find.byType(SingleChildScrollView).first, const Offset(0, -250));
      await tester.pumpAndSettle();

      expect(dobInput, findsOneWidget);
      expect(calendarButton, findsOneWidget);

      // Manual entry works cleanly
      await tester.enterText(dobInput, '15/08/1998');
      await tester.pump();
      expect(find.text('15/08/1998'), findsOneWidget);

      // Tapping right-side calendar icon opens DatePicker dialog
      await tester.tap(calendarButton);
      await tester.pumpAndSettle();
      expect(find.text('Select Date of Birth (18+ required)'), findsOneWidget);

      // Dismiss picker
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'OAuthLegalOnboardingPage DOB field displays right-side calendar picker button',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapTest(
          OAuthLegalOnboardingPage(
            userId: 'usr_dob_picker_test',
            email: 'trader@alphajournal.in',
            displayName: 'Trader',
            onCompleted: () {},
            onSignOut: () async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Finder calendarButton = find.byKey(
        const ValueKey<String>('oauth-onboarding-dob-calendar-button'),
      );
      expect(calendarButton, findsOneWidget);

      await tester.tap(calendarButton);
      await tester.pumpAndSettle();
      expect(find.text('Select Date of Birth (18+ required)'), findsOneWidget);
    },
  );
}
