import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:alphajournal/core/config/customer_data_policy.dart';
import 'package:alphajournal/core/network/request_throttler.dart';
import 'package:alphajournal/features/auth/data/repositories/auth_otp_repository.dart';
import 'package:alphajournal/features/auth/data/services/auth_backend_service.dart';
import 'package:alphajournal/features/auth/data/services/auth_email_policy.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/auth/models/otp_purpose.dart';
import 'package:alphajournal/features/auth/presentation/pages/forgot_password_page.dart';

class _SpyOtpRepository implements AuthOtpRepository {
  int sendCount = 0;
  int verifyCount = 0;
  int resendCount = 0;

  @override
  Future<void> sendOtp({
    required String identifier,
    required OtpPurpose purpose,
  }) async {
    sendCount += 1;
  }

  @override
  Future<OtpVerifyResult> verifyOtp({
    required String identifier,
    required OtpPurpose purpose,
    required String code,
  }) async {
    verifyCount += 1;
    return const OtpVerifyResult(success: true, token: 'test-token');
  }

  @override
  Future<void> resendOtp({
    required String identifier,
    required OtpPurpose purpose,
  }) async {
    resendCount += 1;
  }
}

void main() {
  group('AuthEmailPolicy strict @gmail.com validation', () {
    test('accepts valid @gmail.com addresses and canonicalizes dots', () {
      final result = AuthEmailPolicy.validateGmail('Alpha.Trader.99@Gmail.com');
      expect(result.isValid, isTrue);
      expect(result.normalizedValue, 'alpha.trader.99@gmail.com');
      expect(result.canonicalGmail, 'alphatrader99@gmail.com');
    });

    test('rejects all non-gmail domains, googlemail, and + aliases', () {
      const rejected = <String>[
        'trader@yahoo.com',
        'trader@outlook.com',
        'trader@proton.me',
        'trader@icloud.com',
        'trader@googlemail.com',
        'trader@customdomain.io',
        'validuser+alias@gmail.com',
        'short@gmail.com',
        '.leadingdot@gmail.com',
        'trailingdot.@gmail.com',
        'double..dot@gmail.com',
        '',
      ];
      for (final candidate in rejected) {
        final result = AuthEmailPolicy.validateGmail(candidate);
        expect(
          result.isValid,
          isFalse,
          reason: 'Expected "$candidate" to be rejected by strict Gmail policy',
        );
        expect(result.errorCode, AuthEmailPolicy.gmailOnlyErrorCode);
      }
    });

    test('validateLoginIdentifier allows @handle and strict @gmail.com only', () {
      expect(
        AuthEmailPolicy.validateLoginIdentifier('@alpha_trader').isHandle,
        isTrue,
      );
      expect(
        AuthEmailPolicy.validateLoginIdentifier('alpha_trader').isValid,
        isTrue,
      );
      expect(
        AuthEmailPolicy.validateLoginIdentifier('alphatrader@gmail.com').isValid,
        isTrue,
      );
      expect(
        AuthEmailPolicy.validateLoginIdentifier('alphatrader@yahoo.com').isValid,
        isFalse,
      );
      expect(AuthEmailPolicy.hasDisallowedDomain('trader@yahoo.com'), isTrue);
      expect(AuthEmailPolicy.hasDisallowedDomain('trader@gma'), isFalse);
      expect(
        AuthEmailPolicy.isGmailPolicyTriggerError(
          'gmail_only_required: Only valid @gmail.com email addresses are allowed.',
        ),
        isTrue,
      );
    });
  });

  group('ActionThrottleGuard & TrailingThrottle', () {
    test('enforces single-flight lock, sliding window, and server 429 cooldown', () async {
      DateTime fakeNow = DateTime(2026, 12, 22, 12, 0, 0);
      final guard = ActionThrottleGuard(clock: () => fakeNow);

      // Single-flight lock rejects concurrent duplicate calls
      final completer = Completer<void>();
      final first = guard.run<void>(
        'auth:login',
        () => completer.future,
        maxRequests: 2,
        window: const Duration(seconds: 60),
      );
      expect(guard.isInFlight('auth:login'), isTrue);
      expect(
        () => guard.run<void>('auth:login', () async {}),
        throwsA(isA<ThrottledRequestException>()),
      );
      completer.complete();
      await first;

      // Second request within window succeeds; third is throttled
      fakeNow = fakeNow.add(const Duration(seconds: 5));
      await guard.run<void>(
        'auth:login',
        () async {},
        maxRequests: 2,
        window: const Duration(seconds: 60),
      );
      expect(
        () => guard.run<void>(
          'auth:login',
          () async {},
          maxRequests: 2,
          window: const Duration(seconds: 60),
        ),
        throwsA(isA<ThrottledRequestException>()),
      );

      // Server 429 error activates explicit cooldown window
      fakeNow = fakeNow.add(const Duration(seconds: 70));
      await expectLater(
        guard.run<void>(
          'auth:otp',
          () async => throw Exception(
            'For security purposes, you can only request this after 45 seconds',
          ),
        ),
        throwsA(isA<ThrottledRequestException>()),
      );
      expect(guard.remainingCooldown('auth:otp').inSeconds, 45);
    });
  });

  group('AuthBackendService strict Gmail and existing-account enforcement', () {
    setUp(() {
      CustomerDataPolicy.allowDemo = false;
    });

    test('rejects non-Gmail signup and non-existent password reset without DB entry', () async {
      final service = AuthBackendService.instance;
      final beforeCount = await service.getRegisteredUserCount();

      final badSignup = await service.signUp(
        role: UserRole.customer,
        handle: 'test_non_gmail_user',
        email: 'trader@yahoo.com',
        password: 'SamplePassword!9',
      );
      expect(badSignup.isSuccess, isFalse);
      expect(badSignup.errorCode, AuthEmailPolicy.gmailOnlyErrorCode);
      expect(await service.getRegisteredUserCount(), beforeCount);

      final missingReset = await service.resetPassword(
        'nonexistent.trader.account@gmail.com',
      );
      expect(missingReset.isSuccess, isFalse);
      expect(missingReset.errorCode, AuthEmailPolicy.accountNotFoundErrorCode);
    });
  });

  group('ForgotPasswordPage disables non-Gmail submit and sends zero OTPs', () {
    testWidgets('blocks non-Gmail domain inline with zero OTP dispatch', (tester) async {
      tester.view.physicalSize = const Size(1100, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final spyOtp = _SpyOtpRepository();

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: ForgotPasswordPage(
            authRepository: AuthBackendService.instance,
            otpRepository: spyOtp,
            onBackToLogin: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField).first,
        'blocked.user@outlook.com',
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Only @gmail.com accounts are supported'),
        findsOneWidget,
      );

      final sendButton = find.byKey(
        const ValueKey<String>('forgot-submit-button'),
      );
      expect(sendButton, findsOneWidget);
      await tester.tap(sendButton);
      await tester.pumpAndSettle();

      expect(spyOtp.sendCount, 0);
    });
  });
}
