import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/config/cross_subdomain_storage.dart';
// Both unified libraries are required by the project UI contract.
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/core/platform/browser_install.dart';
import 'package:alphajournal/core/privacy/consent_preferences.dart';
import 'package:alphajournal/features/affiliate_program/data/affiliate_attribution.dart';
import 'cookie_preferences_dialog.dart';
import 'install_app_card.dart';

/// A route-local host providing Navigator context for the shared web bottom
/// drawers (privacy choices and app installation) and rendering a persistent
/// minimal floating dock bar below sites and subsites until the user accepts.
class BrowserExperienceGate extends StatefulWidget {
  const BrowserExperienceGate({
    super.key,
    required this.child,
    this.suggestInstall = true,
    this.consentController,
    this.forceWebForTest = false,
    this.forceInstallAvailableForTest = false,
    this.initialPromptDelay = const Duration(seconds: 2),
  });

  final Widget child;
  final bool suggestInstall;
  final ConsentController? consentController;

  /// Test-only hooks so widget tests can verify web drawer and persistent
  /// minimal bottom-bar flows on non-web Flutter test bindings.
  final bool forceWebForTest;
  final bool forceInstallAvailableForTest;
  final Duration initialPromptDelay;

  @override
  State<BrowserExperienceGate> createState() => _BrowserExperienceGateState();
}

class _BrowserExperienceGateState extends State<BrowserExperienceGate> {
  static bool _noticePresented = false;
  static bool _dialogOpen = false;
  bool _ready = false;
  bool _consentInitialized = false;
  bool _installBusy = false;
  Timer? _delay;

  bool get _isWebActive => kIsWeb || widget.forceWebForTest;

  ConsentController get _consent =>
      widget.consentController ?? ConsentController.instance;

  @override
  void initState() {
    super.initState();
    if (!_isWebActive) return;
    _consent.addListener(_onStateChanged);
    BrowserInstall.instance.addListener(_onInstallChanged);
    unawaited(_hydrateConsentOnly());
    _delay = Timer(widget.initialPromptDelay, _start);
  }

  Future<void> _hydrateConsentOnly() async {
    await _consent.initialize();
    if (!mounted) return;
    setState(() => _consentInitialized = true);
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  void _onInstallChanged() {
    if (mounted) setState(() {});
    _suggestInstall();
  }

  Future<void> _start() async {
    await _consent.initialize();
    if (!mounted) return;
    setState(() => _consentInitialized = true);

    final noticeAlreadyDismissed =
        CrossSubdomainState.getFlag(ConsentController.dismissedNoticeKey) ==
        '1';
    if (_consent.needsChoice &&
        !noticeAlreadyDismissed &&
        !_noticePresented &&
        !_dialogOpen) {
      _noticePresented = true;
      await _openCookieDrawer(manage: false);
    }
    if (!mounted) return;

    // A referral in the current URL is captured only after affirmative choice.
    final referral = Uri.base.queryParameters['ref'];
    if (referral != null && _consent.value.affiliate) {
      await AffiliateAttribution.capture(
        referral,
        Uri.base.queryParameters['utm_campaign'],
      );
    }
    _ready = true;
    BrowserInstall.instance.refresh();
    if (mounted) setState(() {});
    _suggestInstall();
  }

  Future<void> _openCookieDrawer({required bool manage}) async {
    if (_dialogOpen || !mounted) return;
    setState(() => _dialogOpen = true);
    try {
      await CookiePreferencesDialog.show(
        context,
        manage: manage,
        controller: _consent,
      );
      if (_consent.needsChoice) {
        CrossSubdomainState.setFlag(
          ConsentController.dismissedNoticeKey,
          '1',
          maxAgeDays: 7,
        );
      }
    } finally {
      _dialogOpen = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _openInstallDrawer() async {
    if (_dialogOpen || !mounted) return;
    setState(() => _dialogOpen = true);
    try {
      await InstallAppCard.showPromptDrawer(context);
    } finally {
      BrowserInstall.instance.dismiss();
      _dialogOpen = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _acceptOptionalCookies() async {
    await _consent.save(
      const ConsentPreferences(
        analytics: true,
        advertising: true,
        personalizedAds: true,
        affiliate: true,
      ),
    );
    if (!mounted) return;
    setState(() {});
    _suggestInstall();
  }

  Future<void> _rejectOptionalCookies() async {
    await _consent.save(const ConsentPreferences());
    if (!mounted) return;
    setState(() {});
    _suggestInstall();
  }

  Future<void> _triggerQuickInstall() async {
    if (_installBusy) return;
    if (!BrowserInstall.instance.available) {
      await _openInstallDrawer();
      return;
    }
    setState(() => _installBusy = true);
    try {
      await BrowserInstall.instance.prompt();
    } finally {
      if (mounted) setState(() => _installBusy = false);
    }
  }

  void _suggestInstall() {
    if (!_ready ||
        !mounted ||
        !widget.suggestInstall ||
        _dialogOpen ||
        _consent.needsChoice ||
        !BrowserInstall.instance.canSuggest ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    setState(() => _dialogOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      var shown = false;
      try {
        BrowserInstall.instance.refresh();
        if (mounted &&
            widget.suggestInstall &&
            !_consent.needsChoice &&
            BrowserInstall.instance.canSuggest) {
          shown = true;
          await InstallAppCard.showPromptDrawer(context);
        }
      } finally {
        if (shown) {
          BrowserInstall.instance.dismiss();
        }
        _dialogOpen = false;
        if (mounted) setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    if (_isWebActive) {
      _consent.removeListener(_onStateChanged);
      BrowserInstall.instance.removeListener(_onInstallChanged);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isWebActive) return widget.child;

    final bool showMinimalCookieBar =
        _consentInitialized && !_dialogOpen && _consent.needsChoice;
    final bool installAvailable =
        BrowserInstall.instance.available ||
        widget.forceInstallAvailableForTest;
    final bool showMinimalInstallBar =
        !showMinimalCookieBar &&
        !_dialogOpen &&
        widget.suggestInstall &&
        !BrowserInstall.instance.installed &&
        installAvailable;

    if (!showMinimalCookieBar && !showMinimalInstallBar) {
      return widget.child;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Expanded(child: widget.child),
        Material(
          type: MaterialType.transparency,
          child: showMinimalCookieBar
              ? _MinimalWebPromptBar(
                  key: const ValueKey<String>('web-minimal-cookie-bar'),
                  leading: Icon(
                    Icons.shield_outlined,
                    size: context.sz(16),
                    color: context.ui.colors.foreground,
                  ),
                  label: 'Privacy & cookie choices',
                  subtitle: 'Essential storage active · Optional storage stays off until allowed',
                  primaryLabel: 'Accept',
                  primaryLoading: _consent.saving,
                  onPrimary: _acceptOptionalCookies,
                  secondaryLabel: 'Reject',
                  onSecondary: _rejectOptionalCookies,
                  tertiaryLabel: 'Manage',
                  onTertiary: () => _openCookieDrawer(manage: true),
                  onBarTap: () => _openCookieDrawer(manage: false),
                )
              : _MinimalWebPromptBar(
                  key: const ValueKey<String>('web-minimal-install-bar'),
                  leading: AppLogoMark(
                    size: context.sz(18),
                    rounded: true,
                  ),
                  label: 'Install AlphaJournal app',
                  subtitle: 'Open straight from your dock or home screen',
                  primaryLabel: 'Install',
                  primaryLoading: _installBusy,
                  onPrimary: _triggerQuickInstall,
                  tertiaryLabel: 'Details',
                  onTertiary: _openInstallDrawer,
                  onBarTap: _openInstallDrawer,
                ),
        ),
      ],
    );
  }
}

/// Docked minimal bottom lip rendered cleanly below sites and subsites
/// whenever the user dismissed the cookie consent or install drawer without
/// accepting yet — rounded top corners echo the expandable drawer sheet, and
/// inner controls adapt cleanly across mobile and desktop widths.
class _MinimalWebPromptBar extends StatelessWidget {
  const _MinimalWebPromptBar({
    super.key,
    required this.leading,
    required this.label,
    required this.primaryLabel,
    required this.onPrimary,
    this.subtitle,
    this.primaryLoading = false,
    this.secondaryLabel,
    this.onSecondary,
    this.tertiaryLabel,
    this.onTertiary,
    this.onBarTap,
  });

  final Widget leading;
  final String label;
  final String? subtitle;
  final String primaryLabel;
  final VoidCallback onPrimary;
  final bool primaryLoading;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final String? tertiaryLabel;
  final VoidCallback? onTertiary;
  final VoidCallback? onBarTap;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;
    final bool isDark = theme.brightness == Brightness.dark;
    final bool isMobile = context.uiRes.isMobile;
    final double safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    final BorderRadius topRadius = BorderRadius.vertical(
      top: Radius.circular(isMobile ? 20 : 24),
    );
    final Color borderColor = colors.borderStrong.withValues(
      alpha: isDark ? 0.62 : 0.78,
    );

    return DecoratedBox(
      key: const ValueKey<String>('web-minimal-prompt-surface'),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: topRadius,
        border: Border(
          top: BorderSide(color: borderColor, width: theme.borders.hairline),
          left: BorderSide(color: borderColor, width: theme.borders.hairline),
          right: BorderSide(color: borderColor, width: theme.borders.hairline),
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.08),
            blurRadius: 18,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: topRadius,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            isMobile ? 16 : 32,
            10,
            isMobile ? 16 : 32,
            10 + safeBottom,
          ),
          child: Center(
            heightFactor: 1.0,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1160),
              child: LayoutBuilder(
                builder: (BuildContext ctx, BoxConstraints constraints) {
                  final bool compact = constraints.maxWidth < 600;
                  final Widget actionButtons = Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (tertiaryLabel != null && onTertiary != null) ...<Widget>[
                        UiButton(
                          label: tertiaryLabel!,
                          variant: UiVariant.ghost,
                          size: UiSize.xs,
                          rounded: false,
                          expandOnMobile: false,
                          onPressed: primaryLoading ? null : onTertiary,
                        ),
                        SizedBox(width: ctx.sp(theme.spacing.xs)),
                      ],
                      if (secondaryLabel != null &&
                          onSecondary != null) ...<Widget>[
                        UiButton(
                          label: secondaryLabel!,
                          variant: UiVariant.soft,
                          size: UiSize.xs,
                          rounded: false,
                          expandOnMobile: false,
                          onPressed: primaryLoading ? null : onSecondary,
                        ),
                        SizedBox(width: ctx.sp(theme.spacing.xs)),
                      ],
                      UiButton(
                        label: primaryLabel,
                        variant: UiVariant.primary,
                        size: UiSize.xs,
                        rounded: false,
                        expandOnMobile: false,
                        loading: primaryLoading,
                        onPressed: primaryLoading ? null : onPrimary,
                      ),
                    ],
                  );

                  final Widget labelGroup = GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: primaryLoading ? null : onBarTap,
                    child: MouseRegion(
                      cursor: onBarTap != null
                          ? SystemMouseCursors.click
                          : MouseCursor.defer,
                      child: Row(
                        mainAxisSize: compact
                            ? MainAxisSize.max
                            : MainAxisSize.min,
                        children: <Widget>[
                          leading,
                          SizedBox(width: ctx.sp(theme.spacing.sm)),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: ctx.uiText.caption.copyWith(
                                    fontSize: ctx.fs(12.8),
                                    fontWeight: FontWeight.w700,
                                    color: colors.foreground,
                                  ),
                                ),
                                if (!compact &&
                                    subtitle != null &&
                                    subtitle!.isNotEmpty)
                                  Text(
                                    subtitle!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: ctx.uiText.caption.copyWith(
                                      fontSize: ctx.fs(11.4),
                                      color: colors.foregroundSubtle,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );

                  if (compact) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        labelGroup,
                        SizedBox(height: ctx.sp(theme.spacing.xs)),
                        Align(
                          alignment: Alignment.centerRight,
                          child: actionButtons,
                        ),
                      ],
                    );
                  }

                  return Row(
                    children: <Widget>[
                      Expanded(child: labelGroup),
                      SizedBox(width: ctx.sp(theme.spacing.md)),
                      actionButtons,
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
