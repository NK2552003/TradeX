import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/config/customer_data_policy.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/features/auth/data/repositories/supabase_auth_otp_repository.dart';
import 'package:alphajournal/features/auth/data/services/auth_backend_service.dart';
import 'package:alphajournal/features/auth/data/services/auth_session_storage.dart';
import 'package:alphajournal/features/auth/data/services/supabase_auth_backend_service.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/auth/models/otp_purpose.dart';
import 'package:alphajournal/features/auth/models/user_profile_model.dart';
import 'package:alphajournal/features/auth/presentation/pages/login_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    CustomerDataPolicy.allowDemo = false;
  });

  tearDown(() {
    CustomerDataPolicy.allowDemo = false;
  });

  group('Issue #36: Authentication Hardening & Negative Regressions', () {
    test(
      '1. Self-signup privilege escalation is blocked for admin role',
      () async {
        final authService = SupabaseAuthBackendService.instance;

        final result = await authService.signUp(
          role: UserRole.userAdmin,
          handle: 'superadmin',
          email: 'admin.attack@alphajournal.com',
          password: 'securePassword123!',
          adminKey: 'unauthorized_master_key',
        );

        expect(result.isSuccess, isFalse);
        expect(result.errorCode, equals('admin_signup_disabled'));
        expect(
          result.message,
          contains('Administrator accounts are provisioned privately'),
        );
      },
    );

    test(
      '2. OTP verification fails closed in production and rejects arbitrary codes',
      () async {
        CustomerDataPolicy.allowDemo = false;
        final otpRepo = SupabaseAuthOtpRepository();

        // In production (allowDemo = false), unconfigured Supabase must fail closed
        final result = await otpRepo.verifyOtp(
          identifier: 'trader@alphajournal.com',
          purpose: OtpPurpose.signupVerification,
          code: '123456', // Arbitrary code
        );

        expect(result.success, isFalse);
        expect(result.errorMessage, isNotNull);
        expect(result.token, isNull);
      },
    );

    test('3. OTP send fails closed when unconfigured in production', () async {
      CustomerDataPolicy.allowDemo = false;
      final otpRepo = SupabaseAuthOtpRepository();

      expect(
        () => otpRepo.sendOtp(
          identifier: 'trader@alphajournal.com',
          purpose: OtpPurpose.signupVerification,
        ),
        throwsA(isA<StateError>()),
      );
    });

    test(
      '4. OTP fallback is strictly isolated to explicit allowDemo mode',
      () async {
        CustomerDataPolicy.allowDemo = true;
        final otpRepo = SupabaseAuthOtpRepository();

        // With allowDemo=true, mock test verification is permitted
        final successResult = await otpRepo.verifyOtp(
          identifier: 'demo@alphajournal.com',
          purpose: OtpPurpose.signupVerification,
          code: '123456',
        );
        expect(successResult.success, isTrue);

        // Testing error code 000000 still fails in mock
        final failResult = await otpRepo.verifyOtp(
          identifier: 'demo@alphajournal.com',
          purpose: OtpPurpose.signupVerification,
          code: '000000',
        );
        expect(failResult.success, isFalse);
      },
    );

    test(
      '5. AuthSessionStorage strips adminKey and sanitizes sensitive data on save',
      () async {
        SharedPreferences.setMockInitialValues({});
        FlutterSecureStorage.setMockInitialValues({});

        final adminProfile = UserProfileModel(
          id: 'usr_admin_999',
          handle: '@admin',
          email: 'admin@alphajournal.com',
          displayName: 'Administrator',
          role: UserRole.userAdmin,
          status: ProfileStatus.active,
          adminKey: 'top_secret_admin_key_should_not_leak',
          subscriptionTier: 'enterprise',
          createdAt: DateTime(2026, 1, 1),
        );

        await AuthSessionStorage.saveSession(profile: adminProfile);

        final stored = await AuthSessionStorage.getStoredProfile();
        expect(stored, isNotNull);
        expect(stored?.id, equals('usr_admin_999'));
        // adminKey must be stripped / sanitized to empty string
        expect(stored?.adminKey, isEmpty);
        expect(stored?.adminKey, isNot(contains('top_secret')));
        // Native platforms must not persist profile JSON in plaintext SharedPreferences
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('auth_session_profile'), isNull);

        // Customer preference cannot elevate to admin role
        await AuthSessionStorage.saveWorkspaceRole(
          adminProfile.id,
          UserRole.userAdmin,
        );
        final elevatedRole = await AuthSessionStorage.workspaceRoleFor(
          adminProfile,
        );
        expect(elevatedRole, equals(UserRole.userAdmin));

        final customerProfile = adminProfile.copyWith(role: UserRole.customer);
        final customerRole = await AuthSessionStorage.workspaceRoleFor(
          customerProfile,
        );
        expect(customerRole, equals(UserRole.customer));
      },
    );
  });

  test(
    'a rejected workspace sign-in discards the provisional SDK session',
    () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      const userId = '876c5649-5698-443d-8908-dc9a73b62d06';
      const email = 'trader@example.test';
      String jwtPart(Map<String, Object> value) =>
          base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
      final header = jwtPart({'alg': 'HS256'});
      final payload = jwtPart({
        'sub': userId,
        'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      });
      final auth = SupabaseAuthBackendService.instance;
      await http.runWithClient(
        () async {
          await SupabaseConfig.initialize(
            customUrl: 'https://mock.example.test',
            customKey: 'synthetic-frontend-test-key',
          );
          expect(SupabaseConfig.isConfigured, isTrue);
          addTearDown(() => Supabase.instance.dispose());

          final result = await auth.signIn(
            role: UserRole.affiliate,
            emailOrHandle: email,
            password: 'test-password',
          );

          expect(
            result.errorCode,
            'affiliate_not_approved',
            reason: result.message,
          );
          expect(SupabaseConfig.client!.auth.currentSession, isNull);
          expect(await AuthSessionStorage.getStoredProfile(), isNull);
          expect(auth.passwordSignInPending, isFalse);
        },
        () => MockClient((request) async {
          expect(request.url.host, 'mock.example.test');
          final Object? response = switch (request.url.path) {
            '/auth/v1/token' => {
              'access_token': '$header.$payload.synthetic',
              'refresh_token': 'synthetic-refresh-token',
              'token_type': 'bearer',
              'user': {'id': userId, 'email': email},
            },
            '/rest/v1/profiles' => [
              {
                'id': userId,
                'email': email,
                'role': 'customer',
                'handle': '@trader',
              },
            ],
            '/rest/v1/affiliate_applications' => [
              {'status': 'pending'},
            ],
            '/auth/v1/logout' => null,
            _ => fail('Unexpected auth test path ${request.url.path}'),
          };
          expect(auth.passwordSignInPending, isTrue);
          return http.Response(
            response == null ? '' : jsonEncode(response),
            response == null ? 204 : 200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
    },
  );

  test(
    'wrong Admin Security Clearance Key never logs in even when server logout fails',
    () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      const userId = '976c5649-5698-443d-8908-dc9a73b62d07';
      const email = 'admin@example.test';
      String jwtPart(Map<String, Object> value) =>
          base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
      final header = jwtPart({'alg': 'HS256'});
      final payload = jwtPart({
        'sub': userId,
        'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
      });
      final auth = SupabaseAuthBackendService.instance;
      await http.runWithClient(
        () async {
          await SupabaseConfig.initialize(
            customUrl: 'https://mock.example.test',
            customKey: 'synthetic-frontend-test-key',
          );
          expect(SupabaseConfig.isConfigured, isTrue);
          addTearDown(() => Supabase.instance.dispose());

          final result = await auth.signIn(
            role: UserRole.userAdmin,
            emailOrHandle: email,
            password: 'correct-password',
            adminKey: 'WRONG-KEY-999',
          );

          expect(result.isSuccess, isFalse);
          expect(result.errorCode, 'invalid_admin_key');
          expect(SupabaseConfig.client!.auth.currentSession, isNull);
          expect(SupabaseConfig.client!.auth.currentUser, isNull);
          expect(auth.currentUserProfile, isNull);
          expect(await AuthSessionStorage.getStoredProfile(), isNull);
          expect(auth.passwordSignInPending, isFalse);
        },
        () => MockClient((request) async {
          if (request.url.path == '/auth/v1/logout') {
            return http.Response(
              jsonEncode({'error': 'server_unavailable'}),
              500,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          final Object response = switch (request.url.path) {
            '/auth/v1/token' => {
              'access_token': '$header.$payload.synthetic',
              'refresh_token': 'synthetic-refresh-token',
              'token_type': 'bearer',
              'user': {'id': userId, 'email': email},
            },
            '/rest/v1/profiles' => [
              {
                'id': userId,
                'email': email,
                'role': 'user_admin',
                'handle': '@admin',
                'admin_key': 'ADM-REAL-SECRET',
              },
            ],
            _ => fail('Unexpected auth test path ${request.url.path}'),
          };
          return http.Response(
            jsonEncode(response),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
    },
  );

  test(
    'offline demo AuthBackendService rejects wrong Admin Security Clearance Key',
    () async {
      final service = AuthBackendService.instance;
      service.setCurrentProfile(
        UserProfileModel(
          id: 'admin_demo_1',
          handle: '@demo_admin',
          email: 'demo.admin@alphajournal.in',
          displayName: 'Demo Admin',
          role: UserRole.userAdmin,
          adminKey: 'ADM-VALID-KEY',
        ),
      );

      final wrongResult = await service.signIn(
        role: UserRole.userAdmin,
        emailOrHandle: 'demo.admin@alphajournal.in',
        password: 'password123',
        adminKey: 'ADM-WRONG-KEY',
      );
      expect(wrongResult.isSuccess, isFalse);
      expect(wrongResult.errorCode, 'invalid_admin_key');

      final unknownResult = await service.signIn(
        role: UserRole.userAdmin,
        emailOrHandle: 'unknown.admin@alphajournal.in',
        password: 'password123',
        adminKey: 'ANY-KEY',
      );
      expect(unknownResult.isSuccess, isFalse);
      expect(unknownResult.errorCode, 'invalid_admin_key');
    },
  );

  testWidgets('LoginPage hides Google OAuth when User Admin role is selected', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UiThemeScope(
        theme: UiTheme.dark(),
        child: MaterialApp(
          theme: UiTheme.dark().toThemeData(),
          home: LoginPage(
            initialRole: UserRole.userAdmin,
            onLoginSuccess: (_, _) {},
            onNavigateToSignup: (_) {},
            onNavigateToForgotPassword: () {},
            onNavigateBack: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Admin Security Clearance Key', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Sign in with Google'), findsNothing);
  });
}
