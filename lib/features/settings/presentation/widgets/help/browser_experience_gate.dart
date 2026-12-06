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

/// Route-local host for web privacy choices and app-installation prompts.
///
/// Renders non-blocking floating overlays inside a [Stack] so the underlying
/// app viewport never shifts or collides with sidebar controls:
/// - **App install**: sleek top-right floating toast popover with a dismiss
///   button (`Not now` + `×`) that automatically collapses after 10 seconds.
/// - **Cookie choices**: compact bottom-right floating popover (bottom-center
///   on narrow mobile) with quick `Manage`, `Reject`, `Accept`, and dismiss
///   controls, plus full half-to-full [CookiePreferencesDialog] drawer access.
class BrowserExperienceGate extends StatefulWidget {
  const BrowserExperienceGate({
    super.key,
    required this.child,
    this.suggestInstall = true,
    this.consentController,
    this.forceWebForTest = false,
    this.forceInstallAvailableForTest = false,
    this.initialPromptDelay = const Duration(milliseconds: 600),
    this.installAutoCollapseDuration = const Duration(seconds: 10),
  });

  final Widget child;
  final bool suggestInstall;
  final ConsentController? consentController;

  /// Test-only hooks so widget tests can verify web toast and cookie popover
  /// flows on non-web Flutter test bindings.
  final bool forceWebForTest;
  final bool forceInstallAvailableForTest;
  final Duration initialPromptDelay;
  final Duration installAutoCollapseDuration;

  @override
  State<BrowserExperienceGate> createState() => _BrowserExperienceGateState();
}

class _BrowserExperienceGateState extends State<BrowserExperienceGate> {
  static bool _dialogOpen = false;
  bool _consentInitialized = false;
  bool _installBusy = false;
  bool _installToastReady = false;
  bool _installToastCollapsed = false;
  bool _cookiePopoverDismissed = false;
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
    _cookiePopoverDismissed =
        CrossSubdomainState.getFlag(ConsentController.dismissedNoticeKey) ==
        '1';
    unawaited(_hydrateConsentOnly());
    _delay = Timer(widget.initialPromptDelay, _start);
  }

  Future<void> _hydrateConsentOnly() async {
    await _consent.initialize();
    if (!mounted) return;
    setState(() {
      _consentInitialized = true;
      if (!_consent.needsChoice) {
        _cookiePopoverDismissed = false;
      }
    });
  }

  void _onStateChanged() {
    if (!mounted) return;
    setState(() {
      if (!_consent.needsChoice) {
        _cookiePopoverDismissed = false;
        _installToastReady = true;
      }
    });
  }

  void _onInstallChanged() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _start() async {
    await _consent.initialize();
    if (!mounted) return;

    // A referral in the current URL is captured only after affirmative choice.
    final referral = Uri.base.queryParameters['ref'];
    if (referral != null && _consent.value.affiliate) {
      await AffiliateAttribution.capture(
        referral,
        Uri.base.queryParameters['utm_campaign'],
      );
    }
    BrowserInstall.instance.refresh();
    if (!mounted) return;
    setState(() {
      _consentInitialized = true;
      _installToastReady = true;
    });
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
    } finally {
      _dialogOpen = false;
      if (mounted) {
        setState(() {
          if (!_consent.needsChoice) {
            _installToastReady = true;
          }
        });
      }
    }
  }

  void _dismissCookiePopover() {
    CrossSubdomainState.setFlag(
      ConsentController.dismissedNoticeKey,
      '1',
      maxAgeDays: 7,
    );
    if (!mounted) return;
    setState(() {
      _cookiePopoverDismissed = true;
      _installToastReady = true;
    });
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
    setState(() {
      _cookiePopoverDismissed = false;
      _installToastReady = true;
    });
  }

  Future<void> _rejectOptionalCookies() async {
    await _consent.save(const ConsentPreferences());
    if (!mounted) return;
    setState(() {
      _cookiePopoverDismissed = false;
      _installToastReady = true;
    });
  }

  Future<void> _triggerQuickInstall() async {
    if (_installBusy) return;
    if (!BrowserInstall.instance.available) {
      if (_dialogOpen || !mounted) return;
      setState(() => _dialogOpen = true);
      try {
        await InstallAppCard.showPromptDrawer(context);
      } finally {
        _dialogOpen = false;
        if (mounted) {
          setState(() => _installToastCollapsed = true);
        }
      }
      return;
    }
    setState(() => _installBusy = true);
    try {
      final result = await BrowserInstall.instance.prompt();
      if (result == 'accepted' || result == 'dismissed') {
        BrowserInstall.instance.dismiss();
        if (mounted) setState(() => _installToastCollapsed = true);
      }
    } finally {
      if (mounted) setState(() => _installBusy = false);
    }
  }

  void _dismissInstallToast({required bool persist}) {
    if (persist) {
      BrowserInstall.instance.dismiss();
    }
    if (!mounted) return;
    setState(() => _installToastCollapsed = true);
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

    final bool showCookiePopover =
        _consentInitialized &&
        !_dialogOpen &&
        _consent.needsChoice &&
        !_cookiePopoverDismissed;

    final bool installEligible =
        BrowserInstall.instance.canSuggest ||
        widget.forceInstallAvailableForTest;
    final bool showInstallToast =
        !showCookiePopover &&
        !_dialogOpen &&
        _installToastReady &&
        !_installToastCollapsed &&
        widget.suggestInstall &&
        !BrowserInstall.instance.installed &&
        installEligible;

    final bool hasOverlay = showCookiePopover || showInstallToast;
    double safeTop = 0;
    double safeBottom = 0;
    bool narrowInstall = false;
    bool narrowCookie = false;
    double installMaxWidth = 560;
    double cookieMaxWidth = 520;
    if (hasOverlay) {
      final MediaQueryData mq = MediaQuery.of(context);
      final double viewportWidth = mq.size.width;
      safeTop = mq.viewPadding.top;
      safeBottom = mq.viewPadding.bottom;
      narrowInstall = viewportWidth < 560;
      narrowCookie = viewportWidth < 640;
      installMaxWidth =
          (viewportWidth - (narrowInstall ? 24 : 32)).clamp(260.0, 560.0);
      cookieMaxWidth =
          (viewportWidth - (narrowCookie ? 24 : 40)).clamp(260.0, 520.0);
    }

    // Always keep the same Stack shape on web so showing/dismissing the cookie
    // popover or install toast never unmounts and remounts `widget.child`
    // (AuthWrapper / AppScaffold / AccountAccessGate) mid-startup.
    return Stack(
      fit: StackFit.passthrough,
      children: <Widget>[
        widget.child,
        if (showInstallToast)
          Positioned(
            top: safeTop + (narrowInstall ? 12 : 16),
            right: narrowInstall ? 12 : 16,
            left: narrowInstall ? 12 : null,
            child: Material(
              type: MaterialType.transparency,
              child: _FloatingInstallToast(
                key: const ValueKey<String>('web-install-toast'),
                maxWidth: installMaxWidth,
                busy: _installBusy,
                autoCollapseDuration: widget.installAutoCollapseDuration,
                onInstall: _triggerQuickInstall,
                onDismiss: () => _dismissInstallToast(persist: true),
                onAutoCollapse: () => _dismissInstallToast(persist: false),
              ),
            ),
          ),
        if (showCookiePopover)
          Positioned(
            bottom: safeBottom + (narrowCookie ? 14 : 20),
            right: narrowCookie ? 12 : 20,
            left: narrowCookie ? 12 : null,
            child: Material(
              type: MaterialType.transparency,
              child: _FloatingCookiePopover(
                key: const ValueKey<String>('web-minimal-cookie-bar'),
                maxWidth: cookieMaxWidth,
                saving: _consent.saving,
                onAccept: _acceptOptionalCookies,
                onReject: _rejectOptionalCookies,
                onManage: () => _openCookieDrawer(manage: true),
                onCardTap: () => _openCookieDrawer(manage: false),
                onDismiss: _dismissCookiePopover,
              ),
            ),
          ),
      ],
    );
  }
}

/// Top-right floating installation toast modeled on the sculpted pill popover:
/// rounded `22px` surface, framed 48×48 icon badge with live accent status dot,
/// pill `Not now` + `Install` actions, explicit `×` dismiss icon, hover-aware
/// 10-second auto-collapse timer, and subtle bottom progress indicator.
class _FloatingInstallToast extends StatefulWidget {
  const _FloatingInstallToast({
    super.key,
    required this.maxWidth,
    required this.busy,
    required this.autoCollapseDuration,
    required this.onInstall,
    required this.onDismiss,
    required this.onAutoCollapse,
  });

  final double maxWidth;
  final bool busy;
  final Duration autoCollapseDuration;
  final VoidCallback onInstall;
  final VoidCallback onDismiss;
  final VoidCallback onAutoCollapse;

  @override
  State<_FloatingInstallToast> createState() => _FloatingInstallToastState();
}

class _FloatingInstallToastState extends State<_FloatingInstallToast>
    with TickerProviderStateMixin {
  late final AnimationController _entryController;
  late final Animation<double> _slideCurve;
  late final Animation<double> _fadeCurve;
  late final AnimationController _countdownController;
  Timer? _reducedMotionTimer;
  bool _hovered = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _entryController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
      reverseDuration: const Duration(milliseconds: 220),
    );
    _slideCurve = CurvedAnimation(
      parent: _entryController,
      curve: const Cubic(0.2, 0.9, 0.3, 1.04),
      reverseCurve: Curves.easeInCubic,
    );
    _fadeCurve = CurvedAnimation(
      parent: _entryController,
      curve: const Interval(0.0, 0.65, curve: Curves.easeOut),
      reverseCurve: Curves.easeIn,
    );

    _countdownController = AnimationController(
      vsync: this,
      duration: widget.autoCollapseDuration,
    )..addStatusListener(_onCountdownStatus);

    _entryController.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _startCountdownIfNeeded();
  }

  @override
  void didUpdateWidget(covariant _FloatingInstallToast oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.busy != oldWidget.busy) {
      if (widget.busy) {
        _pauseCountdown();
      } else if (!_hovered && !_closing) {
        _resumeCountdown();
      }
    }
  }

  void _startCountdownIfNeeded() {
    if (_closing || widget.autoCollapseDuration <= Duration.zero) return;
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) {
      _entryController.value = 1.0;
      _reducedMotionTimer ??= Timer(
        widget.autoCollapseDuration,
        () => _collapse(auto: true),
      );
      return;
    }
    if (!_countdownController.isAnimating &&
        _countdownController.value == 0.0 &&
        !_hovered &&
        !widget.busy) {
      _countdownController.forward();
    }
  }

  void _pauseCountdown() {
    _reducedMotionTimer?.cancel();
    _reducedMotionTimer = null;
    if (_countdownController.isAnimating) {
      _countdownController.stop(canceled: false);
    }
  }

  void _resumeCountdown() {
    if (_closing || widget.busy || widget.autoCollapseDuration <= Duration.zero) {
      return;
    }
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) {
      _reducedMotionTimer?.cancel();
      _reducedMotionTimer = Timer(
        widget.autoCollapseDuration,
        () => _collapse(auto: true),
      );
      return;
    }
    if (!_countdownController.isAnimating &&
        _countdownController.value < 1.0) {
      _countdownController.forward();
    }
  }

  void _onCountdownStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      unawaited(_collapse(auto: true));
    }
  }

  Future<void> _collapse({required bool auto}) async {
    if (_closing || !mounted) return;
    _closing = true;
    _pauseCountdown();
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (!reduceMotion && _entryController.value > 0.0) {
      try {
        await _entryController.reverse();
      } catch (_) {}
    }
    if (!mounted) return;
    if (auto) {
      widget.onAutoCollapse();
    } else {
      widget.onDismiss();
    }
  }

  @override
  void dispose() {
    _reducedMotionTimer?.cancel();
    _countdownController.removeStatusListener(_onCountdownStatus);
    _countdownController.dispose();
    _entryController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;
    final bool isDark = theme.brightness == Brightness.dark;
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
    final BorderRadius cardRadius = BorderRadius.circular(context.sz(22));
    final Color accentColor = colors.focusRing;

    final Widget card = Semantics(
      container: true,
      label: 'Install AlphaJournal',
      child: MouseRegion(
        onEnter: (_) {
          _hovered = true;
          _pauseCountdown();
        },
        onExit: (_) {
          _hovered = false;
          _resumeCountdown();
        },
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: widget.maxWidth),
          child: DecoratedBox(
            key: const ValueKey<String>('web-install-toast-surface'),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: isDark
                    ? <Color>[
                        colors.surfaceHover,
                        colors.surface,
                      ]
                    : <Color>[
                        colors.surface,
                        colors.background,
                      ],
              ),
              borderRadius: cardRadius,
              border: Border.all(
                color: colors.borderStrong.withValues(
                  alpha: isDark ? 0.62 : 0.80,
                ),
                width: theme.borders.hairline,
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.62 : 0.14),
                  blurRadius: 36,
                  offset: const Offset(0, 14),
                ),
                BoxShadow(
                  color: accentColor.withValues(alpha: isDark ? 0.11 : 0.06),
                  blurRadius: 28,
                  offset: const Offset(0, -1),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: cardRadius,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  LayoutBuilder(
                    builder: (BuildContext ctx, BoxConstraints constraints) {
                      final bool enlargedText =
                          MediaQuery.textScalerOf(ctx).scale(14.0) > 17.0;
                      final bool compact =
                          constraints.maxWidth < 480 || enlargedText;
                      final Widget iconBadge = _PopoverIconBadge(
                        accentColor: accentColor,
                        size: ctx.sz(48),
                        child: AppLogoMark(
                          size: ctx.sz(26),
                          rounded: false,
                        ),
                      );
                      final Widget copyBlock = Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            'Install AlphaJournal',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ctx.uiText.bodyStrong.copyWith(
                              fontSize: ctx.fs(15.0),
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.15,
                              color: colors.foreground,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Launch instantly from your dock or home screen',
                            maxLines: compact ? 2 : 1,
                            overflow: TextOverflow.ellipsis,
                            style: ctx.uiText.caption.copyWith(
                              fontSize: ctx.fs(12.8),
                              color: colors.foregroundMuted,
                              height: 1.35,
                            ),
                          ),
                        ],
                      );
                      final Widget closeBtn = UiIconButton(
                        key: const ValueKey<String>('web-install-toast-dismiss'),
                        icon: Icons.close_rounded,
                        tooltip: 'Dismiss install prompt',
                        size: UiSize.xs,
                        rounded: true,
                        onPressed: widget.busy
                            ? null
                            : () => _collapse(auto: false),
                      );
                      final Widget notNowBtn = UiButton(
                        label: 'Not now',
                        variant: compact ? UiVariant.outline : UiVariant.ghost,
                        size: UiSize.sm,
                        rounded: true,
                        expand: compact,
                        alignment: Alignment.center,
                        onPressed: widget.busy
                            ? null
                            : () => _collapse(auto: false),
                      );
                      final Widget installBtn = UiButton(
                        label: 'Install',
                        variant: UiVariant.primary,
                        size: UiSize.sm,
                        rounded: true,
                        expand: compact,
                        alignment: Alignment.center,
                        loading: widget.busy,
                        onPressed: widget.busy ? null : widget.onInstall,
                      );

                      if (compact) {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  iconBadge,
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: copyBlock,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  closeBtn,
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: <Widget>[
                                  Expanded(child: notNowBtn),
                                  const SizedBox(width: 8),
                                  Expanded(child: installBtn),
                                ],
                              ),
                            ],
                          ),
                        );
                      }

                      return Padding(
                        padding: const EdgeInsets.fromLTRB(16, 13, 12, 13),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: <Widget>[
                            iconBadge,
                            const SizedBox(width: 14),
                            Expanded(child: copyBlock),
                            const SizedBox(width: 10),
                            notNowBtn,
                            const SizedBox(width: 6),
                            installBtn,
                            const SizedBox(width: 4),
                            closeBtn,
                          ],
                        ),
                      );
                    },
                  ),
                  // Subtle auto-collapse countdown bar along the bottom edge.
                  if (!reduceMotion &&
                      widget.autoCollapseDuration > Duration.zero)
                    AnimatedBuilder(
                      animation: _countdownController,
                      builder: (BuildContext ctx, Widget? _) {
                        final double remaining =
                            (1.0 - _countdownController.value).clamp(0.0, 1.0);
                        return SizedBox(
                          height: 2,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: remaining,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: accentColor.withValues(
                                    alpha: isDark ? 0.65 : 0.55,
                                  ),
                                ),
                                child: const SizedBox.expand(),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (reduceMotion) return card;

    return FadeTransition(
      opacity: _fadeCurve,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, -0.35),
          end: Offset.zero,
        ).animate(_slideCurve),
        child: card,
      ),
    );
  }
}

/// Floating bottom-right cookie choices popover (bottom-center on mobile) using
/// the same sculpted `22px` floating card craft as [_FloatingInstallToast] so
/// it never squishes the viewport or overlaps the left sidebar avatar tooltip.
class _FloatingCookiePopover extends StatelessWidget {
  const _FloatingCookiePopover({
    super.key,
    required this.maxWidth,
    required this.saving,
    required this.onAccept,
    required this.onReject,
    required this.onManage,
    required this.onCardTap,
    required this.onDismiss,
  });

  final double maxWidth;
  final bool saving;
  final VoidCallback onAccept;
  final VoidCallback onReject;
  final VoidCallback onManage;
  final VoidCallback onCardTap;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;
    final bool isDark = theme.brightness == Brightness.dark;
    final BorderRadius cardRadius = BorderRadius.circular(context.sz(22));
    final Color accentColor = colors.focusRing;

    return Semantics(
      container: true,
      label: 'Privacy and cookie choices',
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: DecoratedBox(
          key: const ValueKey<String>('web-minimal-prompt-surface'),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: isDark
                  ? <Color>[
                      colors.surfaceHover,
                      colors.surface,
                    ]
                  : <Color>[
                      colors.surface,
                      colors.background,
                    ],
            ),
            borderRadius: cardRadius,
            border: Border.all(
              color: colors.borderStrong.withValues(
                alpha: isDark ? 0.62 : 0.80,
              ),
              width: theme.borders.hairline,
            ),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.58 : 0.14),
                blurRadius: 34,
                offset: const Offset(0, 12),
              ),
              BoxShadow(
                color: accentColor.withValues(alpha: isDark ? 0.08 : 0.04),
                blurRadius: 24,
                offset: const Offset(0, -1),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: cardRadius,
            child: LayoutBuilder(
              builder: (BuildContext ctx, BoxConstraints constraints) {
                final bool enlargedText =
                    MediaQuery.textScalerOf(ctx).scale(14.0) > 17.0;
                final bool compact =
                    constraints.maxWidth < 460 || enlargedText;
                final bool stackedActions =
                    constraints.maxWidth < 360 || enlargedText;
                final Widget badge = _PopoverIconBadge(
                  accentColor: accentColor,
                  size: ctx.sz(44),
                  child: Icon(
                    Icons.shield_outlined,
                    size: ctx.sz(21),
                    color: colors.foreground,
                  ),
                );
                final Widget headerCopy = GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: saving ? null : onCardTap,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          'Privacy & cookie choices',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ctx.uiText.bodyStrong.copyWith(
                            fontSize: ctx.fs(14.5),
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.15,
                            color: colors.foreground,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Essential storage active · Optional stays off until allowed',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: ctx.uiText.caption.copyWith(
                            fontSize: ctx.fs(12.4),
                            color: colors.foregroundMuted,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                );

                final Widget closeBtn = UiIconButton(
                  key: const ValueKey<String>('web-cookie-popover-dismiss'),
                  icon: Icons.close_rounded,
                  tooltip: 'Dismiss cookie notice',
                  size: UiSize.xs,
                  rounded: true,
                  onPressed: saving ? null : onDismiss,
                );
                final Widget manageBtn = UiButton(
                  label: 'Manage',
                  variant: compact ? UiVariant.outline : UiVariant.ghost,
                  size: UiSize.sm,
                  rounded: true,
                  expand: compact,
                  alignment: Alignment.center,
                  onPressed: saving ? null : onManage,
                );
                final Widget rejectBtn = UiButton(
                  label: 'Reject',
                  variant: UiVariant.soft,
                  size: UiSize.sm,
                  rounded: true,
                  expand: compact,
                  alignment: Alignment.center,
                  onPressed: saving ? null : onReject,
                );
                final Widget acceptBtn = UiButton(
                  label: 'Accept',
                  variant: UiVariant.primary,
                  size: UiSize.sm,
                  rounded: true,
                  expand: compact,
                  alignment: Alignment.center,
                  loading: saving,
                  onPressed: saving ? null : onAccept,
                );

                return Padding(
                  padding: EdgeInsets.fromLTRB(
                    compact ? 14 : 16,
                    14,
                    12,
                    14,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          badge,
                          const SizedBox(width: 12),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 1),
                              child: headerCopy,
                            ),
                          ),
                          const SizedBox(width: 4),
                          closeBtn,
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (stackedActions)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            acceptBtn,
                            const SizedBox(height: 6),
                            Row(
                              children: <Widget>[
                                Expanded(child: manageBtn),
                                const SizedBox(width: 6),
                                Expanded(child: rejectBtn),
                              ],
                            ),
                          ],
                        )
                      else if (compact)
                        Row(
                          children: <Widget>[
                            Expanded(child: manageBtn),
                            const SizedBox(width: 6),
                            Expanded(child: rejectBtn),
                            const SizedBox(width: 6),
                            Expanded(child: acceptBtn),
                          ],
                        )
                      else
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: <Widget>[
                            manageBtn,
                            const SizedBox(width: 6),
                            rejectBtn,
                            const SizedBox(width: 6),
                            acceptBtn,
                          ],
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Framed rounded-square icon tile (`borderRadius: 14`) with the signature
/// `6px` glowing accent dot in its bottom-right corner.
class _PopoverIconBadge extends StatelessWidget {
  const _PopoverIconBadge({
    required this.accentColor,
    required this.size,
    required this.child,
  });

  final Color accentColor;
  final double size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;
    final bool isDark = theme.brightness == Brightness.dark;

    return SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isDark ? colors.background : colors.surfaceMuted,
          borderRadius: BorderRadius.circular(context.sz(14)),
          border: Border.all(
            color: colors.borderStrong.withValues(alpha: isDark ? 0.65 : 0.8),
            width: theme.borders.hairline,
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            child,
            Positioned(
              right: 7,
              bottom: 7,
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: accentColor,
                  shape: BoxShape.circle,
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: accentColor.withValues(alpha: 0.85),
                      blurRadius: 8,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
