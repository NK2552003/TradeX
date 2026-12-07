import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/auth/data/repositories/auth_repository.dart';
import 'package:alphajournal/features/auth/data/services/supabase_auth_backend_service.dart';
import 'package:alphajournal/features/auth/models/affiliate_profile_model.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/auth/models/user_profile_model.dart';
import 'package:alphajournal/features/auth/presentation/pages/login_page.dart';
import 'package:alphajournal/features/auth/presentation/pages/signup_page.dart';

class _FakeCapacityAuthRepository extends AuthRepository {
  _FakeCapacityAuthRepository({
    required this.status,
  });

  SignupCapacityStatus status;
  int statusCalls = 0;
  int profileCountCalls = 0;

  @override
  Future<SignupCapacityStatus> getSignupCapacityStatus({
    bool forceRefresh = false,
  }) async {
    statusCalls += 1;
    return status;
  }

  @override
  Future<bool> isSignupOpen() async => status.isOpen;

  @override
  Future<int> getRegisteredUserCount() async {
    profileCountCalls += 1;
    return 0;
  }

  @override
  Future<AuthResult> signUp({
    required UserRole role,
    required String handle,
    required String email,
    required String password,
    bool acceptedTerms = false,
    bool acceptedPrivacyPolicy = false,
    String? termsVersion,
    String? privacyPolicyVersion,
    DateTime? dateOfBirth,
    String? referralCode,
    String? adminKey,
  }) async {
    return AuthResult.failure(
      AuthRepository.capacityReachedMessage(status.cap),
      errorCode: AuthRepository.signupCapacityErrorCode,
    );
  }

  @override
  Future<AuthResult> signIn({
    required UserRole role,
    required String emailOrHandle,
    required String password,
    String? adminKey,
  }) async => AuthResult.failure('invalid');

  @override
  Future<AuthResult> resetPassword(String email) async =>
      AuthResult.failure('unused');

  @override
  Future<UserProfileModel?> getProfile(String userId) async => null;

  @override
  Future<AffiliateProfileModel?> getAffiliateProfile(
    String affiliateId,
  ) async => null;

  @override
  Future<void> signOut() async {}
}

Widget _wrapUi(Widget child) {
  return UiApp(
    theme: UiTheme.dark(),
    builder: (_) => MaterialApp(
      home: UiToastScope(child: child),
    ),
  );
}

void main() {
  group('Registration capacity (1,000 cap & RPC status)', () {
    test('maxRegisteredUsersCap is 1000 and formats cleanly', () {
      expect(AuthRepository.maxRegisteredUsersCap, 1000);
      expect(AuthRepository.formatCapacityCount(1000), '1,000');
      expect(AuthRepository.formatCapacityCount(1000000), '1,000,000');
      expect(
        AuthRepository.closedRegistrationButtonLabel(1000),
        'Registration Closed (1,000/1,000 Full)',
      );
      expect(
        AuthRepository.capacityReachedMessage(1000),
        contains('1,000 users'),
      );
    });

    test('SignupCapacityStatus.tryParse handles map and list RPC payloads', () {
      expect(
        SignupCapacityStatus.tryParse(const {'is_open': true, 'cap': 1000}),
        const SignupCapacityStatus(isOpen: true, cap: 1000),
      );
      expect(
        SignupCapacityStatus.tryParse(const [
          {'is_open': false, 'cap': 1000},
        ]),
        const SignupCapacityStatus(isOpen: false, cap: 1000),
      );
      expect(SignupCapacityStatus.tryParse(const {'cap': 1000}), isNull);
      expect(SignupCapacityStatus.tryParse(null), isNull);
    });

    test(
      'maps trigger and generic GoTrue new-user DB errors for email signup & Google OAuth',
      () async {
        final service = SupabaseAuthBackendService.instance;

        // Direct trigger message (email signup / OAuth)
        final explicit = await service.resolveSignupOrOAuthError(
          'Platform capacity reached (1000 users). New user registration is currently disabled.',
        );
        expect(explicit.isCapacityError, isTrue);
        expect(explicit.message, contains('1,000 users'));
        expect(explicit.message, contains('Existing users can still sign in'));

        // Generic GoTrue message when server RPC reports capacity full
        final oauthClosed = await service.resolveSignupOrOAuthError(
          'Database error saving new user',
          errorCode: 'unexpected_failure',
          statusLoader: () async =>
              const SignupCapacityStatus(isOpen: false, cap: 1000),
        );
        expect(oauthClosed.isCapacityError, isTrue);
        expect(oauthClosed.message, isNot(contains('Database error saving new user')));
        expect(oauthClosed.message, contains('1,000 users'));

        // Generic GoTrue message when capacity IS still open -> preserved (no false positive)
        final unrelatedDb = await service.resolveSignupOrOAuthError(
          'Database error saving new user',
          errorCode: 'unexpected_failure',
          statusLoader: () async =>
              const SignupCapacityStatus(isOpen: true, cap: 1000),
        );
        expect(unrelatedDb.isCapacityError, isFalse);
        expect(unrelatedDb.message, 'Database error saving new user');
      },
    );

    testWidgets(
      'LoginPage shows Registration Closed callout with 1,000 cap without reading profiles',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final repo = _FakeCapacityAuthRepository(
          status: const SignupCapacityStatus(isOpen: false, cap: 1000),
        );

        await tester.pumpWidget(
          _wrapUi(
            LoginPage(
              authRepository: repo,
              onLoginSuccess: (_, _) {},
              onNavigateToSignup: (_) {},
              onNavigateToForgotPassword: () {},
              onNavigateBack: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(repo.statusCalls, greaterThanOrEqualTo(1));
        expect(repo.profileCountCalls, 0);
        expect(find.text('Registration Closed'), findsOneWidget);
        expect(find.textContaining('1,000 active users'), findsOneWidget);
        expect(find.text('Sign up'), findsNothing);
      },
    );

    testWidgets(
      'SignupPage shows 1,000/1,000 Full button and capacity banner when closed',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 1100);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final repo = _FakeCapacityAuthRepository(
          status: const SignupCapacityStatus(isOpen: false, cap: 1000),
        );

        await tester.pumpWidget(
          _wrapUi(
            SignupPage(
              authRepository: repo,
              onSignupSuccess: (_, _, {bool requiresVerification = false}) {},
              onNavigateToLogin: (_) {},
              onNavigateBack: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(repo.statusCalls, greaterThanOrEqualTo(1));
        expect(repo.profileCountCalls, 0);
        expect(
          find.text('Registration Closed (1,000/1,000 Full)'),
          findsOneWidget,
        );
        expect(find.textContaining('1,000 users'), findsOneWidget);
        expect(find.textContaining('100/100'), findsNothing);
      },
    );
  });
}
