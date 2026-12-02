import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/config/customer_data_policy.dart';
import 'package:alphajournal/core/privacy/legal_consent_record.dart';
import 'package:alphajournal/core/privacy/legal_consent_repository.dart';
import 'package:alphajournal/features/auth/data/repositories/auth_repository.dart';
import 'package:alphajournal/features/auth/data/services/auth_backend_service.dart';
import 'package:alphajournal/features/auth/models/affiliate_profile_model.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/auth/models/user_profile_model.dart';
import 'package:alphajournal/features/auth/presentation/pages/oauth_legal_onboarding_page.dart';
import 'package:alphajournal/features/auth/presentation/pages/signup_page.dart';
import 'package:alphajournal/features/settings/data/repositories/privacy_repository.dart';
import 'package:alphajournal/features/settings/data/repositories/profile_settings_repository.dart';
import 'package:alphajournal/features/settings/models/privacy_settings_model.dart';
import 'package:alphajournal/features/settings/presentation/pages/shared/privacy_settings_page.dart';

class _RecordingAuthRepository extends AuthRepository {
  bool? lastAcceptedTerms;
  bool? lastAcceptedPrivacyPolicy;
  String? lastTermsVersion;
  String? lastPrivacyVersion;
  int signUpCalls = 0;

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
    signUpCalls++;
    lastAcceptedTerms = acceptedTerms;
    lastAcceptedPrivacyPolicy = acceptedPrivacyPolicy;
    lastTermsVersion = termsVersion;
    lastPrivacyVersion = privacyPolicyVersion;

    if (!acceptedTerms || !acceptedPrivacyPolicy) {
      return AuthResult.failure(
        'Legal consent required',
        errorCode: 'legal_consent_required',
      );
    }

    final now = DateTime.now().toUtc();
    return AuthResult.success(
      message: 'Account created',
      profile: UserProfileModel(
        id: 'usr_test_1',
        handle: handle.startsWith('@') ? handle : '@$handle',
        email: email,
        displayName: handle,
        role: role,
        termsAcceptedAt: now,
        termsVersion: termsVersion,
        privacyPolicyAcceptedAt: now,
        privacyPolicyVersion: privacyPolicyVersion,
        createdAt: now,
      ),
    );
  }

  @override
  Future<AuthResult> signIn({
    required UserRole role,
    required String emailOrHandle,
    required String password,
    String? adminKey,
  }) async => AuthResult.failure('Not implemented');

  @override
  Future<void> signOut() async {}

  @override
  Future<AuthResult> resetPassword(String email) async =>
      AuthResult.failure('Not implemented');

  @override
  Future<UserProfileModel?> getProfile(String userId) async => null;

  @override
  Future<AffiliateProfileModel?> getAffiliateProfile(String affiliateId) async =>
      null;
}

class _FakePrivacyRepository implements PrivacyRepository {
  @override
  Future<PrivacySettingsModel> getPrivacySettings() async =>
      const PrivacySettingsModel();

  @override
  Future<void> setPublicJournalsDefault(bool enabled) async {}

  @override
  Future<void> setPublicStatsEnabled(bool enabled) async {}

  @override
  Future<void> setMessagePermission(String permission) async {}

  @override
  Future<void> setAllowMessageRequests(bool enabled) async {}

  @override
  Future<void> setShowReadReceipts(bool enabled) async {}

  @override
  Future<void> setShowActivityStatus(bool enabled) async {}

  @override
  Future<void> setFilterSpamRequests(bool enabled) async {}

  @override
  Future<List<AppTrader>> getBlockedUsers() async => const <AppTrader>[];

  @override
  Future<void> unblockUser(String userId) async {}

  @override
  Future<DataExportRequest> requestDataExport() async =>
      DataExportRequest(status: 'none', requestedAt: DateTime.now());

  @override
  Future<DataExportRequest> getDataExportStatus() async =>
      DataExportRequest(status: 'none', requestedAt: DateTime.now());
}

class _FakeLegalConsentRepository implements LegalConsentRepository {
  LegalConsentSummary _summary = LegalConsentSummary(
    termsConsent: LegalConsentItem(
      consentType: LegalConsentConstants.termsConsentType,
      documentVersion: LegalConsentConstants.termsVersion,
      status: 'accepted',
      acceptedAt: DateTime.utc(2026, 11, 22, 10, 0),
    ),
    privacyConsent: LegalConsentItem(
      consentType: LegalConsentConstants.privacyConsentType,
      documentVersion: LegalConsentConstants.privacyVersion,
      status: 'accepted',
      acceptedAt: DateTime.utc(2026, 11, 22, 10, 0),
    ),
  );

  int revokeCalls = 0;
  List<String>? lastRevokedTypes;
  String? lastRevokeReason;

  @override
  Future<LegalConsentSummary> getConsentSummary({String? userId}) async =>
      _summary;

  @override
  Future<LegalConsentSummary> recordConsent({
    String? userId,
    String termsVersion = LegalConsentConstants.termsVersion,
    String privacyVersion = LegalConsentConstants.privacyVersion,
    String source = 'signup',
    DateTime? acceptedAt,
    DateTime? dateOfBirth,
  }) async => _summary;

  @override
  Future<LegalConsentSummary> completeOAuthLegalOnboarding({
    required DateTime dateOfBirth,
    String? userId,
    String termsVersion = LegalConsentConstants.termsVersion,
    String privacyVersion = LegalConsentConstants.privacyVersion,
    String source = 'oauth_signup',
  }) async {
    _summary = LegalConsentSummary(
      termsConsent: _summary.termsConsent,
      privacyConsent: _summary.privacyConsent,
      dateOfBirth: dateOfBirth,
    );
    return _summary;
  }

  @override
  Future<LegalConsentRevocationResult> revokeConsentAndDeleteAccount({
    required List<String> consentTypes,
    required String reason,
    String dataPurgeCondition = 'immediate_purge',
    bool exportBeforeDelete = false,
    String userRole = 'customer',
  }) async {
    revokeCalls++;
    lastRevokedTypes = consentTypes;
    lastRevokeReason = reason;
    final now = DateTime.now().toUtc();
    _summary = LegalConsentSummary(
      termsConsent: _summary.termsConsent?.copyWith(
        status: 'revoked',
        revokedAt: now,
        revocationReason: reason,
        deletionRequestId: 'del_dpdp_1',
      ),
      privacyConsent: _summary.privacyConsent?.copyWith(
        status: 'revoked',
        revokedAt: now,
        revocationReason: reason,
        deletionRequestId: 'del_dpdp_1',
      ),
    );
    return LegalConsentRevocationResult(
      revokedAt: now,
      revokedConsents: consentTypes,
      deletionRequest: AccountDeletionRequestModel(
        id: 'del_dpdp_1',
        userId: 'usr_test_1',
        userHandle: '@trader1',
        userEmail: 'trader1@alphajournal.in',
        userRole: userRole,
        reason: reason,
        dataPurgeCondition: dataPurgeCondition,
        status: dataPurgeCondition == 'after_30_day_grace'
            ? 'grace_period'
            : 'pending',
        scheduledPurgeAt: dataPurgeCondition == 'after_30_day_grace'
            ? now.add(const Duration(days: 30))
            : now,
        createdAt: now,
      ),
    );
  }
}

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LegalConsentRepositoryImpl.instance.clearMemoryCache();
    CustomerDataPolicy.allowDemo = true;
  });

  tearDown(() {
    CustomerDataPolicy.allowDemo = false;
  });

  group('DPDP Act, 2023 Legal Consent — Repository Enforcement & Storage', () {
    test(
      'signUp rejects registration when Terms or Privacy Policy is not accepted',
      () async {
        final result = await AuthBackendService.instance.signUp(
          role: UserRole.customer,
          handle: '@dpdp_reject_test',
          email: 'dpdp.reject@alphajournal.in',
          password: 'StrongPassword123!',
          acceptedTerms: false,
          acceptedPrivacyPolicy: false,
        );

        expect(result.isSuccess, isFalse);
        expect(result.errorCode, equals('legal_consent_required'));
      },
    );

    test(
      'signUp succeeds and persists Terms & Privacy acceptance timestamps when both are accepted',
      () async {
        final result = await AuthBackendService.instance.signUp(
          role: UserRole.customer,
          handle: '@dpdp_accept_test',
          email: 'dpdp.accept@alphajournal.in',
          password: 'StrongPassword123!',
          acceptedTerms: true,
          acceptedPrivacyPolicy: true,
        );

        expect(result.isSuccess, isTrue);
        expect(result.profile?.termsAcceptedAt, isNotNull);
        expect(result.profile?.privacyPolicyAcceptedAt, isNotNull);
        expect(
          result.profile?.termsVersion,
          equals(LegalConsentConstants.termsVersion),
        );
        expect(
          result.profile?.privacyPolicyVersion,
          equals(LegalConsentConstants.privacyVersion),
        );

        final stored = await LegalConsentRepositoryImpl.instance
            .getConsentSummary(userId: result.profile!.id);
        expect(stored.hasActiveTerms, isTrue);
        expect(stored.hasActivePrivacy, isTrue);
        expect(stored.isRevoked, isFalse);
      },
    );
  });

  group('DPDP Act, 2023 Legal Consent — SignupPage UI & Right-Side Overlay', () {
    testWidgets(
      'blocks signup until both tick marks are checked, and right-side overlay accepts both',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final repo = _RecordingAuthRepository();
        var signupSuccessCalled = false;

        await tester.pumpWidget(
          MaterialApp(
            home: SignupPage(
              authRepository: repo,
              onSignupSuccess: (_, _, {bool requiresVerification = false}) {
                signupSuccessCalled = true;
              },
              onNavigateToLogin: (_) {},
              onNavigateBack: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Fill in valid registration fields including 18+ Date of Birth
        final textFields = find.byType(TextField);
        await tester.enterText(textFields.at(0), 'dpdptrader');
        await tester.enterText(textFields.at(1), 'dpdp.trader@alphajournal.in');
        await tester.enterText(textFields.at(2), 'StrongPass123!');
        await tester.enterText(textFields.at(3), 'StrongPass123!');
        final dobInput = find.descendant(
          of: find.byKey(const ValueKey<String>('signup-dob-input')),
          matching: find.byType(TextField),
        );
        await tester.ensureVisible(dobInput);
        await tester.enterText(dobInput, '15/08/1998');
        await tester.pump();

        // Attempt submit without ticking either checkbox
        final submitBtn = find.byKey(
          const ValueKey<String>('signup-submit-button'),
        );
        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();

        expect(repo.signUpCalls, equals(0));
        expect(signupSuccessCalled, isFalse);
        expect(
          find.textContaining('Terms of Service and Privacy Policy'),
          findsOneWidget,
        );

        // Open right-side overlay by tapping Terms of Service inside left form
        final termsLink = find.byKey(
          const ValueKey<String>('signup-open-terms-link'),
        );
        await tester.ensureVisible(termsLink);
        await tester.tap(termsLink);
        await tester.pumpAndSettle();

        // Verify right-side overlay opened with switcher and accept button
        expect(
          find.byKey(const ValueKey<String>('legal-consent-right-overlay')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('legal-overlay-doc-switcher')),
          findsOneWidget,
        );

        // Accept Terms of Service from the right-side overlay -> auto-switches to Privacy Policy
        await tester.tap(
          find.byKey(const ValueKey<String>('legal-overlay-accept-terms')),
        );
        await tester.pumpAndSettle();

        // Accept Privacy Policy from the right-side overlay -> closes overlay
        await tester.tap(
          find.byKey(const ValueKey<String>('legal-overlay-accept-privacy')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('legal-consent-right-overlay')),
          findsNothing,
        );

        // Submit again -> now succeeds with both consents recorded
        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();

        expect(repo.signUpCalls, equals(1));
        expect(repo.lastAcceptedTerms, isTrue);
        expect(repo.lastAcceptedPrivacyPolicy, isTrue);
        expect(repo.lastTermsVersion, equals(LegalConsentConstants.termsVersion));
        expect(
          repo.lastPrivacyVersion,
          equals(LegalConsentConstants.privacyVersion),
        );
        expect(signupSuccessCalled, isTrue);
      },
    );
  });

  group('DPDP Act, 2023 Legal Consent — Revocation & Account Deletion', () {
    testWidgets(
      'PrivacySettingsPage shows accepted policies and revoking deletes the account',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakePrivacyRepo = _FakePrivacyRepository();
        final fakeLegalRepo = _FakeLegalConsentRepository();
        var accountDeletedCalled = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PrivacySettingsPage(
                repository: fakePrivacyRepo,
                legalConsentRepository: fakeLegalRepo,
                onAccountDeleted: () => accountDeletedCalled = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Legal Agreements & DPDP Act, 2023 Consent'),
          findsOneWidget,
        );
        expect(find.text('Accepted'), findsNWidgets(2));

        // Tap Revoke on Privacy Policy
        await tester.tap(
          find.byKey(const ValueKey<String>('privacy-revoke-policy-button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Revoke Consent & Delete Account'), findsOneWidget);

        // Type REVOKE to enable confirmation
        await tester.enterText(
          find.descendant(
            of: find.byKey(
              const ValueKey<String>('revoke-consent-confirm-input'),
            ),
            matching: find.byType(TextField),
          ),
          'REVOKE',
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey<String>('confirm-revoke-consent-button')),
        );
        await tester.pumpAndSettle();

        expect(fakeLegalRepo.revokeCalls, equals(1));
        expect(
          fakeLegalRepo.lastRevokedTypes,
          containsAll(<String>[
            LegalConsentConstants.termsConsentType,
            LegalConsentConstants.privacyConsentType,
          ]),
        );
        expect(accountDeletedCalled, isTrue);
        expect(find.text('Revoked'), findsNWidgets(2));
      },
    );
  });

  group('DPDP Act, 2023 Section 9 — Google OAuth DOB & Consent Gate', () {
    testWidgets(
      'blocks under-18 DOB and completes onboarding once 18+ DOB and consents are accepted',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeLegalRepo = _FakeLegalConsentRepository();
        var completed = false;

        await tester.pumpWidget(
          MaterialApp(
            home: OAuthLegalOnboardingPage(
              userId: 'usr_google_1',
              email: 'google.trader@alphajournal.in',
              displayName: 'Google Trader',
              legalConsentRepository: fakeLegalRepo,
              onCompleted: () => completed = true,
              onSignOut: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final dobField = find.descendant(
          of: find.byKey(const ValueKey<String>('oauth-onboarding-dob-input')),
          matching: find.byType(TextField),
        );
        final submitBtn = find.byKey(
          const ValueKey<String>('oauth-onboarding-submit-button'),
        );

        // Under-18 DOB must be blocked
        await tester.enterText(dobField, '15/08/2012');
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();
        expect(completed, isFalse);
        expect(find.textContaining('aged 18 or older'), findsOneWidget);

        // Enter adult DOB and tick both Terms & Privacy checkboxes
        await tester.enterText(dobField, '15/08/1998');
        final termsBox = find.byKey(
          const ValueKey<String>('oauth-accept-terms-checkbox'),
        );
        final privacyBox = find.byKey(
          const ValueKey<String>('oauth-accept-privacy-checkbox'),
        );
        await tester.ensureVisible(termsBox);
        await tester.tapAt(
          tester.getTopLeft(termsBox) + const Offset(10, 10),
        );
        await tester.ensureVisible(privacyBox);
        await tester.tapAt(
          tester.getTopLeft(privacyBox) + const Offset(10, 10),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();

        expect(completed, isTrue);
        final summary = await fakeLegalRepo.getConsentSummary();
        expect(summary.hasVerifiedAdultDob, isTrue);
      },
    );

    testWidgets(
      'pre-checks Terms & Privacy when already accepted before Google OAuth redirect',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeLegalRepo = _FakeLegalConsentRepository();
        var completed = false;

        await tester.pumpWidget(
          MaterialApp(
            home: OAuthLegalOnboardingPage(
              userId: 'usr_google_2',
              email: 'google2.trader@alphajournal.in',
              displayName: 'Google Trader 2',
              initialTermsAccepted: true,
              initialPrivacyAccepted: true,
              legalConsentRepository: fakeLegalRepo,
              onCompleted: () => completed = true,
              onSignOut: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();

        final dobField = find.descendant(
          of: find.byKey(const ValueKey<String>('oauth-onboarding-dob-input')),
          matching: find.byType(TextField),
        );
        final submitBtn = find.byKey(
          const ValueKey<String>('oauth-onboarding-submit-button'),
        );

        await tester.enterText(dobField, '20/05/1995');
        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();

        expect(completed, isTrue);
        final summary = await fakeLegalRepo.getConsentSummary();
        expect(summary.hasVerifiedAdultDob, isTrue);
      },
    );
  });
}
