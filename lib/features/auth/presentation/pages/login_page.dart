import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/network/request_throttler.dart';
import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/features/auth/data/repositories/auth_repository.dart';
import 'package:alphajournal/features/auth/data/services/auth_backend_service.dart';
import 'package:alphajournal/features/auth/data/services/auth_email_policy.dart';
import 'package:alphajournal/features/auth/data/services/google_direct_oauth_service.dart';
import 'package:alphajournal/features/auth/data/services/supabase_auth_backend_service.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/auth/widgets/auth_carousel_panel.dart';
import 'package:alphajournal/features/auth/widgets/role_selector_tab.dart';
import 'package:alphajournal/features/settings/presentation/widgets/help/publication_reader.dart';

/// Responsive Login Page — split card on desktop, single column on mobile.
class LoginPage extends StatefulWidget {
  const LoginPage({
    super.key,
    this.initialRole = UserRole.customer,
    this.authRepository,
    this.notice,
    this.errorNotice,
    required this.onLoginSuccess,
    required this.onNavigateToSignup,
    required this.onNavigateToForgotPassword,
    required this.onNavigateBack,
    this.onRequiresVerification,
  });

  final UserRole initialRole;
  final AuthRepository? authRepository;

  /// Optional context banner (e.g. "Sign in to view this post").
  final String? notice;

  /// Optional error banner (e.g. failed or cancelled Google OAuth callback).
  final String? errorNotice;
  final void Function(UserRole role, String email) onLoginSuccess;
  final void Function(UserRole role) onNavigateToSignup;
  final VoidCallback onNavigateToForgotPassword;
  final VoidCallback onNavigateBack;
  final void Function(UserRole role, String email)? onRequiresVerification;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  late UserRole _selectedRole;
  late final AuthRepository _repository;
  final TextEditingController _emailController = TextEditingController(
    text: '',
  );
  final TextEditingController _passwordController = TextEditingController(
    text: '',
  );
  final TextEditingController _adminKeyController = TextEditingController(
    text: '',
  );

  bool _isLoading = false;
  bool _isSignupOpen = true;
  int _signupCap = AuthRepository.maxRegisteredUsersCap;
  bool _acceptedTerms = false;
  bool _consentValidationTriggered = false;
  String? _errorText;
  String? _identifierInlineError;
  int _throttleSecondsRemaining = 0;
  Timer? _throttleTimer;

  @override
  void initState() {
    super.initState();
    _selectedRole = widget.initialRole;
    _repository =
        widget.authRepository ??
        (SupabaseConfig.isConfigured
            ? SupabaseAuthBackendService.instance
            : AuthBackendService.instance);
    _checkSignupCapacity();
  }

  Future<void> _checkSignupCapacity() async {
    final status = await _repository.getSignupCapacityStatus();
    if (mounted) {
      setState(() {
        _isSignupOpen = status.isOpen;
        _signupCap = status.cap;
      });
    }
  }

  @override
  void dispose() {
    _throttleTimer?.cancel();
    _emailController.dispose();
    _passwordController.dispose();
    _adminKeyController.dispose();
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

  bool get _hasDisallowedIdentifier {
    final String raw = _emailController.text.trim();
    if (raw.isEmpty || raw.startsWith('@') || !raw.contains('@')) return false;
    return AuthEmailPolicy.hasDisallowedDomain(raw) ||
        !AuthEmailPolicy.validateGmail(raw).isValid;
  }

  void _onIdentifierChanged(String value) {
    if (_emailController.text != value) {
      _emailController.text = value;
    }
    final String trimmed = value.trim();
    String? inlineError;
    if (trimmed.isNotEmpty && !trimmed.startsWith('@') && trimmed.contains('@')) {
      if (AuthEmailPolicy.hasDisallowedDomain(trimmed)) {
        inlineError =
            'Only @gmail.com addresses or @handles are allowed. Other email domains are disabled.';
      } else if (trimmed.contains('+')) {
        inlineError =
            'Gmail "+" aliases are not allowed. Use your primary @gmail.com address.';
      } else if (trimmed.endsWith('@gmail.com') &&
          !AuthEmailPolicy.validateGmail(trimmed).isValid) {
        inlineError = AuthEmailPolicy.validateGmail(trimmed).errorMessage;
      }
    }
    setState(() {
      _identifierInlineError = inlineError;
      if (_errorText != null && inlineError == null) {
        _errorText = null;
      }
    });
  }

  void _openLegalOverlay(String documentId) {
    PublicationReader.openLegalConsentOverlay(
      context,
      initialDocumentId: documentId,
      termsAccepted: _acceptedTerms,
      privacyAccepted: _acceptedTerms,
      onAcceptTerms: () {
        if (!mounted) return;
        setState(() {
          _acceptedTerms = true;
          _consentValidationTriggered = false;
          if (_errorText != null &&
              _errorText!.toLowerCase().contains('terms')) {
            _errorText = null;
          }
        });
      },
      onAcceptPrivacy: () {
        if (!mounted) return;
        setState(() {
          _acceptedTerms = true;
          _consentValidationTriggered = false;
          if (_errorText != null &&
              _errorText!.toLowerCase().contains('terms')) {
            _errorText = null;
          }
        });
      },
    );
  }

  Future<void> _handleSubmit() async {
    if (_isLoading || _throttleSecondsRemaining > 0) return;
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final submittedRole = _selectedRole;

    final AuthEmailValidationResult idCheck =
        AuthEmailPolicy.validateLoginIdentifier(email);
    if (!idCheck.isValid) {
      setState(() {
        _identifierInlineError =
            idCheck.errorMessage ?? AuthEmailPolicy.gmailOnlyMessage;
        _errorText = _identifierInlineError;
      });
      return;
    }
    if (password.isEmpty) {
      setState(() => _errorText = 'Please enter your password');
      return;
    }

    if (submittedRole == UserRole.userAdmin &&
        _adminKeyController.text.trim().isEmpty) {
      setState(
        () => _errorText =
            'Admin Security Clearance Key is required for User Admin sign in.',
      );
      return;
    }

    if (!_acceptedTerms) {
      setState(() {
        _consentValidationTriggered = true;
        _errorText =
            'Please tick and accept the Terms of Service and Privacy Policy before signing in.';
      });
      return;
    }

    setState(() {
      _errorText = null;
      _isLoading = true;
    });

    final AuthResult result;
    try {
      result = await _repository.signIn(
        role: submittedRole,
        emailOrHandle: email,
        password: password,
        adminKey: submittedRole == UserRole.userAdmin
            ? _adminKeyController.text.trim()
            : null,
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _errorText = 'Sign-in is temporarily unavailable. Please try again.';
        });
      }
      return;
    }

    if (!mounted) return;

    setState(() => _isLoading = false);

    if (!result.isSuccess) {
      final bool requiresVerification =
          result.errorCode == 'email_not_confirmed' ||
          result.requiresEmailVerification ||
          result.message.toLowerCase().contains('email not confirmed');

      if (requiresVerification && widget.onRequiresVerification != null) {
        UiToast.show(
          context,
          title: 'Verification Required',
          message: result.message,
          intent: UiIntent.info,
        );
        widget.onRequiresVerification!(
          submittedRole,
          result.profile?.email ?? email,
        );
        return;
      }

      if (result.errorCode == 'rate_limited') {
        final Duration cooldown =
            ActionThrottleGuard.detectRateLimitDuration(
              result.message,
              fallback: const Duration(seconds: 30),
            ) ??
            const Duration(seconds: 30);
        _startThrottleCooldown(cooldown.inSeconds);
      }

      setState(() => _errorText = result.message);
      return;
    }

    UiToast.show(
      context,
      title: 'Login Successful',
      message: result.message,
      intent: UiIntent.success,
    );

    final UserRole verifiedRole =
        result.workspaceRole ??
        result.profile?.role ??
        (submittedRole == UserRole.userAdmin
            ? UserRole.customer
            : submittedRole);

    widget.onLoginSuccess(verifiedRole, result.profile?.email ?? email);
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final responsive = context.uiRes;

    // A true desktop viewport, not merely "not mobile" — this keeps the
    // split layout from squeezing onto tablet-width screens.
    final bool showSidePanel = responsive.width >= 900;
    final double maxWidth = showSidePanel ? context.sz(940) : context.sz(440);

    return Scaffold(
      backgroundColor: colors.background,
      body: AlphaThreadBackdrop.auth(
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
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
                    child: Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: constraints.maxWidth < 360
                              ? context.sp(theme.spacing.sm)
                              : context.sp(theme.spacing.md),
                          vertical: context.sp(theme.spacing.xl),
                        ),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: maxWidth),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.errorNotice != null &&
                                  widget.errorNotice!.trim().isNotEmpty) ...[
                                UiCallout(
                                  title: 'Google Sign-In Issue',
                                  message: widget.errorNotice!,
                                  intent: UiIntent.danger,
                                ),
                                SizedBox(height: context.sp(theme.spacing.md)),
                              ] else if (widget.notice != null) ...[
                                UiCallout(
                                  title: 'Sign in required',
                                  message: widget.notice,
                                  intent: UiIntent.info,
                                  icon: Icons.lock_outline_rounded,
                                ),
                                SizedBox(height: context.sp(theme.spacing.md)),
                              ],
                              // Main Card Container with split grid layout
                              RepaintBoundary(
                                child: UiCard(
                                  variant: UiCardVariant.surface,
                                  child: IntrinsicHeight(
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        // Left Form Column (Full width on mobile, 50% on desktop)
                                        Expanded(
                                          child: RepaintBoundary(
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
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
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
                                                    roles: <UserRole>[
                                                      UserRole.customer,
                                                      UserRole.affiliate,
                                                      if (widget.initialRole ==
                                                              UserRole
                                                                  .userAdmin ||
                                                          _selectedRole ==
                                                              UserRole
                                                                  .userAdmin)
                                                        UserRole.userAdmin,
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

                                              // Header Title & Description
                                              Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    'Welcome back',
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
                                                    'Login to your AlphaJournal account',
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
                                                      'Please wait ${_throttleSecondsRemaining}s before trying again.',
                                                  intent: UiIntent.warning,
                                                ),
                                                SizedBox(
                                                  height: context.sp(
                                                    theme.spacing.md,
                                                  ),
                                                ),
                                              ] else if (_errorText != null) ...[
                                                UiCallout(
                                                  title: 'Authentication Error',
                                                  message: _errorText!,
                                                  intent: UiIntent.danger,
                                                ),
                                                SizedBox(
                                                  height: context.sp(
                                                    theme.spacing.md,
                                                  ),
                                                ),
                                              ],

                                              // Email or Handler ID Field
                                              UiField(
                                                label: 'Gmail or Handler ID',
                                                required: true,
                                                error: _identifierInlineError,
                                                helper:
                                                    _identifierInlineError ==
                                                        null
                                                    ? 'Use your registered @gmail.com address or @username.'
                                                    : null,
                                                child: UiInput(
                                                  key: const ValueKey<String>(
                                                    'login-identifier-input',
                                                  ),
                                                  value: _emailController.text,
                                                  hintText:
                                                      'you@gmail.com or @username',
                                                  keyboardType: TextInputType
                                                      .emailAddress,
                                                  onChanged:
                                                      _onIdentifierChanged,
                                                ),
                                              ),
                                              SizedBox(
                                                height: context.sp(
                                                  theme.spacing.md,
                                                ),
                                              ),

                                              // Password Field with "Forgot password?" Link Header
                                              UiField(
                                                label: 'Password',
                                                required: true,
                                                headerAction: MouseRegion(
                                                  cursor:
                                                      SystemMouseCursors.click,
                                                  child: GestureDetector(
                                                    behavior:
                                                        HitTestBehavior.opaque,
                                                    onTap: widget
                                                        .onNavigateToForgotPassword,
                                                    child: Text(
                                                      responsive.isMobile
                                                          ? 'Forgot?'
                                                          : 'Forgot your password?',
                                                      style: context
                                                          .uiText
                                                          .caption
                                                          .copyWith(
                                                            color:
                                                                colors.primary,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                          ),
                                                    ),
                                                  ),
                                                ),
                                                child: UiPasswordField(
                                                  controller:
                                                      _passwordController,
                                                  showStrength: false,
                                                ),
                                              ),
                                              SizedBox(
                                                height: context.sp(
                                                  theme.spacing.md,
                                                ),
                                              ),

                                              // Extra role specific security field for User Admin
                                              if (_selectedRole ==
                                                  UserRole.userAdmin) ...[
                                                UiField(
                                                  label:
                                                      'Admin Security Clearance Key',
                                                  required: true,
                                                  helper:
                                                      'Required for administrative operations',
                                                  child: UiInput(
                                                    controller:
                                                        _adminKeyController,
                                                    hintText: 'ADM-XXXX-KEY',
                                                    obscure: true,
                                                    onChanged: (_) {
                                                      if (_errorText != null) {
                                                        setState(
                                                          () =>
                                                              _errorText = null,
                                                        );
                                                      }
                                                    },
                                                    onSubmitted: (_) =>
                                                        _handleSubmit(),
                                                  ),
                                                ),
                                                SizedBox(
                                                  height: context.sp(
                                                    theme.spacing.md,
                                                  ),
                                                ),
                                              ],

                                              // Clickable Terms & Privacy acceptance tile
                                              UiCheckbox(
                                                key: const ValueKey<String>(
                                                  'login-accept-terms-checkbox',
                                                ),
                                                asCard: true,
                                                density: UiDensity.compact,
                                                value: _acceptedTerms,
                                                error:
                                                    _consentValidationTriggered &&
                                                    !_acceptedTerms,
                                                errorText:
                                                    (_consentValidationTriggered &&
                                                        !_acceptedTerms)
                                                    ? 'Tap this tile to accept before continuing.'
                                                    : null,
                                                semanticLabel:
                                                    'Accept Terms of Service and Privacy Policy',
                                                onChanged: (v) => setState(() {
                                                  _acceptedTerms = v;
                                                  if (v) {
                                                    _consentValidationTriggered =
                                                        false;
                                                    if (_errorText != null &&
                                                        _errorText!
                                                            .toLowerCase()
                                                            .contains(
                                                              'terms',
                                                            )) {
                                                      _errorText = null;
                                                    }
                                                  }
                                                }),
                                                labelWidget: Text.rich(
                                                  TextSpan(
                                                    text: 'I agree to the ',
                                                    style: context
                                                        .uiText
                                                        .caption
                                                        .copyWith(
                                                          color:
                                                              colors.foreground,
                                                          fontSize: context.fs(
                                                            12.5,
                                                          ),
                                                        ),
                                                    children: [
                                                      WidgetSpan(
                                                        alignment:
                                                            PlaceholderAlignment
                                                                .baseline,
                                                        baseline: TextBaseline
                                                            .alphabetic,
                                                        child: MouseRegion(
                                                          cursor:
                                                              SystemMouseCursors
                                                                  .click,
                                                          child: GestureDetector(
                                                            key: const ValueKey<
                                                              String
                                                            >(
                                                              'login-open-terms-link',
                                                            ),
                                                            behavior:
                                                                HitTestBehavior
                                                                    .opaque,
                                                            onTap: () =>
                                                                _openLegalOverlay(
                                                                  'terms',
                                                                ),
                                                            child: Text(
                                                              'Terms of Service',
                                                              style: context
                                                                  .uiText
                                                                  .caption
                                                                  .copyWith(
                                                                    color: colors
                                                                        .primary,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w600,
                                                                    fontSize:
                                                                        context.fs(
                                                                          12.5,
                                                                        ),
                                                                    decoration:
                                                                        TextDecoration
                                                                            .underline,
                                                                    decorationColor: colors
                                                                        .primary
                                                                        .withValues(
                                                                          alpha:
                                                                              0.6,
                                                                        ),
                                                                  ),
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                      const TextSpan(
                                                        text: ' & ',
                                                      ),
                                                      WidgetSpan(
                                                        alignment:
                                                            PlaceholderAlignment
                                                                .baseline,
                                                        baseline: TextBaseline
                                                            .alphabetic,
                                                        child: MouseRegion(
                                                          cursor:
                                                              SystemMouseCursors
                                                                  .click,
                                                          child: GestureDetector(
                                                            key: const ValueKey<
                                                              String
                                                            >(
                                                              'login-open-privacy-link',
                                                            ),
                                                            behavior:
                                                                HitTestBehavior
                                                                    .opaque,
                                                            onTap: () =>
                                                                _openLegalOverlay(
                                                                  'privacy',
                                                                ),
                                                            child: Text(
                                                              'Privacy Policy',
                                                              style: context
                                                                  .uiText
                                                                  .caption
                                                                  .copyWith(
                                                                    color: colors
                                                                        .primary,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w600,
                                                                    fontSize:
                                                                        context.fs(
                                                                          12.5,
                                                                        ),
                                                                    decoration:
                                                                        TextDecoration
                                                                            .underline,
                                                                    decorationColor: colors
                                                                        .primary
                                                                        .withValues(
                                                                          alpha:
                                                                              0.6,
                                                                        ),
                                                                  ),
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                              SizedBox(
                                                height: context.sp(
                                                  theme.spacing.md,
                                                ),
                                              ),

                                              // Submit Button
                                              UiButton(
                                                key: const ValueKey<String>(
                                                  'login-submit-button',
                                                ),
                                                label:
                                                    _throttleSecondsRemaining >
                                                        0
                                                    ? 'Wait ${_throttleSecondsRemaining}s…'
                                                    : (_isLoading
                                                          ? 'Logging in…'
                                                          : 'Login'),
                                                variant: UiVariant.primary,
                                                intent:
                                                    _selectedRole.badgeIntent,
                                                size: UiSize.lg,
                                                expand: true,
                                                onPressed:
                                                    (_isLoading ||
                                                        _throttleSecondsRemaining >
                                                            0 ||
                                                        _hasDisallowedIdentifier)
                                                    ? null
                                                    : _handleSubmit,
                                              ),
                                              SizedBox(
                                                height: context.sp(
                                                  theme.spacing.lg,
                                                ),
                                              ),

                                              if (_selectedRole !=
                                                  UserRole.userAdmin) ...[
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
                                                    'login-google-button',
                                                  ),
                                                  label: 'Sign in with Google',
                                                  variant: UiVariant.outline,
                                                  intent: UiIntent.neutral,
                                                  size: UiSize.lg,
                                                  expand: true,
                                                  leading: const GoogleLogoMark(
                                                    size: 20,
                                                  ),
                                                  onPressed:
                                                      (_isLoading ||
                                                          _throttleSecondsRemaining >
                                                              0)
                                                      ? null
                                                      : () => _showSocialToast(
                                                          'Google',
                                                        ),
                                                ),
                                                SizedBox(
                                                  height: context.sp(
                                                    theme.spacing.lg,
                                                  ),
                                                ),
                                              ],

                                              // Switch to Signup Link (hidden/disabled once registration cap is reached)
                                              if (_isSignupOpen)
                                                Wrap(
                                                  alignment:
                                                      WrapAlignment.center,
                                                  children: [
                                                    Text(
                                                      "Don't have an account? ",
                                                      style: context.uiText.body
                                                          .copyWith(
                                                            color: colors
                                                                .foregroundMuted,
                                                            fontSize:
                                                                context.fs(13),
                                                          ),
                                                    ),
                                                    GestureDetector(
                                                      onTap: () => widget
                                                          .onNavigateToSignup(
                                                            _selectedRole,
                                                          ),
                                                      child: Text(
                                                        'Sign up',
                                                        style: context
                                                            .uiText
                                                            .bodyStrong
                                                            .copyWith(
                                                              color: colors
                                                                  .primary,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .bold,
                                                              fontSize:
                                                                  context.fs(
                                                                    13,
                                                                  ),
                                                            ),
                                                      ),
                                                    ),
                                                  ],
                                                )
                                              else
                                                UiCallout(
                                                  title: 'Registration Closed',
                                                  message:
                                                      'Maximum capacity of ${AuthRepository.formatCapacityCount(_signupCap)} active users reached. Only existing registered users can sign in.',
                                                  intent: UiIntent.warning,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),

                                      // Right Visual Window Column — desktop only.
                                      if (showSidePanel)
                                        Expanded(
                                          child: RepaintBoundary(
                                            child: SizedBox(
                                              height:
                                                  640, // Provide tight height for IntrinsicHeight
                                              child: Container(
                                                decoration: BoxDecoration(
                                                  border: Border(
                                                    left: BorderSide(
                                                      color: colors.border,
                                                      width: theme
                                                          .borders
                                                          .hairline,
                                                    ),
                                                  ),
                                                ),
                                                child:
                                                    const AuthCarouselPanel(),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              ),
                              SizedBox(height: context.sp(theme.spacing.md)),

                              // Terms of Service & Privacy Policy Footer
                              Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: constraints.maxWidth < 360
                                      ? context.sp(theme.spacing.sm)
                                      : context.sp(theme.spacing.md),
                                ),
                                child: Text.rich(
                                  TextSpan(
                                    text:
                                        'By clicking continue, you agree to our ',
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
                                            onTap: () => _openLegalOverlay(
                                              'terms',
                                            ),
                                            child: Text(
                                              'Terms of Service',
                                              style: context.uiText.caption
                                                  .copyWith(
                                                    color: colors.primary,
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: context.fs(11.5),
                                                    decoration: TextDecoration
                                                        .underline,
                                                    decorationColor: colors
                                                        .primary
                                                        .withValues(alpha: 0.5),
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
                                            onTap: () => _openLegalOverlay(
                                              'privacy',
                                            ),
                                            child: Text(
                                              'Privacy Policy',
                                              style: context.uiText.caption
                                                  .copyWith(
                                                    color: colors.primary,
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: context.fs(11.5),
                                                    decoration: TextDecoration
                                                        .underline,
                                                    decorationColor: colors
                                                        .primary
                                                        .withValues(alpha: 0.5),
                                                  ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const TextSpan(text: '.'),
                                    ],
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _showSocialToast(String provider) async {
    if (_isLoading || _throttleSecondsRemaining > 0) return;
    if (_selectedRole == UserRole.userAdmin) {
      setState(
        () => _errorText =
            'Admin accounts must sign in with email, password, and Admin Security Clearance Key.',
      );
      return;
    }
    if (!_acceptedTerms) {
      setState(() {
        _consentValidationTriggered = true;
        _errorText =
            'Please tick and accept the Terms of Service and Privacy Policy before signing in with $provider.';
      });
      return;
    }
    setState(() {
      _isLoading = true;
      _errorText = null;
    });
    try {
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
            fallbackMessage: 'Unable to complete Google sign-in. Please try again.',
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
