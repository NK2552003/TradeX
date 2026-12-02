import '../../widgets/help/cookie_preferences_dialog.dart';
import '../../widgets/help/publication_reader.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/core/privacy/legal_consent_record.dart';
import 'package:alphajournal/core/privacy/legal_consent_repository.dart';
import 'package:alphajournal/core/utils/file_download.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/settings/data/repositories/privacy_repository.dart';
import 'package:alphajournal/features/settings/models/privacy_settings_model.dart';
import 'package:alphajournal/features/settings/presentation/pages/shared/blocked_users_page.dart';
import 'package:alphajournal/features/settings/presentation/pages/shared/delete_account_page.dart';
import 'package:alphajournal/features/settings/presentation/widgets/settings_nav_row.dart';
import 'package:alphajournal/features/settings/presentation/widgets/settings_subpage_scope.dart';

class PrivacySettingsPage extends StatefulWidget {
  const PrivacySettingsPage({
    super.key,
    this.userRole = UserRole.customer,
    this.repository,
    this.legalConsentRepository,
    this.onAccountDeleted,
  });

  final UserRole userRole;
  final PrivacyRepository? repository;
  final LegalConsentRepository? legalConsentRepository;
  final VoidCallback? onAccountDeleted;

  @override
  State<PrivacySettingsPage> createState() => _PrivacySettingsPageState();
}

class _PrivacySettingsPageState extends State<PrivacySettingsPage> {
  late final PrivacyRepository _repo;
  late final LegalConsentRepository _legalConsentRepo;
  PrivacySettingsModel _settings = const PrivacySettingsModel();
  LegalConsentSummary _legalConsent = const LegalConsentSummary();
  DataExportRequest? _exportRequest;
  bool _loading = true;
  bool _requestingExport = false;
  bool _downloadingExport = false;

  @override
  void initState() {
    super.initState();
    _repo = widget.repository ?? PrivacyRepositoryImpl();
    _legalConsentRepo =
        widget.legalConsentRepository ?? LegalConsentRepositoryImpl.instance;
    _loadPrivacyData();
  }

  Future<void> _loadPrivacyData() async {
    setState(() => _loading = true);
    try {
      final s = await _repo.getPrivacySettings();
      final exp = await _repo.getDataExportStatus();
      final consent = await _legalConsentRepo.getConsentSummary();
      if (mounted) {
        setState(() {
          _settings = s;
          _exportRequest = exp;
          _legalConsent = consent;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _togglePublicJournals(bool val) async {
    final old = _settings;
    setState(() => _settings = _settings.copyWith(publicJournals: val));
    try {
      await _repo.setPublicJournalsDefault(val);
    } catch (e) {
      if (mounted) {
        setState(() => _settings = old);
        UiToast.show(
          context,
          title: 'Update Failed',
          message: 'Could not update public journal default setting.',
          intent: UiIntent.danger,
        );
      }
    }
  }

  Future<void> _togglePublicStats(bool val) async {
    final old = _settings;
    setState(() => _settings = _settings.copyWith(publicStatsEnabled: val));
    try {
      await _repo.setPublicStatsEnabled(val);
    } catch (e) {
      if (mounted) {
        setState(() => _settings = old);
        UiToast.show(
          context,
          title: 'Update Failed',
          message: 'Could not update public statistics sharing setting.',
          intent: UiIntent.danger,
        );
      }
    }
  }

  Future<void> _updateMessagePermission(String val) async {
    final old = _settings;
    setState(() => _settings = _settings.copyWith(messagePermission: val));
    try {
      await _repo.setMessagePermission(val);
      if (mounted) {
        final label = val == 'invited'
            ? 'Only Invited Traders'
            : val == 'followers'
            ? 'Followers Only'
            : 'Everyone';
        UiToast.show(
          context,
          title: 'Messaging Privacy Updated',
          message: 'Direct messaging restricted to: $label.',
          intent: UiIntent.info,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _settings = old);
        UiToast.show(
          context,
          title: 'Update Failed',
          message: 'Could not update direct messaging permissions.',
          intent: UiIntent.danger,
        );
      }
    }
  }

  Future<void> _toggleAllowMessageRequests(bool val) async {
    final old = _settings;
    setState(() => _settings = _settings.copyWith(allowMessageRequests: val));
    try {
      await _repo.setAllowMessageRequests(val);
    } catch (e) {
      if (mounted) {
        setState(() => _settings = old);
        UiToast.show(
          context,
          title: 'Update Failed',
          message: 'Could not update message requests preference.',
          intent: UiIntent.danger,
        );
      }
    }
  }

  Future<void> _toggleShowReadReceipts(bool val) async {
    final old = _settings;
    setState(() => _settings = _settings.copyWith(showReadReceipts: val));
    try {
      await _repo.setShowReadReceipts(val);
    } catch (e) {
      if (mounted) {
        setState(() => _settings = old);
        UiToast.show(
          context,
          title: 'Update Failed',
          message: 'Could not update read receipts preference.',
          intent: UiIntent.danger,
        );
      }
    }
  }

  Future<void> _toggleShowActivityStatus(bool val) async {
    final old = _settings;
    setState(() => _settings = _settings.copyWith(showActivityStatus: val));
    try {
      await _repo.setShowActivityStatus(val);
    } catch (e) {
      if (mounted) {
        setState(() => _settings = old);
        UiToast.show(
          context,
          title: 'Update Failed',
          message: 'Could not update online activity status preference.',
          intent: UiIntent.danger,
        );
      }
    }
  }

  Future<void> _toggleFilterSpamRequests(bool val) async {
    final old = _settings;
    setState(() => _settings = _settings.copyWith(filterSpamRequests: val));
    try {
      await _repo.setFilterSpamRequests(val);
    } catch (e) {
      if (mounted) {
        setState(() => _settings = old);
        UiToast.show(
          context,
          title: 'Update Failed',
          message: 'Could not update spam filtering preference.',
          intent: UiIntent.danger,
        );
      }
    }
  }

  Future<void> _handleRequestExport() async {
    setState(() => _requestingExport = true);
    try {
      final req = await _repo.requestDataExport();
      if (mounted) {
        setState(() {
          _exportRequest = req;
          _requestingExport = false;
        });
        UiToast.show(
          context,
          title: req.isReady ? 'Archive Ready' : 'Export Requested',
          message: req.isReady
              ? 'Your GDPR ZIP archive is packaged and ready to download.'
              : 'We are packaging your trading data archive.',
          intent: req.isReady ? UiIntent.success : UiIntent.info,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _requestingExport = false);
        UiToast.show(
          context,
          title: 'Export Failed',
          message: 'Unable to initiate export request.',
          intent: UiIntent.danger,
        );
      }
    }
  }

  Widget _buildDataExportControl() {
    if (_exportRequest == null || _exportRequest!.status == 'none') {
      return UiButton(
        label: 'Request Archive',
        variant: UiVariant.outline,
        size: UiSize.sm,
        loading: _requestingExport,
        onPressed: _handleRequestExport,
      );
    }

    if (_exportRequest!.isProcessing) {
      return Wrap(
        spacing: context.sp(context.ui.spacing.xs),
        runSpacing: context.sp(context.ui.spacing.xs),
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const UiBadge(
            label: 'Processing Archive...',
            intent: UiIntent.warning,
            size: UiSize.xs,
          ),
          UiButton(
            label: 'Check Status',
            variant: UiVariant.ghost,
            size: UiSize.xs,
            onPressed: _loadPrivacyData,
          ),
        ],
      );
    }

    if (_exportRequest!.isReady) {
      return Wrap(
        spacing: context.sp(context.ui.spacing.xs),
        runSpacing: context.sp(context.ui.spacing.xs),
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const UiBadge(
            label: 'Ready (ZIP)',
            intent: UiIntent.bullish,
            size: UiSize.xs,
          ),
          UiButton(
            label: 'Download ZIP',
            leadingIcon: Icons.download_rounded,
            variant: UiVariant.primary,
            intent: UiIntent.primary,
            size: UiSize.sm,
            loading: _downloadingExport,
            onPressed: _downloadingExport
                ? null
                : () async {
                    final request = _exportRequest!;
                    final uri = Uri.tryParse(request.downloadUrl ?? '');
                    final hasRemoteLink =
                        uri != null &&
                        uri.scheme == 'https' &&
                        uri.host.isNotEmpty &&
                        (request.expiresAt == null ||
                            request.expiresAt!.isAfter(DateTime.now()));
                    setState(() => _downloadingExport = true);
                    try {
                      if (hasRemoteLink) {
                        final launched = await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                        if (!launched) {
                          throw StateError('Unable to open download link');
                        }
                      } else {
                        final archive = await PrivacyRepositoryImpl.instance
                            .buildDataExportArchive();
                        await downloadBytesFile(
                          archive.bytes,
                          filename: archive.filename,
                          mimeType: 'application/zip',
                        );
                      }
                      if (mounted) {
                        UiToast.show(
                          context,
                          title: 'Download Started',
                          message: 'Your GDPR trading data ZIP is downloading.',
                          intent: UiIntent.success,
                        );
                      }
                    } catch (_) {
                      if (mounted) {
                        UiToast.show(
                          context,
                          title: 'Download unavailable',
                          message:
                              'Could not package or download the archive. Request a fresh export and retry.',
                          intent: UiIntent.warning,
                        );
                      }
                    } finally {
                      if (mounted) setState(() => _downloadingExport = false);
                    }
                  },
          ),
          UiIconButton(
            icon: Icons.refresh_rounded,
            size: UiSize.xs,
            tooltip: 'Regenerate archive',
            onPressed: _requestingExport ? null : _handleRequestExport,
          ),
        ],
      );
    }

    return UiButton(
      label: _exportRequest?.status == 'none'
          ? 'Request Export'
          : 'Retry Export',
      variant: UiVariant.outline,
      size: UiSize.sm,
      onPressed: _handleRequestExport,
    );
  }

  String _formatConsentTimestamp(DateTime dt) {
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '${AppTokens.shortDate(local)} at $hh:$mm';
  }

  void _showRevokeConsentDialog({required String initiatedByConsentType}) {
    if (widget.userRole == UserRole.userAdmin) {
      UiToast.show(
        context,
        title: 'Administrator Protection',
        message:
            'Another administrator must demote your role before revoking consent and deleting this account.',
        intent: UiIntent.warning,
      );
      return;
    }

    final confirmController = TextEditingController();
    String purgeCondition = 'immediate_purge';
    bool exportBeforeDelete = false;
    bool isSubmitting = false;
    String? submitError;

    final String initiatedLabel =
        initiatedByConsentType == LegalConsentConstants.termsConsentType
        ? 'Terms of Service'
        : 'Privacy Policy & DPDP Act Notice';

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          final isMatch =
              confirmController.text.trim().toUpperCase() == 'REVOKE';
          final spacing = context.sp(context.ui.spacing.sm);

          return UiDialog(
            title: 'Revoke Consent & Delete Account',
            content: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.52,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    UiCallout(
                      title: 'DPDP Act, 2023 — Right to Withdraw Consent',
                      message:
                          'You are withdrawing your consent to the $initiatedLabel. Because accepting both the Terms of Service and Privacy Policy is required to operate an AlphaJournal account, revoking consent immediately locks your account, halts processing, and initiates permanent account deletion and data erasure.',
                      intent: UiIntent.danger,
                    ),
                    SizedBox(height: spacing * 1.25),
                    UiField(
                      label: 'Account deletion timing',
                      child: UiRadioCardGroup<String>(
                        value: purgeCondition,
                        desktopColumns: 1,
                        tabletColumns: 1,
                        mobileColumns: 1,
                        onChanged: (v) =>
                            setDialogState(() => purgeCondition = v),
                        options: const [
                          UiOption<String>(
                            value: 'immediate_purge',
                            label: 'Immediate lock & review queue',
                            description:
                                'Lock account now and queue for permanent erasure upon administrator verification.',
                            icon: Icons.delete_forever_rounded,
                          ),
                          UiOption<String>(
                            value: 'after_30_day_grace',
                            label: '30-day grace period before erasure',
                            description:
                                'Lock account now and schedule permanent erasure after 30 days.',
                            icon: Icons.timer_outlined,
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: spacing),
                    UiCheckbox(
                      value: exportBeforeDelete,
                      onChanged: (v) =>
                          setDialogState(() => exportBeforeDelete = v),
                      label: 'Mark that I want a data archive record noted',
                    ),
                    SizedBox(height: spacing * 1.25),
                    UiField(
                      label: 'Type "REVOKE" to withdraw consent & delete account',
                      child: UiInput(
                        key: const ValueKey<String>(
                          'revoke-consent-confirm-input',
                        ),
                        hintText: 'REVOKE',
                        onChanged: (val) {
                          setDialogState(() {
                            confirmController.text = val;
                          });
                        },
                      ),
                    ),
                    if (submitError != null) ...[
                      SizedBox(height: spacing),
                      UiCallout(
                        title: 'Could not revoke consent',
                        message: submitError!,
                        intent: UiIntent.danger,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              UiButton(
                label: 'Cancel',
                variant: UiVariant.outline,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              UiButton(
                key: const ValueKey<String>('confirm-revoke-consent-button'),
                label: 'Revoke & Delete Account',
                intent: UiIntent.danger,
                variant: UiVariant.destructive,
                loading: isSubmitting,
                disabled: !isMatch,
                onPressed: () async {
                  setDialogState(() {
                    isSubmitting = true;
                    submitError = null;
                  });
                  try {
                    final result = await _legalConsentRepo
                        .revokeConsentAndDeleteAccount(
                          consentTypes: const <String>[
                            LegalConsentConstants.termsConsentType,
                            LegalConsentConstants.privacyConsentType,
                          ],
                          reason:
                              'Revoked $initiatedLabel under DPDP Act, 2023 Section 6(4)',
                          dataPurgeCondition: purgeCondition,
                          exportBeforeDelete: exportBeforeDelete,
                          userRole: widget.userRole.dbValue,
                        );
                    final refreshed =
                        await _legalConsentRepo.getConsentSummary();
                    if (ctx.mounted) {
                      Navigator.of(ctx).pop();
                    }
                    if (mounted) {
                      setState(() => _legalConsent = refreshed);
                      UiToast.show(
                        this.context,
                        title: 'Consent Revoked — Account Deletion Submitted',
                        message: result.deletionRequest.status == 'grace_period'
                            ? 'Your consent has been revoked and your account is locked for erasure after ${AppTokens.shortDate(result.deletionRequest.scheduledPurgeAt)}.'
                            : 'Your consent has been revoked and your account is locked for permanent erasure.',
                        intent: UiIntent.warning,
                      );
                      widget.onAccountDeleted?.call();
                    }
                  } catch (error) {
                    if (ctx.mounted) {
                      setDialogState(() {
                        isSubmitting = false;
                        submitError = error.toString().replaceFirst(
                          'Bad state: ',
                          '',
                        );
                      });
                    }
                  }
                },
              ),
            ],
          );
        },
      ),
    ).whenComplete(confirmController.dispose);
  }

  Widget _buildLegalConsentCard({
    required Key revokeButtonKey,
    required String title,
    required String documentId,
    required String consentType,
    required IconData icon,
    required LegalConsentItem? item,
    required String fallbackVersion,
  }) {
    final bool isRevoked = item?.isRevoked ?? false;
    final String version = (item?.documentVersion.isNotEmpty ?? false)
        ? item!.documentVersion
        : fallbackVersion;
    final String description = isRevoked
        ? 'Revoked on ${_formatConsentTimestamp(item!.revokedAt ?? item.acceptedAt)} · Account deletion initiated ($version).'
        : (item != null
              ? 'Accepted on ${_formatConsentTimestamp(item.acceptedAt)} · $version · Revoking deletes your account.'
              : 'Active under $version · Revoking consent initiates account deletion under DPDP Act, 2023.');

    return AppSettingCard(
      title: title,
      description: description,
      icon: icon,
      control: Wrap(
        spacing: context.sp(context.ui.spacing.xs),
        runSpacing: context.sp(context.ui.spacing.xs),
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          UiBadge(
            label: isRevoked ? 'Revoked' : 'Accepted',
            intent: isRevoked ? UiIntent.danger : UiIntent.bullish,
            size: UiSize.xs,
            variant: UiBadgeVariant.soft,
          ),
          UiButton(
            label: 'View',
            variant: UiVariant.outline,
            size: UiSize.sm,
            onPressed: () => PublicationReader.open(context, documentId),
          ),
          if (!isRevoked)
            UiButton(
              key: revokeButtonKey,
              label: 'Revoke',
              variant: UiVariant.outline,
              intent: UiIntent.danger,
              size: UiSize.sm,
              disabled: widget.userRole == UserRole.userAdmin,
              onPressed: () => _showRevokeConsentDialog(
                initiatedByConsentType: consentType,
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;

    if (_loading) {
      return UiSkeleton.settingsDetail(sections: 3, rowsPerSection: 3);
    }
    final double keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final bool isMobile = context.uiRes.isMobile;
    final double pagePad = context.sp(
      isMobile ? theme.spacing.md : theme.spacing.lg,
    );
    final double bottomInset = isMobile
        ? (keyboardInset > 0 ? keyboardInset + 24.0 : context.uiDockInset)
        : context.sp(theme.spacing.lg);

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        pagePad,
        MediaQuery.paddingOf(context).top + pagePad,
        pagePad,
        bottomInset,
      ),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // DPDP Act, 2023 Legal Agreements & Consent Withdrawal Section
              AppSettingsSectionBlock(
                title: 'Legal Agreements & DPDP Act, 2023 Consent',
                description:
                    'Review when you accepted our Terms of Service and Privacy Policy. Under Section 6(4) of the DPDP Act, 2023, you may revoke consent at any time — revoking mandatory consent deletes your account and erases your data.',
                children: [
                  _buildLegalConsentCard(
                    revokeButtonKey: const ValueKey<String>(
                      'privacy-revoke-terms-button',
                    ),
                    title: 'Terms of Service',
                    documentId: 'terms',
                    consentType: LegalConsentConstants.termsConsentType,
                    icon: Icons.gavel_rounded,
                    item: _legalConsent.termsConsent,
                    fallbackVersion: LegalConsentConstants.termsVersion,
                  ),
                  _buildLegalConsentCard(
                    revokeButtonKey: const ValueKey<String>(
                      'privacy-revoke-policy-button',
                    ),
                    title: 'Privacy Policy & DPDP Act Notice',
                    documentId: 'privacy',
                    consentType: LegalConsentConstants.privacyConsentType,
                    icon: Icons.verified_user_outlined,
                    item: _legalConsent.privacyConsent,
                    fallbackVersion: LegalConsentConstants.privacyVersion,
                  ),
                ],
              ),
              SizedBox(height: context.sp(theme.spacing.lg)),
              AppSettingCard(
                title: 'Cookie and advertising preferences',
                description:
                    'Review optional analytics, ads and affiliate attribution on this device.',
                icon: Icons.cookie_outlined,
                control: UiButton(
                  label: 'Manage choices',
                  variant: UiVariant.outline,
                  onPressed: () => CookiePreferencesDialog.show(context),
                ),
              ),
              UiGap.v(theme.spacing.md),
              // Visibility Section
              AppSettingsSectionBlock(
                title: 'Journal & Profile Visibility',
                description:
                    'Control who can discover and view your trades, strategies, and performance numbers.',
                children: [
                  AppSettingCard(
                    title: 'Make New Journals Public by Default',
                    description:
                        'When enabled, newly created trade logs will be shared to the community feed.',
                    icon: Icons.public_rounded,
                    control: UiSwitch(
                      value: _settings.publicJournals,
                      onChanged: _togglePublicJournals,
                    ),
                  ),
                  AppSettingCard(
                    title: 'Share P&L and Win Rate on Public Profile',
                    description:
                        'Display your overall verified Sharpe ratio, win rate, and profit factor to other users.',
                    icon: Icons.query_stats_rounded,
                    control: UiSwitch(
                      value: _settings.publicStatsEnabled,
                      onChanged: _togglePublicStats,
                    ),
                  ),
                ],
              ),
              SizedBox(height: context.sp(theme.spacing.lg)),

              // Direct Messages & Chat Privacy (Instagram-like message controls)
              AppSettingsSectionBlock(
                title: 'Direct Messages & Chat Privacy',
                description:
                    'Instagram-style message controls: decide who can send you direct messages, manage message requests, read receipts, and online status.',
                children: [
                  AppSettingCard(
                    title: 'Who Can Send You Messages',
                    description: _settings.messagePermission == 'invited'
                        ? 'Private mode: Only invited traders or accounts you follow can message you.'
                        : _settings.messagePermission == 'followers'
                        ? 'Followers only: Traders who don\'t follow you must submit a message request.'
                        : 'Public mode: Anyone in the trading network can send you direct messages.',
                    icon: Icons.chat_bubble_outline_rounded,
                    control: UiToggleGroup<String>(
                      expand: true,
                      value: _settings.messagePermission,
                      options: const <UiToggleOption<String>>[
                        UiToggleOption<String>(
                          label: 'Everyone',
                          value: 'everyone',
                          icon: Icons.public_rounded,
                        ),
                        UiToggleOption<String>(
                          label: 'Followers Only',
                          value: 'followers',
                          icon: Icons.people_outline_rounded,
                        ),
                        UiToggleOption<String>(
                          label: 'Only Invited',
                          value: 'invited',
                          icon: Icons.lock_outline_rounded,
                        ),
                      ],
                      onChanged: _updateMessagePermission,
                    ),
                  ),
                  AppSettingCard(
                    title: 'Allow Message Requests',
                    description:
                        'When enabled, traders you do not follow can send message requests for your approval.',
                    icon: Icons.mark_email_unread_outlined,
                    control: UiSwitch(
                      value: _settings.allowMessageRequests,
                      onChanged: _toggleAllowMessageRequests,
                    ),
                  ),
                  AppSettingCard(
                    title: 'Show Read Receipts (Seen Status)',
                    description:
                        'Allow other traders to see when you have viewed their incoming messages.',
                    icon: Icons.done_all_rounded,
                    control: UiSwitch(
                      value: _settings.showReadReceipts,
                      onChanged: _toggleShowReadReceipts,
                    ),
                  ),
                  AppSettingCard(
                    title: 'Show Active / Online Status',
                    description:
                        'Let accounts you message see when you are currently online and active on AlphaJournal.',
                    icon: Icons.circle,
                    control: UiSwitch(
                      value: _settings.showActivityStatus,
                      onChanged: _toggleShowActivityStatus,
                    ),
                  ),
                  AppSettingCard(
                    title: 'Spam & Low-Quality Message Filter',
                    description:
                        'Automatically filter out suspicious promotional spam, unverified pump bots, and scam messages.',
                    icon: Icons.filter_alt_outlined,
                    control: UiSwitch(
                      value: _settings.filterSpamRequests,
                      onChanged: _toggleFilterSpamRequests,
                    ),
                  ),
                ],
              ),
              SizedBox(height: context.sp(theme.spacing.lg)),

              // User Moderation Section
              AppSettingsSectionBlock(
                title: 'User Moderation & Blocking',
                description:
                    'Manage traders you have blocked from messaging you or seeing your activity.',
                children: [
                  SettingsNavRow(
                    title: 'Blocked Users',
                    subtitle:
                        'Review and unblock accounts you have previously restricted',
                    icon: Icons.block_rounded,
                    onTap: () {
                      openSettingsSubpage(
                        context,
                        title: 'Blocked Users',
                        subtitle: 'Review restricted and muted trader profiles',
                        icon: Icons.block_outlined,
                        page: BlockedUsersPage(repository: _repo),
                      );
                    },
                  ),
                ],
              ),
              SizedBox(height: context.sp(theme.spacing.lg)),

              // Data Export Section
              AppSettingsSectionBlock(
                title: 'Data Privacy & GDPR Export',
                description:
                    'Request a complete, machine-readable JSON/CSV archive of all your trades, strategies, and notes.',
                children: [
                  AppSettingCard(
                    title: 'Download Account Data Archive',
                    description: _exportRequest?.isReady == true
                        ? 'Archive generated and ready for secure download. Valid for 7 days.'
                        : 'Generates a ZIP containing journal CSVs, playbook JSONs, and backtest logs.',
                    icon: Icons.cloud_download_outlined,
                    control: _buildDataExportControl(),
                  ),
                  SettingsNavRow(
                    title: 'Delete Account & Conditional Data Purge',
                    subtitle:
                        'Permanently delete your account and select whether data is purged immediately or after a 30-day window',
                    icon: Icons.delete_forever_outlined,
                    isDestructive: true,
                    onTap: () {
                      openSettingsSubpage(
                        context,
                        title: 'Delete Account & Data Purge',
                        subtitle:
                            'Configure post-deletion data purge condition and close account',
                        icon: Icons.delete_forever_outlined,
                        page: DeleteAccountPage(
                          userRole: widget.userRole,
                          privacyRepository: _repo,
                          onAccountDeleted: widget.onAccountDeleted,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
