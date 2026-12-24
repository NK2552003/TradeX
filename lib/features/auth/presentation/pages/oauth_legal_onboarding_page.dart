import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/config/startup_ready.dart';
import 'package:alphajournal/core/privacy/legal_consent_record.dart';
import 'package:alphajournal/core/privacy/legal_consent_repository.dart';
import 'package:alphajournal/features/settings/presentation/widgets/help/publication_reader.dart';

/// Post-Google OAuth age verification (18+) & DPDP Act, 2023 legal consent gate.
///
/// Shown to Google OAuth users who signed in without yet recording a verified
/// 18+ Date of Birth and explicit affirmative Terms & Privacy Policy consent.
class OAuthLegalOnboardingPage extends StatefulWidget {
  const OAuthLegalOnboardingPage({
    super.key,
    required this.userId,
    required this.email,
    required this.displayName,
    required this.onCompleted,
    required this.onSignOut,
    this.initialTermsAccepted = false,
    this.initialPrivacyAccepted = false,
    this.legalConsentRepository,
  });

  final String userId;
  final String email;
  final String displayName;
  final VoidCallback onCompleted;
  final VoidCallback onSignOut;
  final bool initialTermsAccepted;
  final bool initialPrivacyAccepted;
  final LegalConsentRepository? legalConsentRepository;

  @override
  State<OAuthLegalOnboardingPage> createState() =>
      _OAuthLegalOnboardingPageState();
}

class _OAuthLegalOnboardingPageState extends State<OAuthLegalOnboardingPage> {
  late final LegalConsentRepository _legalRepo;
  final TextEditingController _dobController = TextEditingController();
  late bool _acceptedTerms;
  late bool _acceptedPrivacy;
  bool _consentValidationTriggered = false;
  bool _submitting = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _legalRepo =
        widget.legalConsentRepository ?? LegalConsentRepositoryImpl.instance;
    _acceptedTerms = widget.initialTermsAccepted;
    _acceptedPrivacy = widget.initialPrivacyAccepted;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) finishWebStartup();
    });
  }

  @override
  void dispose() {
    _dobController.dispose();
    super.dispose();
  }

  void _openLegalOverlay(String documentId) {
    PublicationReader.openLegalConsentOverlay(
      context,
      initialDocumentId: documentId,
      termsAccepted: _acceptedTerms,
      privacyAccepted: _acceptedPrivacy,
      onAcceptTerms: () {
        if (!mounted) return;
        setState(() {
          _acceptedTerms = true;
          if (_acceptedTerms && _acceptedPrivacy) {
            _consentValidationTriggered = false;
          }
        });
      },
      onAcceptPrivacy: () {
        if (!mounted) return;
        setState(() {
          _acceptedPrivacy = true;
          if (_acceptedTerms && _acceptedPrivacy) {
            _consentValidationTriggered = false;
          }
        });
      },
    );
  }

  Future<void> _handleComplete() async {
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
    if (!_acceptedTerms || !_acceptedPrivacy) {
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
      _submitting = true;
    });

    try {
      await _legalRepo.completeOAuthLegalOnboarding(
        dateOfBirth: parsedDob,
        userId: widget.userId,
        termsVersion: LegalConsentConstants.termsVersion,
        privacyVersion: LegalConsentConstants.privacyVersion,
        source: 'oauth_signup',
      );
      if (!mounted) return;
      setState(() => _submitting = false);
      UiToast.show(
        context,
        title: 'Verification Complete',
        message: 'Your 18+ eligibility and DPDP Act consents have been saved.',
        intent: UiIntent.success,
      );
      widget.onCompleted();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorText = error.toString().replaceFirst('Bad state: ', '');
      });
    }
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

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final bool termsMissing = _consentValidationTriggered && !_acceptedTerms;
    final bool privacyMissing =
        _consentValidationTriggered && !_acceptedPrivacy;

    return Scaffold(
      key: const ValueKey<String>('oauth-legal-onboarding-page'),
      backgroundColor: colors.background,
      body: AlphaThreadBackdrop.auth(
        phase: 41.7,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: EdgeInsets.all(context.sp(theme.spacing.lg)),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: context.sz(520)),
                child: UiCard(
                  variant: UiCardVariant.surface,
                  child: Padding(
                    padding: EdgeInsets.all(context.sp(theme.spacing.xl)),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: context.sp(theme.spacing.sm),
                          runSpacing: context.sp(theme.spacing.xs),
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const AppLogoMark(size: 22),
                                SizedBox(width: context.sp(theme.spacing.xs)),
                                Text(
                                  'AlphaJournal',
                                  style: context.uiText.bodyStrong.copyWith(
                                    fontSize: context.fs(16),
                                  ),
                                ),
                              ],
                            ),
                            const UiBadge(
                              label: 'Google Account',
                              intent: UiIntent.primary,
                              size: UiSize.xs,
                              variant: UiBadgeVariant.soft,
                            ),
                          ],
                        ),
                        SizedBox(height: context.sp(theme.spacing.lg)),
                        Text(
                          'Complete your account setup',
                          style: context.uiText.display.copyWith(
                            fontSize: context.fs(24),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        SizedBox(height: context.sp(theme.spacing.xxs)),
                        Text(
                          'Signed in as ${widget.email.isNotEmpty ? widget.email : widget.displayName}. Before entering your workspace, confirm your Date of Birth (18+) and accept our legal agreements.',
                          style: context.uiText.body.copyWith(
                            color: colors.foregroundMuted,
                            fontSize: context.fs(13.5),
                          ),
                        ),
                        SizedBox(height: context.sp(theme.spacing.md)),
                        if (_errorText != null) ...[
                          UiCallout(
                            title: 'Verification Required',
                            message: _errorText!,
                            intent: UiIntent.danger,
                          ),
                          SizedBox(height: context.sp(theme.spacing.md)),
                        ],
                        UiField(
                          label: 'Date of Birth (18+ required)',
                          required: true,
                          helper:
                              'Google Sign-In does not share your birthday by default. Type DD/MM/YYYY or tap the calendar icon (DPDP Act, 2023 Section 9).',
                          child: UiInput(
                            key: const ValueKey<String>(
                              'oauth-onboarding-dob-input',
                            ),
                            controller: _dobController,
                            hintText: 'DD/MM/YYYY (e.g. 15/08/1998)',
                            leadingIcon: Icons.cake_outlined,
                            keyboardType: TextInputType.text,
                            suffix: UiIconButton(
                              key: const ValueKey<String>(
                                'oauth-onboarding-dob-calendar-button',
                              ),
                              icon: Icons.calendar_month_outlined,
                              tooltip: 'Select date of birth',
                              size: UiSize.sm,
                              onPressed: _pickDateOfBirth,
                            ),
                          ),
                        ),
                        SizedBox(height: context.sp(theme.spacing.md)),
                        Container(
                          padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
                          decoration: BoxDecoration(
                            color: colors.surfaceMuted.withValues(alpha: 0.45),
                            borderRadius: context.radius(theme.radii.md),
                            border: Border.all(
                              color: (termsMissing || privacyMissing)
                                  ? colors.destructive
                                  : colors.border,
                              width: (termsMissing || privacyMissing)
                                  ? theme.borders.thick
                                  : theme.borders.hairline,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              UiCheckbox(
                                key: const ValueKey<String>(
                                  'oauth-accept-terms-checkbox',
                                ),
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
                                  if (_acceptedTerms && _acceptedPrivacy) {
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
                                            behavior: HitTestBehavior.opaque,
                                            onTap: () =>
                                                _openLegalOverlay('terms'),
                                            child: Text(
                                              'Terms of Service',
                                              style: context.uiText.caption
                                                  .copyWith(
                                                    color: colors.primary,
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: context.fs(12.5),
                                                    decoration: TextDecoration
                                                        .underline,
                                                  ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              SizedBox(height: context.sp(theme.spacing.sm)),
                              UiCheckbox(
                                key: const ValueKey<String>(
                                  'oauth-accept-privacy-checkbox',
                                ),
                                asCard: true,
                                density: UiDensity.compact,
                                value: _acceptedPrivacy,
                                error: privacyMissing,
                                errorText: privacyMissing
                                    ? 'Please accept the Privacy Policy & DPDP Act Notice.'
                                    : null,
                                semanticLabel:
                                    'Accept Privacy Policy and DPDP Act Notice',
                                onChanged: (v) => setState(() {
                                  _acceptedPrivacy = v;
                                  if (_acceptedTerms && _acceptedPrivacy) {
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
                                            behavior: HitTestBehavior.opaque,
                                            onTap: () =>
                                                _openLegalOverlay('privacy'),
                                            child: Text(
                                              'Privacy Policy',
                                              style: context.uiText.caption
                                                  .copyWith(
                                                    color: colors.primary,
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: context.fs(12.5),
                                                    decoration: TextDecoration
                                                        .underline,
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
                                    'Revocable anytime in Settings → Privacy (which deletes your account).',
                              ),
                            ],
                          ),
                        ),
                        SizedBox(height: context.sp(theme.spacing.lg)),
                        UiButton(
                          key: const ValueKey<String>(
                            'oauth-onboarding-submit-button',
                          ),
                          label: _submitting
                              ? 'Saving Verification…'
                              : 'Confirm & Continue to Workspace',
                          variant: UiVariant.primary,
                          intent: UiIntent.primary,
                          size: UiSize.lg,
                          expand: true,
                          loading: _submitting,
                          onPressed: _submitting ? null : _handleComplete,
                        ),
                        SizedBox(height: context.sp(theme.spacing.sm)),
                        UiButton(
                          label: 'Cancel & Sign Out',
                          variant: UiVariant.ghost,
                          intent: UiIntent.neutral,
                          size: UiSize.md,
                          expand: true,
                          alignment: Alignment.center,
                          onPressed: _submitting ? null : widget.onSignOut,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
