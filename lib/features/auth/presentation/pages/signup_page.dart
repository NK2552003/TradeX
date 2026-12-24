import 'dart:async';
import 'package:alphajournal/core/network/request_throttler.dart';
import 'package:alphajournal/core/privacy/legal_consent_record.dart';
import 'package:alphajournal/core/privacy/legal_consent_repository.dart';
import 'package:alphajournal/features/affiliate_program/data/affiliate_attribution.dart';
import 'package:alphajournal/features/auth/data/services/auth_email_policy.dart';
import 'package:alphajournal/features/auth/data/services/google_direct_oauth_service.dart';
import 'package:alphajournal/features/auth/data/services/supabase_auth_backend_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/features/auth/data/repositories/auth_repository.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/auth/widgets/auth_carousel_panel.dart';
import 'package:alphajournal/features/auth/widgets/role_selector_tab.dart';
import 'package:alphajournal/features/settings/presentation/widgets/help/publication_reader.dart';

/// Responsive Signup Page — split card on desktop, single column on mobile.
class SignupPage extends StatefulWidget {
  const SignupPage({
    super.key,
    this.initialRole = UserRole.customer,
    this.authRepository,
    required this.onSignupSuccess,
    required this.onNavigateToLogin,
    required this.onNavigateBack,
  });

  final UserRole initialRole;
  final AuthRepository? authRepository;
  final void Function(UserRole role, String email, {bool requiresVerification})
  onSignupSuccess;
  final void Function(UserRole role) onNavigateToLogin;
  final VoidCallback onNavigateBack;

  @override
  State<SignupPage> createState() => _SignupPageState();
}

class _SignupPageState extends State<SignupPage> {
  late UserRole _selectedRole;
  late final AuthRepository _repository;
  final TextEditingController _handlerIdController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();
  final TextEditingController _dobController = TextEditingController();
  final TextEditingController _referralCodeController = TextEditingController();
  final ScrollController _leftScrollController = ScrollController();

  bool _isLoading = false;
  bool _isSignupOpen = true;
  int _signupCap = AuthRepository.maxRegisteredUsersCap;
  bool _hasReferralCode = false;
  bool _acceptedTerms = false;
  bool _acceptedPrivacyPolicy = false;
  bool _consentValidationTriggered = false;
  String? _errorText;
  String? _emailInlineError;
  int _throttleSecondsRemaining = 0;
  Timer? _throttleTimer;

  @override
  void initState() {
    super.initState();
    // Admin accounts are provisioned privately and can only use sign-in.
    _selectedRole = widget.initialRole == UserRole.userAdmin
        ? UserRole.customer
        : widget.initialRole;
    _repository = widget.authRepository ?? SupabaseAuthBackendService.instance;
    _checkSignupCapacity();
    _loadSavedReferralCode();
  }

  Future<void> _loadSavedReferralCode() async {
    try {
      final attribution = await AffiliateAttribution.load();
      final code = attribution?['code']?.toString().trim() ?? '';
      if (!mounted || code.isEmpty) return;
      setState(() {
        _referralCodeController.text = code.toUpperCase();
        if (_selectedRole == UserRole.customer) {
          _hasReferralCode = true;
        }
      });
    } catch (_) {}
  }

  Future<void> _checkSignupCapacity() async {
    final status = await _repository.getSignupCapacityStatus();
    if (!mounted) return;
    setState(() {
      _isSignupOpen = status.isOpen;
      _signupCap = status.cap;
      if (!status.isOpen) {
        _errorText = AuthRepository.capacityReachedMessage(status.cap);
      }
    });
  }

  @override
  void dispose() {
    _throttleTimer?.cancel();
    _handlerIdController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _dobController.dispose();
    _referralCodeController.dispose();
    _leftScrollController.dispose();
    super.dispose();
  }

  void _startThrottleCooldown(int seconds) {
    final int clamped = seconds.clamp(1, 300);
    _throttleTimer?.cancel();
    setState(() => _throttleSecondsRemaining = clamped);
    _throttleTimer = Timer.periodic(const Duration(seconds: 1), (Timer t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_throttleSecondsRemaining <= 1) {
        t.cancel();
        setState(() => _throttleSecondsRemaining = 0);
      } else {
        setState(() => _throttleSecondsRemaining--);
      }
    });
  }

  bool get _hasDisallowedEmailInput {
    final String raw = _emailController.text.trim();
    if (raw.isEmpty) return false;
    return AuthEmailPolicy.hasDisallowedDomain(raw) ||
        (raw.contains('@') && !AuthEmailPolicy.validateGmail(raw).isValid);
  }

  void _onEmailChanged(String value) {
    if (_emailController.text != value) {
      _emailController.text = value;
    }
    final String trimmed = value.trim();
    String? inlineError;
    if (trimmed.isNotEmpty) {
      if (AuthEmailPolicy.hasDisallowedDomain(trimmed)) {
        inlineError =
            'Only @gmail.com addresses are accepted. Other email providers are disabled.';
      } else if (trimmed.contains('@') &&
          trimmed.endsWith('@gmail.com') &&
          !AuthEmailPolicy.validateGmail(trimmed).isValid) {
        inlineError = AuthEmailPolicy.validateGmail(trimmed).errorMessage;
      } else if (trimmed.contains('+') && trimmed.contains('@')) {
        inlineError =
            'Gmail "+" aliases are not allowed. Use your primary @gmail.com address.';
      }
    }
    setState(() {
      _emailInlineError = inlineError;
      if (_errorText != null && inlineError == null) {
        _errorText = null;
      }
    });
  }

  Future<void> _pickDateOfBirth() async {
    final DateTime now = DateTime.now();
    final DateTime firstDate = DateTime(1900, 1, 1);
    final DateTime maxAdultDate = DateTime(now.year - 18, now.month, now.day);
    final DateTime? existing = LegalConsentConstants.parseDateOfBirth(
      _dobController.text,
    );
    DateTime initialDate =
        existing ?? DateTime(now.year - 25, now.month, now.day);
    if (initialDate.isBefore(firstDate)) initialDate = firstDate;
    if (initialDate.isAfter(maxAdultDate)) initialDate = maxAdultDate;

    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: maxAdultDate,
      initialDatePickerMode: DatePickerMode.year,
      helpText: 'Select Date of Birth (18+ required)',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _dobController.text = UiDatePicker.format(picked);
      if (_errorText != null &&
          (_errorText!.contains('Date of Birth') ||
              _errorText!.contains('18 or older'))) {
        _errorText = null;
      }
    });
  }

  void _handleSubmit() async {
    if (_isLoading || _throttleSecondsRemaining > 0) return;
    if (!_isSignupOpen) {
      setState(
        () => _errorText = AuthRepository.capacityReachedMessage(_signupCap),
      );
      return;
    }
    final handlerId = _handlerIdController.text.trim();
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final confirmPassword = _confirmPasswordController.text;

    final normalizedHandle = handlerId.startsWith('@')
        ? handlerId.substring(1).trim()
        : handlerId;
    if (normalizedHandle.length < 3 ||
        normalizedHandle.length > 30 ||
        !RegExp(r'^[a-zA-Z0-9_.-]+$').hasMatch(normalizedHandle)) {
      setState(
        () => _errorText =
            'Handler ID must be 3–30 characters using letters, numbers, ".", "_", or "-".',
      );
      return;
    }
    final AuthEmailValidationResult emailCheck = AuthEmailPolicy.validateGmail(
      email,
    );
    if (!emailCheck.isValid) {
      setState(() {
        _emailInlineError =
            emailCheck.errorMessage ?? AuthEmailPolicy.gmailOnlyMessage;
        _errorText = _emailInlineError;
      });
      return;
    }
    if (password.length < 8) {
      setState(
        () => _errorText = 'Password must be at least 8 characters long',
      );
      return;
    }
    if (password != confirmPassword) {
      setState(() => _errorText = 'Passwords do not match');
      return;
    }
    final parsedDob = LegalConsentConstants.parseDateOfBirth(
      _dobController.text,
    );
    if (parsedDob == null) {
      setState(
        () => _errorText =
            'Please enter a valid Date of Birth (DD/MM/YYYY) to verify 18+ eligibility.',
      );
      return;
    }
    if (!LegalConsentConstants.isAdult(parsedDob)) {
      setState(
        () => _errorText =
            'AlphaJournal is restricted to adults aged 18 or older under the DPDP Act, 2023 and Indian Contract Act, 1872.',
      );
      return;
    }
    if (!_acceptedTerms || !_acceptedPrivacyPolicy) {
      setState(() {
        _consentValidationTriggered = true;
        _errorText =
            'Please tick and accept both the Terms of Service and Privacy Policy (DPDP Act, 2023 Notice) to continue.';
      });
      return;
    }

    setState(() {
      _errorText = null;
      _consentValidationTriggered = false;
      _isLoading = true;
    });

    final attribution = _selectedRole == UserRole.customer
        ? await AffiliateAttribution.load()
        : null;
    final String? effectiveReferralCode = _selectedRole == UserRole.customer &&
            _hasReferralCode
        ? (_referralCodeController.text.trim().isNotEmpty
              ? _referralCodeController.text.trim().toUpperCase()
              : attribution?['code'] as String?)
        : null;
    final result = await _repository.signUp(
      role: _selectedRole,
      handle: handlerId,
      email: email,
      password: password,
      acceptedTerms: _acceptedTerms,
      acceptedPrivacyPolicy: _acceptedPrivacyPolicy,
      termsVersion: LegalConsentConstants.termsVersion,
      privacyPolicyVersion: LegalConsentConstants.privacyVersion,
      dateOfBirth: parsedDob,
      referralCode: effectiveReferralCode,
    );

    if (!mounted) return;

    setState(() => _isLoading = false);

    if (!result.isSuccess) {
      if (result.errorCode == 'rate_limited') {
        final Duration cooldown =
            ActionThrottleGuard.detectRateLimitDuration(
              result.message,
              fallback: const Duration(seconds: 30),
            ) ??
            const Duration(seconds: 30);
        _startThrottleCooldown(cooldown.inSeconds);
      }
      setState(() {
        if (result.errorCode == AuthRepository.signupCapacityErrorCode ||
            AuthRepository.isExplicitCapacityErrorMessage(result.message)) {
          _isSignupOpen = false;
        }
        _errorText = result.message;
      });
      return;
    }

    UiToast.show(
      context,
      title: 'Registration Successful',
      message: result.message,
      intent: UiIntent.success,
    );

    widget.onSignupSuccess(
      _selectedRole,
      email,
      requiresVerification: result.requiresEmailVerification,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final responsive = context.uiRes;

    // A true desktop viewport drives both the side panel and the
    // two-column password layout, so tablets get a clean single column.
    final bool showSidePanel = responsive.width >= 900;
    final double maxWidth = showSidePanel ? context.sz(960) : context.sz(440);

    return Scaffold(
      backgroundColor: colors.background,
      body: AlphaThreadBackdrop.auth(
        phase: 83.1,
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final bool useDesktopLeftScroll =
                  showSidePanel && constraints.maxHeight >= 520;
              final double verticalPad = context.sp(
                useDesktopLeftScroll ? theme.spacing.lg : theme.spacing.xl,
              );

              final Widget leftForm = RepaintBoundary(
                child: Padding(
                  padding: EdgeInsets.all(
                    context.sp(
                      constraints.maxWidth < 360
                          ? theme.spacing.md
                          : (responsive.isMobile
                                ? theme.spacing.lg
                                : theme.spacing.xl),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                                              // Header with Back Button, Logo and Role Selector
                                              Wrap(
                                                alignment:
                                                    WrapAlignment.spaceBetween,
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                spacing: context.sp(
                                                  theme.spacing.sm,
                                                ),
                                                runSpacing: context.sp(
                                                  theme.spacing.sm,
                                                ),
                                                children: [
                                                  Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      UiIconButton(
                                                        icon: Icons
                                                            .arrow_back_rounded,
                                                        tooltip: 'Back',
                                                        size: UiSize.sm,
                                                        onPressed: widget
                                                            .onNavigateBack,
                                                      ),
                                                      SizedBox(
                                                        width: context.sp(
                                                          theme.spacing.xs,
                                                        ),
                                                      ),
                                                      const AppLogoMark(
                                                        size: 20,
                                                      ),
                                                      if (!responsive
                                                          .isMobile) ...[
                                                        SizedBox(
                                                          width: context.sp(
                                                            theme.spacing.xs,
                                                          ),
                                                        ),
                                                        Text(
                                                          'AlphaJournal',
                                                          style: context
                                                              .uiText
                                                              .bodyStrong
                                                              .copyWith(
                                                                fontSize:
                                                                    context.fs(
                                                                      16,
                                                                    ),
                                                                letterSpacing:
                                                                    -0.2,
                                                              ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                  RoleSelectorTab(
                                                    selectedRole: _selectedRole,
                                                    roles: const <UserRole>[
                                                      UserRole.customer,
                                                      UserRole.affiliate,
                                                    ],
                                                    onRoleChanged: (role) =>
                                                        setState(
                                                          () => _selectedRole =
                                                              role,
                                                        ),
                                                  ),
                                                ],
                                              ),
                                              SizedBox(
                                                height: context.sp(
                                                  theme.spacing.xl,
                                                ),
                                              ),

                                              // Header Title & Subtitle
                                              Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    'Create your account',
                                                    textAlign: TextAlign.left,
                                                    style: context
                                                        .uiText
                                                        .display
                                                        .copyWith(
                                                          fontSize: context.fs(
                                                            28,
                                                          ),
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          letterSpacing: -0.5,
                                                        ),
                                                  ),
                                                  SizedBox(
                                                    height: context.sp(
                                                      theme.spacing.xxs,
                                                    ),
                                                  ),
                                                  Text(
                                                    'Enter your email below to create your account',
                                                    textAlign: TextAlign.left,
                                                    style: context.uiText.body
                                                        .copyWith(
                                                          color: colors
                                                              .foregroundMuted,
                                                          fontSize: context.fs(
                                                            13.5,
                                                          ),
                                                        ),
                                                  ),
                                                ],
                                              ),
                                              SizedBox(
                                                height: context.sp(
                                                  theme.spacing.lg,
                                                ),
                                              ),

                                              if (_throttleSecondsRemaining >
                                                  0) ...[
                                                UiCallout(
                                                  title:
                                                      'Too Many Attempts — Cooldown Active',
                                                  message:
                                                      'Please wait ${_throttleSecondsRemaining}s before submitting again.',
                                                  intent: UiIntent.warning,
                                                ),
                                                SizedBox(
                                                  height: context.sp(
                                                    theme.spacing.md,
                                                  ),
                                                ),
                                              ] else if (_errorText != null) ...[
                                                UiCallout(
                                                  title: 'Registration Error',
                                                  message: _errorText!,
                                                  intent: UiIntent.danger,
                                                ),
                                                SizedBox(
                                                  height: context.sp(
                                                    theme.spacing.md,
                                                  ),
                                                ),
                                              ],

                                              // Handler ID Field
                                              UiField(
                                                label: 'Handler ID',
                                                required: true,
                                                child: UiInput(
                                                  value:
                                                      _handlerIdController.text,
                                                  hintText: '@username',
                                                  leadingIcon: Icons
                                                      .alternate_email_rounded,
                                                  onChanged: (v) {
                                                    if (_handlerIdController
                                                            .text !=
                                                        v) {
                                                      _handlerIdController
                                                              .text =
                                                          v;
                                                    }
                                                  },
                                                ),
                                              ),
                                              SizedBox(
                                                height: context.sp(
                                                  theme.spacing.md,
                                                ),
                                              ),

                                              // Email Field with strict @gmail.com policy
                                              UiField(
                                                label: 'Gmail Address',
                                                required: true,
                                                error: _emailInlineError,
                                                helper: _emailInlineError == null
                                                    ? 'Only valid existing @gmail.com accounts are supported. Other domains are disabled.'
                                                    : null,
                                                child: UiInput(
                                                  key: const ValueKey<String>(
                                                    'signup-email-input',
                                                  ),
                                                  value: _emailController.text,
                                                  hintText: 'you@gmail.com',
                                                  keyboardType: TextInputType
                                                      .emailAddress,
                                                  onChanged: _onEmailChanged,
                                                ),
                                              ),
                                              SizedBox(
                                                height: context.sp(
                                                  theme.spacing.md,
                                                ),
                                              ),

                                              // Password & Confirm Password (2-column layout on desktop)
                                              if (showSidePanel)
                                                Row(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Expanded(
                                                      child: UiField(
                                                        label: 'Password',
                                                        required: true,
                                                        child: UiPasswordField(
                                                          controller:
                                                              _passwordController,
                                                        ),
                                                      ),
                                                    ),
                                                    SizedBox(
                                                      width: context.sp(
                                                        theme.spacing.md,
                                                      ),
                                                    ),
                                                    Expanded(
                                                      child: UiField(
                                                        label:
                                                            'Confirm Password',
                                                        required: true,
                                                        child: UiPasswordField(
                                                          controller:
                                                              _confirmPasswordController,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                )
                                              else ...[
                                                UiField(
                                                  label: 'Password',
                                                  required: true,
                                                  child: UiPasswordField(
                                                    controller:
                                                        _passwordController,
                                                  ),
                                                ),
                                                SizedBox(
                                                  height: context.sp(
                                                    theme.spacing.md,
                                                  ),
                                                ),
                                                UiField(
                                                  label: 'Confirm Password',
                                                  required: true,
                                                  child: UiPasswordField(
                                                    controller:
                                                        _confirmPasswordController,
                                                  ),
                                                ),
                                              ],
                                              SizedBox(
                                                height: context.sp(
                                                  theme.spacing.xxs,
                                                ),
                                              ),
                                              Text(
                                                'Must be at least 8 characters long.',
                                                style: context.uiText.caption
                                                    .copyWith(
                                                      color: colors
                                                          .foregroundSubtle,
                                                      fontSize: context.fs(
                                                        11.5,
                                                      ),
                                                    ),
                                              ),
                                              SizedBox(
                                                height: context.sp(
                                                  theme.spacing.md,
                                                ),
                                              ),

                                              // Referral code prompt for Customers; prohibited for Affiliates
                                              if (_selectedRole ==
                                                  UserRole.customer) ...[
                                                Text(
                                                  'Do you have a referral code?',
                                                  style: context
                                                      .uiText
                                                      .bodyStrong
                                                      .copyWith(
                                                        fontSize: context.fs(
                                                          13,
                                                        ),
                                                      ),
                                                ),
                                                SizedBox(
                                                  height: context.sp(
                                                    theme.spacing.xs,
                                                  ),
                                                ),
                                                Row(
                                                  key: const ValueKey<String>(
                                                    'signup-has-referral-toggle',
                                                  ),
                                                  children: <Widget>[
                                                    Expanded(
                                                      child: UiButton(
                                                        label: 'No',
                                                        size: UiSize.sm,
                                                        expand: true,
                                                        variant:
                                                            !_hasReferralCode
                                                            ? UiVariant.soft
                                                            : UiVariant.outline,
                                                        intent:
                                                            !_hasReferralCode
                                                            ? UiIntent.primary
                                                            : UiIntent.neutral,
                                                        onPressed: () =>
                                                            setState(
                                                              () =>
                                                                  _hasReferralCode =
                                                                      false,
                                                            ),
                                                      ),
                                                    ),
                                                    SizedBox(
                                                      width: context.sp(
                                                        theme.spacing.xs,
                                                      ),
                                                    ),
                                                    Expanded(
                                                      child: UiButton(
                                                        label:
                                                            'Yes, I have one',
                                                        size: UiSize.sm,
                                                        expand: true,
                                                        variant:
                                                            _hasReferralCode
                                                            ? UiVariant.soft
                                                            : UiVariant.outline,
                                                        intent: _hasReferralCode
                                                            ? UiIntent.primary
                                                            : UiIntent.neutral,
                                                        onPressed: () =>
                                                            setState(
                                                              () =>
                                                                  _hasReferralCode =
                                                                      true,
                                                            ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                                if (_hasReferralCode) ...[
                                                  SizedBox(
                                                    height: context.sp(
                                                      theme.spacing.sm,
                                                    ),
                                                  ),
                                                  UiField(
                                                    label:
                                                        'Referral Code (Optional)',
                                                    helper:
                                                        'Get Month 1 at ₹239 (Basic) or ₹399 (Pro) on monthly plans, then regular ₹299/₹499 renewal · 1 per account.',
                                                    child: UiInput(
                                                      key:
                                                          const ValueKey<
                                                            String
                                                          >(
                                                            'signup-referral-input',
                                                          ),
                                                      controller:
                                                          _referralCodeController,
                                                      hintText: 'PARTNER26',
                                                    ),
                                                  ),
                                                ],
                                                SizedBox(
                                                  height: context.sp(
                                                    theme.spacing.md,
                                                  ),
                                                ),
                                              ] else if (_selectedRole ==
                                                  UserRole.affiliate) ...[
                                                const UiCallout(
                                                  title:
                                                      'Affiliate Program Terms (Rev 2026.2-INR)',
                                                  message:
                                                      'Affiliate accounts cannot redeem their own or other partners\' referral/coupon codes. Complimentary Pro unlocks only after 50 referred users pay for Basic or Pro.',
                                                  intent: UiIntent.info,
                                                ),
                                                SizedBox(
                                                  height: context.sp(
                                                    theme.spacing.md,
                                                  ),
                                                ),
                                              ],

                                              // Date of Birth (DPDP Act, 2023 Section 9 — 18+ verification)
                                              UiField(
                                                label:
                                                    'Date of Birth (18+ required)',
                                                required: true,
                                                helper:
                                                    'Type DD/MM/YYYY or tap the calendar icon to verify 18+ eligibility under DPDP Act, 2023 Section 9.',
                                                child: UiInput(
                                                  key: const ValueKey<String>(
                                                    'signup-dob-input',
                                                  ),
                                                  controller: _dobController,
                                                  hintText:
                                                      'DD/MM/YYYY (e.g. 15/08/1998)',
                                                  leadingIcon:
                                                      Icons.cake_outlined,
                                                  keyboardType:
                                                      TextInputType.text,
                                                  suffix: UiIconButton(
                                                    key: const ValueKey<String>(
                                                      'signup-dob-calendar-button',
                                                    ),
                                                    icon: Icons
                                                        .calendar_month_outlined,
                                                    tooltip:
                                                        'Select date of birth',
                                                    size: UiSize.sm,
                                                    onPressed:
                                                        _pickDateOfBirth,
                                                  ),
                                                ),
                                              ),
                                              SizedBox(
                                                height: context.sp(
                                                  theme.spacing.md,
                                                ),
                                              ),

                                              // DPDP Act, 2023 & Terms of Service explicit affirmative consent
                                              _buildLegalConsentSection(
                                                context,
                                                theme,
                                                colors,
                                              ),
                                              SizedBox(
                                                height: context.sp(
                                                  theme.spacing.md,
                                                ),
                                              ),

                                              // Create Account Submit Button
                                              UiButton(
                                                key: const ValueKey<String>(
                                                  'signup-submit-button',
                                                ),
                                                label: !_isSignupOpen
                                                    ? AuthRepository
                                                          .closedRegistrationButtonLabel(
                                                            _signupCap,
                                                          )
                                                    : (_throttleSecondsRemaining >
                                                            0
                                                          ? 'Wait ${_throttleSecondsRemaining}s…'
                                                          : (_isLoading
                                                                ? 'Creating Account…'
                                                                : 'Create Account')),
                                                variant: UiVariant.primary,
                                                intent:
                                                    _selectedRole.badgeIntent,
                                                size: UiSize.lg,
                                                expand: true,
                                                onPressed:
                                                    (_isLoading ||
                                                        !_isSignupOpen ||
                                                        _throttleSecondsRemaining >
                                                            0 ||
                                                        _hasDisallowedEmailInput)
                                                    ? null
                                                    : _handleSubmit,
                                              ),
                                              if (_isSignupOpen) ...[
                                                SizedBox(
                                                  height: context.sp(
                                                    theme.spacing.lg,
                                                  ),
                                                ),

                                                // Divider
                                                const UiDivider(
                                                  label: 'Or continue with',
                                                ),
                                                SizedBox(
                                                  height: context.sp(
                                                    theme.spacing.md,
                                                  ),
                                                ),

                                                // Social Authentication Buttons Grid
                                                UiButton(
                                                  key: const ValueKey<String>(
                                                    'signup-google-button',
                                                  ),
                                                  label: 'Sign up with Google',
                                                  variant: UiVariant.outline,
                                                  intent: UiIntent.neutral,
                                                  size: UiSize.lg,
                                                  expand: true,
                                                  leading: const GoogleLogoMark(
                                                    size: 20,
                                                  ),
                                                  onPressed:
                                                      (_isLoading ||
                                                          !_isSignupOpen ||
                                                          _throttleSecondsRemaining >
                                                              0)
                                                      ? null
                                                      : () => _showSocialToast(
                                                          'Google',
                                                        ),
                                                ),
                                              ],
                                              SizedBox(
                                                height: context.sp(
                                                  theme.spacing.lg,
                                                ),
                                              ),

                                              // Switch to Sign in Link
                                              Wrap(
                                                alignment: WrapAlignment.center,
                                                children: [
                                                  Text(
                                                    'Already have an account? ',
                                                    style: context.uiText.body
                                                        .copyWith(
                                                          color: colors
                                                              .foregroundMuted,
                                                          fontSize: context.fs(
                                                            13,
                                                          ),
                                                        ),
                                                  ),
                                                  GestureDetector(
                                                    onTap: () => widget
                                                        .onNavigateToLogin(
                                                          _selectedRole,
                                                        ),
                                                    child: Text(
                                                      'Sign in',
                                                      style: context
                                                          .uiText
                                                          .bodyStrong
                                                          .copyWith(
                                                            color:
                                                                colors.primary,
                                                            fontWeight:
                                                                FontWeight.bold,
                                                            fontSize:
                                                                context.fs(13),
                                                          ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                    ],
                  ),
                ),
              );

              final Widget rightPanel = RepaintBoundary(
                child: Container(
                  decoration: BoxDecoration(
                    border: Border(
                      left: BorderSide(
                        color: colors.border,
                        width: theme.borders.hairline,
                      ),
                    ),
                  ),
                  child: const AuthCarouselPanel(),
                ),
              );

              final Widget cardWidget = RepaintBoundary(
                child: UiCard(
                  variant: UiCardVariant.surface,
                  child: useDesktopLeftScroll
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: UiScrollbar(
                                controller: _leftScrollController,
                                child: SingleChildScrollView(
                                  key: const ValueKey<String>(
                                    'signup-left-scroll-view',
                                  ),
                                  controller: _leftScrollController,
                                  keyboardDismissBehavior:
                                      ScrollViewKeyboardDismissBehavior.onDrag,
                                  child: leftForm,
                                ),
                              ),
                            ),
                            Expanded(child: rightPanel),
                          ],
                        )
                      : (showSidePanel
                            ? LayoutBuilder(
                                builder: (context, cardConstraints) {
                                  final double halfWidth =
                                      cardConstraints.maxWidth / 2;
                                  return Stack(
                                    children: [
                                      Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Expanded(
                                            child: ConstrainedBox(
                                              constraints: const BoxConstraints(
                                                minHeight: 640,
                                              ),
                                              child: leftForm,
                                            ),
                                          ),
                                          const Expanded(
                                            child: SizedBox.shrink(),
                                          ),
                                        ],
                                      ),
                                      Positioned(
                                        top: 0,
                                        bottom: 0,
                                        right: 0,
                                        width: halfWidth,
                                        child: rightPanel,
                                      ),
                                    ],
                                  );
                                },
                              )
                            : leftForm),
                ),
              );

              final Widget footerWidget = Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: constraints.maxWidth < 360
                      ? context.sp(theme.spacing.sm)
                      : context.sp(theme.spacing.md),
                ),
                child: Text.rich(
                  TextSpan(
                    text: 'Protected under the DPDP Act, 2023. Review our ',
                    style: context.uiText.caption.copyWith(
                      color: colors.foregroundSubtle,
                      fontSize: context.fs(11.5),
                    ),
                    children: [
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _openLegalOverlay('terms'),
                            child: Text(
                              'Terms of Service',
                              style: context.uiText.caption.copyWith(
                                color: colors.primary,
                                fontWeight: FontWeight.w600,
                                fontSize: context.fs(11.5),
                                decoration: TextDecoration.underline,
                                decorationColor: colors.primary.withValues(
                                  alpha: 0.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const TextSpan(text: ' and '),
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _openLegalOverlay('privacy'),
                            child: Text(
                              'Privacy Policy',
                              style: context.uiText.caption.copyWith(
                                color: colors.primary,
                                fontWeight: FontWeight.w600,
                                fontSize: context.fs(11.5),
                                decoration: TextDecoration.underline,
                                decorationColor: colors.primary.withValues(
                                  alpha: 0.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const TextSpan(
                        text:
                            '. You can revoke consent anytime in Settings → Privacy (deletes account).',
                      ),
                    ],
                  ),
                  textAlign: TextAlign.center,
                ),
              );

              if (useDesktopLeftScroll) {
                return Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: context.sp(theme.spacing.md),
                      vertical: verticalPad,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxWidth),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Flexible(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 680),
                              child: cardWidget,
                            ),
                          ),
                          SizedBox(height: context.sp(theme.spacing.md)),
                          footerWidget,
                        ],
                      ),
                    ),
                  ),
                );
              }

              final Widget contentColumn = Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: constraints.maxWidth < 360
                        ? context.sp(theme.spacing.sm)
                        : context.sp(theme.spacing.md),
                    vertical: verticalPad,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxWidth),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        cardWidget,
                        SizedBox(height: context.sp(theme.spacing.md)),
                        footerWidget,
                      ],
                    ),
                  ),
                ),
              );

              return ScrollConfiguration(
                behavior: ScrollConfiguration.of(
                  context,
                ).copyWith(scrollbars: false),
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: contentColumn,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  void _openLegalOverlay(String documentId) {
    PublicationReader.openLegalConsentOverlay(
      context,
      initialDocumentId: documentId,
      termsAccepted: _acceptedTerms,
      privacyAccepted: _acceptedPrivacyPolicy,
      onAcceptTerms: () {
        if (!mounted) return;
        setState(() {
          _acceptedTerms = true;
          if (_acceptedTerms && _acceptedPrivacyPolicy) {
            _consentValidationTriggered = false;
          }
        });
      },
      onAcceptPrivacy: () {
        if (!mounted) return;
        setState(() {
          _acceptedPrivacyPolicy = true;
          if (_acceptedTerms && _acceptedPrivacyPolicy) {
            _consentValidationTriggered = false;
          }
        });
      },
    );
  }

  Widget _buildLegalConsentSection(
    BuildContext context,
    UiTheme theme,
    UiColors colors,
  ) {
    final bool termsMissing = _consentValidationTriggered && !_acceptedTerms;
    final bool privacyMissing =
        _consentValidationTriggered && !_acceptedPrivacyPolicy;
    final bool hasMissing = termsMissing || privacyMissing;

    return Container(
      key: const ValueKey<String>('signup-legal-consent-section'),
      padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
      decoration: BoxDecoration(
        color: colors.surfaceMuted.withValues(alpha: 0.45),
        borderRadius: context.radius(theme.radii.md),
        border: Border.all(
          color: hasMissing ? colors.destructive : colors.border,
          width: hasMissing ? theme.borders.thick : theme.borders.hairline,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.verified_user_outlined,
                size: context.sz(16),
                color: colors.primary,
              ),
              SizedBox(width: context.sp(theme.spacing.xs)),
              Expanded(
                child: Text(
                  'Legal & DPDP Act, 2023 Consent',
                  style: context.uiText.caption.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.foreground,
                  ),
                ),
              ),
              SizedBox(width: context.sp(theme.spacing.xs)),
              UiBadge(
                label: (_acceptedTerms && _acceptedPrivacyPolicy)
                    ? 'Accepted'
                    : 'Required',
                intent: (_acceptedTerms && _acceptedPrivacyPolicy)
                    ? UiIntent.bullish
                    : (hasMissing ? UiIntent.danger : UiIntent.primary),
                size: UiSize.xs,
                variant: UiBadgeVariant.soft,
              ),
            ],
          ),
          SizedBox(height: context.sp(theme.spacing.sm)),
          UiCheckbox(
            key: const ValueKey<String>('signup-accept-terms-checkbox'),
            asCard: true,
            density: UiDensity.compact,
            value: _acceptedTerms,
            error: termsMissing,
            errorText: termsMissing
                ? 'Please accept the Terms of Service.'
                : null,
            semanticLabel: 'Accept Terms of Service',
            onChanged: (v) => setState(() {
              _acceptedTerms = v;
              if (_acceptedTerms && _acceptedPrivacyPolicy) {
                _consentValidationTriggered = false;
              }
            }),
            labelWidget: Text.rich(
              TextSpan(
                text: 'I accept the ',
                style: context.uiText.caption.copyWith(
                  color: colors.foreground,
                  fontSize: context.fs(12.5),
                ),
                children: [
                  WidgetSpan(
                    alignment: PlaceholderAlignment.baseline,
                    baseline: TextBaseline.alphabetic,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        key: const ValueKey<String>('signup-open-terms-link'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _openLegalOverlay('terms'),
                        child: Text(
                          'Terms of Service',
                          style: context.uiText.caption.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w600,
                            fontSize: context.fs(12.5),
                            decoration: TextDecoration.underline,
                            decorationColor: colors.primary.withValues(
                              alpha: 0.6,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  TextSpan(
                    text: ' (18+ confirmed)',
                    style: context.uiText.caption.copyWith(
                      color: colors.foregroundMuted,
                      fontSize: context.fs(11.5),
                    ),
                  ),
                ],
              ),
            ),
            description:
                'Platform agreement, billing terms, and risk disclosures (${LegalConsentConstants.termsVersion}).',
          ),
          SizedBox(height: context.sp(theme.spacing.sm)),
          UiCheckbox(
            key: const ValueKey<String>('signup-accept-privacy-checkbox'),
            asCard: true,
            density: UiDensity.compact,
            value: _acceptedPrivacyPolicy,
            error: privacyMissing,
            errorText: privacyMissing
                ? 'Please accept the Privacy Policy & DPDP Act Notice.'
                : null,
            semanticLabel: 'Accept Privacy Policy and DPDP Act Notice',
            onChanged: (v) => setState(() {
              _acceptedPrivacyPolicy = v;
              if (_acceptedTerms && _acceptedPrivacyPolicy) {
                _consentValidationTriggered = false;
              }
            }),
            labelWidget: Text.rich(
              TextSpan(
                text: 'I consent to the ',
                style: context.uiText.caption.copyWith(
                  color: colors.foreground,
                  fontSize: context.fs(12.5),
                ),
                children: [
                  WidgetSpan(
                    alignment: PlaceholderAlignment.baseline,
                    baseline: TextBaseline.alphabetic,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        key: const ValueKey<String>('signup-open-privacy-link'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _openLegalOverlay('privacy'),
                        child: Text(
                          'Privacy Policy',
                          style: context.uiText.caption.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w600,
                            fontSize: context.fs(12.5),
                            decoration: TextDecoration.underline,
                            decorationColor: colors.primary.withValues(
                              alpha: 0.6,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  TextSpan(
                    text: ' & DPDP Act, 2023 Notice',
                    style: context.uiText.caption.copyWith(
                      color: colors.foreground,
                      fontSize: context.fs(12.5),
                    ),
                  ),
                ],
              ),
            ),
            description:
                'Acceptance is recorded with timestamp. You may revoke consent anytime in Settings → Privacy, which deletes your account.',
          ),
          SizedBox(height: context.sp(theme.spacing.xs)),
          Text.rich(
            TextSpan(
              text:
                  'Not SEBI-registered investment advice · F&O trading involves substantial risk of loss · ',
              style: context.uiText.caption.copyWith(
                color: colors.foregroundSubtle,
                fontSize: context.fs(11),
              ),
              children: [
                WidgetSpan(
                  alignment: PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () =>
                          PublicationReader.open(context, 'trading-risk'),
                      child: Text(
                        'Risk Disclaimer',
                        style: context.uiText.caption.copyWith(
                          color: colors.primary,
                          fontWeight: FontWeight.w600,
                          fontSize: context.fs(11),
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showSocialToast(String provider) async {
    if (_isLoading || _throttleSecondsRemaining > 0) return;
    if (!_isSignupOpen) {
      setState(
        () => _errorText = AuthRepository.capacityReachedMessage(_signupCap),
      );
      return;
    }
    final parsedDob = LegalConsentConstants.parseDateOfBirth(
      _dobController.text,
    );
    if (parsedDob != null && !LegalConsentConstants.isAdult(parsedDob)) {
      setState(
        () => _errorText =
            'AlphaJournal is restricted to adults aged 18 or older under the DPDP Act, 2023 and Indian Contract Act, 1872.',
      );
      return;
    }
    if (!_acceptedTerms || !_acceptedPrivacyPolicy) {
      setState(() {
        _consentValidationTriggered = true;
        _errorText =
            'Please tick and accept both the Terms of Service and Privacy Policy (DPDP Act, 2023 Notice) before signing up with $provider.';
      });
      return;
    }
    setState(() {
      _isLoading = true;
      _errorText = null;
      _consentValidationTriggered = false;
    });
    try {
      await LegalConsentRepositoryImpl.instance.cachePendingOAuthConsent(
        termsVersion: LegalConsentConstants.termsVersion,
        privacyVersion: LegalConsentConstants.privacyVersion,
        dateOfBirth: parsedDob,
      );
      final client = SupabaseConfig.client;
      if (!SupabaseConfig.isConfigured || client == null) {
        throw StateError(
          'Google sign-in is unavailable in this environment. Use email sign-in.',
        );
      }
      await GoogleDirectOAuthService.instance.signInWithGoogle(client: client);
    } catch (error) {
      final rawMessage = error is AuthException
          ? error.message
          : error.toString().replaceFirst('Bad state: ', '');
      final rawCode = error is AuthException ? error.code : null;
      final resolved = await SupabaseAuthBackendService.instance
          .resolveSignupOrOAuthError(
            rawMessage,
            errorCode: rawCode,
            fallbackMessage: 'Unable to complete Google sign-up. Please try again.',
            statusLoader: () =>
                _repository.getSignupCapacityStatus(forceRefresh: true),
          );
      if (mounted) {
        setState(() {
          if (resolved.isCapacityError) {
            _isSignupOpen = false;
          }
          _errorText = resolved.message;
        });
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }
}
