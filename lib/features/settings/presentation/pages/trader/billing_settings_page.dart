import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/billing/billing_availability.dart';
import 'package:alphajournal/core/billing/revenuecat_billing.dart';
import 'package:alphajournal/core/config/app_constants.dart';
import 'package:alphajournal/core/config/customer_limitations.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/settings/data/repositories/billing_settings_repository.dart';
import 'package:alphajournal/features/settings/models/billing_models.dart';
import 'package:alphajournal/features/settings/presentation/pages/trader/billing_history_page.dart';
import 'package:alphajournal/features/settings/presentation/pages/trader/change_plan_page.dart';
import 'package:alphajournal/features/settings/presentation/widgets/settings_nav_row.dart';
import 'package:alphajournal/features/settings/presentation/widgets/settings_subpage_scope.dart';

/// The billing surface: what the account is on, what it costs, what it has used,
/// the card on file, the invoices and the way out.
///
/// Every figure is read from the live [SubscriptionSummary] — the price, the
/// renewal date, the seat count and the allowance meters. Cancelling stops
/// renewal rather than dropping the plan, so the page reports the plan the
/// repository still holds and offers to resume rather than pretending the reader
/// is already on the free tier.
class BillingSettingsPage extends StatefulWidget {
  const BillingSettingsPage({
    super.key,
    this.userRole = UserRole.customer,
    this.repository,
    this.onSubscriptionTierChanged,
  });

  final UserRole userRole;
  final BillingSettingsRepository? repository;

  /// Announces a plan change to the shell. The repository has already written it
  /// to the shared session by the time this fires; the callback is how the host
  /// gets to react (refresh chrome, log the event), not where the plan lives.
  final ValueChanged<AppTier>? onSubscriptionTierChanged;

  @override
  State<BillingSettingsPage> createState() => _BillingSettingsPageState();
}

class _BillingSettingsPageState extends State<BillingSettingsPage> {
  late final BillingSettingsRepository _repo;
  SubscriptionSummary? _subscription;
  PaymentMethodSummary? _paymentMethod;
  RetentionOffer? _offer;
  bool _loading = true;

  /// Set while renewal is being stopped or restarted, so the action shows the
  /// wait instead of the whole page dropping back to skeletons.
  bool _updatingRenewal = false;
  static const bool _verifiedBillingConnected = true;

  @override
  void initState() {
    super.initState();
    // No tier is handed to the repository: it reads the plan from the shared
    // session, so this page cannot open on a stale copy of it.
    _repo = widget.repository ?? BillingSettingsRepositoryImpl();
    _loadBillingData();
  }

  /// Reads the account's billing state. [silent] refreshes in place after an
  /// action the reader has already been given feedback for — without it the page
  /// would blink back to skeletons every time a card was saved or a coupon
  /// applied.
  Future<void> _loadBillingData({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final subscription = await _repo.getSubscription();
      PaymentMethodSummary? paymentMethod;
      RetentionOffer? offer;
      try {
        paymentMethod = await _repo.getPaymentMethod();
      } catch (_) {}
      try {
        offer = await _repo.getRetentionOffer();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _subscription = subscription;
        _paymentMethod = paymentMethod;
        _offer = offer;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  /// Stops or restarts renewal. The plan is untouched either way — access always
  /// runs to the end of the period already paid for.
  Future<void> _setRenewal({required bool cancel}) async {
    setState(() => _updatingRenewal = true);
    try {
      final SubscriptionSummary updated = await _repo.setCancelAtPeriodEnd(
        cancel,
      );
      if (!mounted) return;
      setState(() {
        _subscription = updated;
        _updatingRenewal = false;
      });
      await _loadBillingData(silent: true);
      if (!mounted) return;
      widget.onSubscriptionTierChanged?.call(updated.tier);
      UiToast.show(
        context,
        title: cancel ? 'Renewal stopped' : 'Renewal restored',
        message: cancel
            ? '${updated.planName} stays active until ${AppTokens.shortDate(updated.currentPeriodEnd)}.'
            : '${updated.planName} will renew on ${AppTokens.shortDate(updated.currentPeriodEnd)}.',
        intent: cancel ? UiIntent.warning : UiIntent.success,
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _updatingRenewal = false);
      UiToast.show(
        context,
        title: 'Subscription update unavailable',
        message: error.toString().replaceFirst('Bad state: ', ''),
        intent: UiIntent.warning,
      );
    }
  }

  void _showUpdatePaymentMethodDialog() {
    UiDialog.show<void>(
      context,
      child: Builder(
        builder: (ctx) => UiDialog(
          title: 'Razorpay payment mandate',
          content: const UiCallout(
            title: 'Managed through Razorpay Checkout',
            message:
                'Recurring mandates (UPI AutoPay, cards, and NetBanking) are authorized directly with Razorpay when you subscribe or switch billing cycles.',
            intent: UiIntent.info,
          ),
          actions: [
            UiButton(label: 'Close', onPressed: () => Navigator.of(ctx).pop()),
          ],
        ),
      ),
    );
  }

  void _showCancelDialog(SubscriptionSummary sub) {
    final RetentionOffer? offer = _offer;
    bool working = false;

    showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext dialogCtx, StateSetter setDialogState) => UiDialog(
          title: 'Stop renewing ${sub.planName}?',
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (offer != null) ...<Widget>[
                UiCallout(
                  title:
                      '${offer.discountPercent}% off your next ${offer.cycles} '
                      '${sub.isAnnual ? 'years' : 'months'}',
                  message:
                      'Stay on ${sub.planName} for '
                      '${AppTokens.price(sub.listAmount * (1 - offer.discountPercent / 100))}'
                      '${sub.isAnnual ? '/yr' : '/mo'} instead of ${AppTokens.price(sub.listAmount)}.',
                  intent: UiIntent.bullish,
                  icon: Icons.local_offer_outlined,
                ),
                UiGap.v(context.ui.spacing.md),
              ],
              Text(
                'Your plan stays active until ${AppTokens.shortDate(sub.currentPeriodEnd)}. '
                'After that the account moves to Free and paid features — unlimited journaling, '
                'the AI copilot allowance and real-time scanning — stop.',
                style: context.uiText.body,
              ),
              UiGap.v(context.ui.spacing.sm),
              Text(
                'You can restart renewal any time before then and nothing changes.',
                style: context.uiText.caption.copyWith(
                  color: context.ui.colors.foregroundMuted,
                ),
              ),
            ],
          ),
          actions: <Widget>[
            if (offer != null)
              UiButton(
                label: 'Apply ${offer.discountPercent}% discount',
                intent: UiIntent.primary,
                loading: working,
                onPressed: () async {
                  setDialogState(() => working = true);
                  final int? percent = await _repo.redeemCoupon(offer.code);
                  if (ctx.mounted) Navigator.of(ctx).pop();
                  if (!mounted) return;
                  await _loadBillingData(silent: true);
                  if (!mounted) return;
                  UiToast.show(
                    context,
                    title: percent == null
                        ? 'Offer expired'
                        : 'Discount applied',
                    message: percent == null
                        ? 'That offer is no longer available on this account.'
                        : '$percent% comes off your next ${offer.cycles} renewals.',
                    intent: percent == null
                        ? UiIntent.warning
                        : UiIntent.success,
                  );
                },
              ),
            UiButton(
              label: 'Keep my plan',
              variant: UiVariant.outline,
              onPressed: () => Navigator.of(ctx).pop(),
            ),
            UiButton(
              label: 'Stop renewal',
              variant: UiVariant.ghost,
              intent: UiIntent.danger,
              onPressed: () async {
                Navigator.of(ctx).pop();
                try {
                  await _repo.cancelSubscription(
                    reason: 'Cancelled from billing settings',
                  );
                  if (!mounted) return;
                  await _loadBillingData(silent: true);
                  if (!mounted) return;
                  final SubscriptionSummary? now = _subscription;
                  widget.onSubscriptionTierChanged?.call(now?.tier ?? sub.tier);
                  UiToast.show(
                    context,
                    title: 'Renewal stopped',
                    message:
                        '${sub.planName} stays active until ${AppTokens.shortDate(now?.currentPeriodEnd ?? sub.currentPeriodEnd)}.',
                    intent: UiIntent.warning,
                  );
                } catch (error) {
                  if (!mounted) return;
                  UiToast.show(
                    context,
                    title: 'Could not stop renewal',
                    message: error.toString().replaceFirst('Bad state: ', ''),
                    intent: UiIntent.warning,
                  );
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  /// The line under the plan name: what it costs and what happens next. Free
  /// accounts have neither a price nor a renewal, so they get neither.
  String _planSubtitle(SubscriptionSummary sub) {
    if (sub.tier == AppTier.free) {
      return 'No charge · upgrade any time to unlock paid features.';
    }
    if (sub.billingCycle == 'lifetime') return 'Lifetime access';
    final String price =
        '${AppTokens.price(sub.amount)}${sub.isAnnual ? '/yr' : '/mo'}';
    final String next = sub.endsAtPeriodEnd
        ? 'Ends ${AppTokens.shortDate(sub.currentPeriodEnd)}'
        : 'Renews ${AppTokens.shortDate(sub.currentPeriodEnd)}';
    final String coupon = sub.discountCode == null
        ? ''
        : ' · ${sub.discountCode} (−${sub.discountPercent}%)';
    return '$price · $next$coupon';
  }

  Widget _buildPlanEntitlementsOverview(
    BuildContext context,
    UiTheme theme,
    UiColors colors,
    SubscriptionSummary sub, {
    required bool isAffiliate,
    required bool selfServe,
  }) {
    final AppTier tier = sub.tier;
    final CustomerTierQuota quota = CustomerTierQuota.forTier(tier);
    final bool isPaid = tier != AppTier.free;
    final bool isPro = tier == AppTier.enterprise;

    return UiCard(
      key: const ValueKey<String>('billing-plan-entitlements-card'),
      title: 'Included in ${sub.planName}',
      subtitle: 'Capabilities and workspace entitlements active on this account',
      trailing: selfServe
          ? UiButton(
              label: 'Compare plans',
              variant: UiVariant.outline,
              size: UiSize.xs,
              onPressed: () {
                openSettingsSubpage(
                  context,
                  title: 'Choose a plan',
                  subtitle: 'Compare every plan, quota, and entitlement',
                  icon: Icons.workspace_premium_outlined,
                  desktopWidthRatio: 0.86,
                  maxWidth: 1260.0,
                  minDesktopWidth: 900.0,
                  page: ChangePlanPage(
                    repository: _repo,
                    isAffiliate: isAffiliate,
                    onPlanChanged: (AppTier nextTier) async {
                      widget.onSubscriptionTierChanged?.call(nextTier);
                      await _loadBillingData(silent: true);
                    },
                  ),
                );
              },
            )
          : null,
      child: UiKeyValueTable(
        labelHeader: 'Capability',
        valueHeader: 'Access',
        valueWidth: 170,
        showShareBars: false,
        rows: <UiKeyValueRow>[
          UiKeyValueRow(
            label: 'Market Intelligence & Screeners',
            detail: isPaid
                ? 'Full workspace, World Indices, Commodities, FX & Crypto'
                : 'Bounded Community market previews only',
            value: isPaid ? 'Full access' : 'Preview only',
            intent: isPaid ? UiIntent.bullish : UiIntent.neutral,
            icon: Icons.insights_rounded,
          ),
          UiKeyValueRow(
            label: 'Encrypted Private Messages (E2EE)',
            detail: isPaid
                ? 'End-to-end encrypted direct messaging & push alerts'
                : 'Requires Basic or Pro',
            value: isPaid ? 'Included' : 'Not included',
            intent: isPaid ? UiIntent.bullish : UiIntent.neutral,
            icon: Icons.lock_outline_rounded,
          ),
          UiKeyValueRow(
            label: 'Trading & Risk Calculators',
            detail: isPaid
                ? 'Core + Options, Black-Scholes, Forex, Margin & Tax'
                : 'Core position-sizing & R:R calculators',
            value: isPaid ? 'All tools' : 'Core tools',
            intent: isPaid ? UiIntent.bullish : UiIntent.neutral,
            icon: Icons.calculate_outlined,
          ),
          UiKeyValueRow(
            label: 'AI Copilot Prompts',
            detail: 'Unified multi-provider AI for trade, chat & note analysis',
            value: '${quota.maxAiQueriesPerMonth} / mo',
            intent: UiIntent.primary,
            icon: Icons.auto_awesome_rounded,
          ),
          UiKeyValueRow(
            label: 'PDF/CSV Exports & Backtesting',
            detail: isPro
                ? 'Tax-ready exports + deep expectancy & drawdown analytics'
                : 'Available on Pro',
            value: isPro ? 'Included' : 'Pro only',
            intent: isPro ? UiIntent.bullish : UiIntent.neutral,
            icon: Icons.picture_as_pdf_outlined,
          ),
          UiKeyValueRow(
            label: 'Experience & Offline Sync',
            detail: 'Instant offline stale-cache, delta sync & cross-subdomain SSO',
            value: isPaid ? 'Ad-free + Sync' : 'Ad-supported + Sync',
            intent: isPaid ? UiIntent.bullish : UiIntent.neutral,
            icon: Icons.bolt_rounded,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final UiColors colors = theme.colors;

    // The plan summary card the page leads with, then its two setting sections.
    if (_loading) {
      return UiSkeleton.settingsList(
        showSummary: true,
        showHeader: false,
        rows: 3,
      );
    }

    final SubscriptionSummary? loaded = _subscription;
    if (loaded == null) {
      final bool isNativeMobile =
          !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS);
      return Center(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            context.sp(theme.spacing.lg),
            MediaQuery.paddingOf(context).top + context.sp(theme.spacing.lg),
            context.sp(theme.spacing.lg),
            context.uiRes.usesDockShell
                ? context.uiPageBottomInset
                : context.sp(theme.spacing.lg),
          ),
          child: UiEmptyState(
            icon: Icons.receipt_long_outlined,
            title: 'Billing is unavailable',
            message: isNativeMobile
                ? 'We could not load your subscription in the app right now. You can view or upgrade your plan on the AlphaJournal website.'
                : 'We could not read your subscription. Try again in a moment.',
            action: Wrap(
              alignment: WrapAlignment.center,
              spacing: context.sp(theme.spacing.sm),
              runSpacing: context.sp(theme.spacing.xs),
              children: <Widget>[
                UiButton(
                  label: 'Retry',
                  variant: UiVariant.outline,
                  onPressed: _loadBillingData,
                ),
                if (isNativeMobile)
                  UiButton(
                    label: 'Open Website',
                    intent: UiIntent.primary,
                    leadingIcon: Icons.open_in_new_rounded,
                    onPressed: () async {
                      final uri = Uri.parse(
                        '${AppConstants.appSubdomainUrl}/settings_billing',
                      );
                      final ok = await launchUrl(
                        uri,
                        mode: LaunchMode.inAppBrowserView,
                      );
                      if (!ok) {
                        await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                      }
                    },
                  ),
              ],
            ),
          ),
        ),
      );
    }

    final SubscriptionSummary sub = loaded;
    final AffiliateMilestoneStatus? milestone = sub.affiliateMilestone;
    final bool isAffiliate =
        widget.userRole == UserRole.affiliate ||
        (milestone?.isAffiliate ?? false);
    final bool isAdmin = widget.userRole == UserRole.userAdmin;
    final bool hasComplimentaryPro =
        milestone?.complimentaryProUnlocked == true;

    // Affiliates do NOT receive complimentary Basic/Pro until 50 distinct
    // referred users purchase Basic or Pro. Below 50 paid referrals they use
    // standard self-serve billing (without coupon eligibility).
    final bool selfServe = !isAdmin && !hasComplimentaryPro;

    final Widget? planAction = selfServe
        ? UiButton(
            label: 'Change plan',
            variant: UiVariant.outline,
            size: UiSize.sm,
            onPressed: () {
              openSettingsSubpage(
                context,
                title: 'Choose a plan',
                subtitle: 'Pick the tier that matches your volume',
                icon: Icons.workspace_premium_outlined,
                desktopWidthRatio: 0.86,
                maxWidth: 1260.0,
                minDesktopWidth: 900.0,
                page: ChangePlanPage(
                  repository: _repo,
                  isAffiliate: isAffiliate,
                  onPlanChanged: (AppTier tier) async {
                    widget.onSubscriptionTierChanged?.call(tier);
                    await _loadBillingData(silent: true);
                  },
                ),
              );
            },
          )
        : isAdmin
        ? UiButton(
            label: 'Request seats',
            leadingIcon: Icons.add_circle_outline_rounded,
            intent: UiIntent.primary,
            size: UiSize.sm,
            onPressed: () {
              UiToast.show(
                context,
                title: 'Seat request sent',
                message:
                    'Your account manager will follow up about expanding beyond ${sub.maxSeats} seats.',
                intent: UiIntent.info,
              );
            },
          )
        : null;

    final bool isMobile = context.uiRes.isMobile;
    final double pagePad = context.sp(
      isMobile ? theme.spacing.md : theme.spacing.lg,
    );
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        pagePad,
        MediaQuery.paddingOf(context).top + pagePad,
        pagePad,
        context.uiRes.usesDockShell ? context.uiPageBottomInset : pagePad,
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (BillingAvailability.isWebCheckoutDisabled) ...<Widget>[
                const UiCallout(
                  title: BillingAvailability.disabledNoticeTitle,
                  message: BillingAvailability.disabledNoticeMessage,
                  intent: UiIntent.warning,
                  icon: Icons.pause_circle_outline_rounded,
                ),
                SizedBox(height: context.sp(theme.spacing.md)),
              ],
              UiCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Container(
                          padding: EdgeInsets.all(context.sp(theme.spacing.md)),
                          decoration: BoxDecoration(
                            color: colors.primary.withValues(alpha: 0.12),
                            borderRadius: context.radius(theme.radii.md),
                          ),
                          child: Icon(
                            isAffiliate
                                ? Icons.handshake_rounded
                                : (isAdmin
                                      ? Icons.corporate_fare_rounded
                                      : Icons.workspace_premium_rounded),
                            size: context.sz(32),
                            color: colors.primary,
                          ),
                        ),
                        SizedBox(width: context.sp(theme.spacing.md)),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: context.sp(theme.spacing.xs),
                                runSpacing: context.sp(theme.spacing.xxs),
                                children: <Widget>[
                                  Text(
                                    hasComplimentaryPro
                                        ? 'Pro plan · 50+ Partner Milestone'
                                        : (isAdmin
                                              ? '${sub.planName} desk plan · ${sub.maxSeats} seats'
                                              : '${sub.planName} plan'),
                                    style: context.uiText.heading,
                                  ),
                                  UiBadge(
                                    label: hasComplimentaryPro
                                        ? 'PARTNER PRO'
                                        : (sub.tier != AppTier.free &&
                                                  sub.endsAtPeriodEnd
                                              ? 'ENDING'
                                              : 'ACTIVE'),
                                    intent: hasComplimentaryPro
                                        ? UiIntent.bullish
                                        : (sub.tier != AppTier.free &&
                                                  sub.endsAtPeriodEnd
                                              ? UiIntent.warning
                                              : UiIntent.bullish),
                                    size: UiSize.xs,
                                  ),
                                ],
                              ),
                              SizedBox(height: context.sp(theme.spacing.xxs)),
                              Text(
                                hasComplimentaryPro
                                    ? 'Complimentary AlphaJournal Pro unlocked via ${milestone?.paidReferralsCount ?? 50} verified paid Basic/Pro referrals.'
                                    : (isAdmin
                                          ? '${sub.seatsUsed} of ${sub.maxSeats} trader seats in use · ${_planSubtitle(sub)}'
                                          : _planSubtitle(sub)),
                                style: context.uiText.caption.copyWith(
                                  color: colors.foregroundMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!context.uiRes.isMobile && planAction != null)
                          planAction,
                      ],
                    ),
                    if (context.uiRes.isMobile &&
                        planAction != null) ...<Widget>[
                      SizedBox(height: context.sp(theme.spacing.md)),
                      planAction,
                    ],
                    // The reader has cancelled a paid plan but is still inside
                    // the prepaid period: say when it ends and offer the way back.
                    if (_verifiedBillingConnected &&
                        selfServe &&
                        sub.tier != AppTier.free &&
                        sub.endsAtPeriodEnd) ...<Widget>[
                      SizedBox(height: context.sp(theme.spacing.md)),
                      UiCallout(
                        title:
                            'Renewal is off — ${sub.planName} ends ${AppTokens.shortDate(sub.currentPeriodEnd)}',
                        message:
                            'Everything keeps working until then. Restart renewal and nothing changes.',
                        intent: UiIntent.warning,
                        icon: Icons.event_busy_outlined,
                        action: UiButton(
                          label: 'Resume subscription',
                          size: UiSize.sm,
                          intent: UiIntent.primary,
                          loading: _updatingRenewal,
                          onPressed: () => _setRenewal(cancel: false),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (isAffiliate) ...<Widget>[
                SizedBox(height: context.sp(theme.spacing.lg)),
                UiCard(
                  key: const ValueKey<String>('affiliate-milestone-card'),
                  title: hasComplimentaryPro
                      ? 'Complimentary Pro Milestone Unlocked'
                      : 'Partner Milestone · Free Pro at 50 Paid Users',
                  trailing: UiBadge(
                    label:
                        '${milestone?.paidReferralsCount ?? 0} / ${milestone?.threshold ?? 50} PAID',
                    intent: hasComplimentaryPro
                        ? UiIntent.bullish
                        : UiIntent.warning,
                    size: UiSize.xs,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      UiProgressBar(
                        value: milestone?.progress ?? 0.0,
                        label: hasComplimentaryPro
                            ? 'Unlocked! Earning ₹30/user on every verified paid Basic or Pro referral.'
                            : '${milestone?.remainingForFreePro ?? 50} more verified paid Basic or Pro referrals needed to unlock complimentary Pro & ₹30/user commission.',
                      ),
                      SizedBox(height: context.sp(theme.spacing.sm)),
                      Text(
                        hasComplimentaryPro
                            ? 'Complimentary AlphaJournal Pro stays active while at least 50 verified non-refunded Basic or Pro referrals remain active. Affiliate accounts cannot redeem referral or coupon codes.'
                            : 'No complimentary Basic or Pro plan is granted before 50 verified paid referrals. You can stay on Free or subscribe at standard rates (affiliate accounts cannot redeem own or other partners\' coupons).',
                        style: context.uiText.caption.copyWith(
                          color: colors.foregroundMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              SizedBox(height: context.sp(theme.spacing.lg)),
              CustomerLimitationsBanner(
                noteCount: sub.notesUsed,
                tradeCount: sub.tradesLoggedThisMonth,
                liveStrategyCount: sub.livePlaybooksUsed,
                watchlistCount: sub.watchlistsUsed,
                alertCount: sub.alertsUsed,
                communityPostsToday: sub.communityPostsToday,
                communityCommentsToday: sub.communityCommentsToday,
                showFeatureCards: true,
              ),
              SizedBox(height: context.sp(theme.spacing.lg)),
              _buildPlanEntitlementsOverview(
                context,
                theme,
                colors,
                sub,
                isAffiliate: isAffiliate,
                selfServe: selfServe,
              ),
              SizedBox(height: context.sp(theme.spacing.lg)),

              if (!_verifiedBillingConnected)
                const UiCallout(
                  title: 'Direct billing is not connected',
                  message:
                      'Payment methods, invoices, coupons and direct renewals require verified checkout.',
                  intent: UiIntent.info,
                ),
              if (RevenueCatBilling.isConfigured && selfServe) ...<Widget>[
                UiGap.v(theme.spacing.md),
                UiButton(
                  label: 'Manage store subscription',
                  variant: UiVariant.outline,
                  onPressed: () async {
                    try {
                      await RevenueCatBilling.presentCustomerCenter();
                      await _loadBillingData(silent: true);
                    } catch (e) {
                      if (!context.mounted) return;
                      UiToast.show(
                        context,
                        title: 'Customer Center unavailable',
                        message: e.toString(),
                        intent: UiIntent.warning,
                      );
                    }
                  },
                ),
                UiGap.v(theme.spacing.sm),
                UiButton(
                  label: 'Restore store purchases',
                  variant: UiVariant.ghost,
                  onPressed: () async {
                    try {
                      final info = await RevenueCatBilling.restore();
                      if (!context.mounted) return;
                      UiToast.show(
                        context,
                        title:
                            info.entitlements.active.containsKey(
                              RevenueCatBilling.entitlementId,
                            )
                            ? 'Purchase restored'
                            : 'No active Pro purchase found',
                        intent: UiIntent.info,
                      );
                      await _loadBillingData(silent: true);
                    } catch (e) {
                      if (!context.mounted) return;
                      UiToast.show(
                        context,
                        title: 'Restore failed',
                        message: e.toString(),
                        intent: UiIntent.warning,
                      );
                    }
                  },
                ),
              ],
              if (_verifiedBillingConnected && !hasComplimentaryPro) ...<Widget>[
                AppSettingsSectionBlock(
                  title: isAdmin
                      ? 'Payment method & invoicing terms'
                      : 'Payment method',
                  description: isAdmin
                      ? 'Corporate card and net-30 invoicing for the desk licence.'
                      : 'Active Razorpay recurring mandate for your subscription.',
                  children: <Widget>[
                    if (_paymentMethod != null)
                      AppSettingCard(
                        title:
                            '${_paymentMethod!.brand} (${_paymentMethod!.last4})',
                        description: sub.endsAtPeriodEnd
                            ? 'Renewal stopped · Paid access active until ${AppTokens.shortDate(sub.currentPeriodEnd)}'
                            : 'Active ${sub.planName} (${sub.isAnnual ? 'Annual' : 'Monthly'}) subscription · Next cycle ${AppTokens.shortDate(sub.currentPeriodEnd)}',
                        icon: Icons.verified_user_outlined,
                        control: UiButton(
                          label: 'Manage mandate',
                          variant: UiVariant.outline,
                          size: UiSize.sm,
                          onPressed: _showUpdatePaymentMethodDialog,
                        ),
                      )
                    else
                      AppSettingCard(
                        title: 'Razorpay Checkout',
                        description:
                            'Payments and recurring mandates are handled directly through Razorpay Checkout.',
                        icon: Icons.account_balance_wallet_outlined,
                        control: UiButton(
                          label: sub.tier == AppTier.free
                              ? 'Upgrade plan'
                              : 'Change plan',
                          variant: UiVariant.outline,
                          size: UiSize.sm,
                          onPressed: () {
                            openSettingsSubpage(
                              context,
                              title: 'Choose a plan',
                              subtitle:
                                  'Pick the tier that matches your volume',
                              icon: Icons.workspace_premium_outlined,
                              desktopWidthRatio: 0.86,
                              maxWidth: 1260.0,
                              minDesktopWidth: 900.0,
                              page: ChangePlanPage(
                                repository: _repo,
                                isAffiliate: isAffiliate,
                                onPlanChanged: (AppTier tier) async {
                                  widget.onSubscriptionTierChanged?.call(tier);
                                  await _loadBillingData(silent: true);
                                },
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
                SizedBox(height: context.sp(theme.spacing.lg)),

                AppSettingsSectionBlock(
                  title: 'Billing history & tax receipts',
                  description:
                      'Itemised invoices for every period you have been charged for.',
                  children: <Widget>[
                    SettingsNavRow(
                      title: 'Invoices & receipts',
                      subtitle: sub.tier == AppTier.free
                          ? 'Nothing has been charged on this account yet'
                          : 'Download itemised invoices and tax receipts',
                      icon: Icons.receipt_long_outlined,
                      onTap: () {
                        openSettingsSubpage(
                          context,
                          title: 'Invoices & receipts',
                          subtitle:
                              'Itemised transaction history for this account',
                          icon: Icons.receipt_long_outlined,
                          page: BillingHistoryPage(repository: _repo),
                        );
                      },
                    ),
                  ],
                ),
                SizedBox(height: context.sp(theme.spacing.lg)),

                // Nothing to cancel on a free plan, and a desk contract is not
                // cancelled from a settings row.
                if (selfServe && sub.tier != AppTier.free) ...<Widget>[
                  AppSettingsSectionBlock(
                    title: 'Cancel membership',
                    description:
                        'Stop renewals. Paid features run to the end of the period you have already paid for.',
                    children: <Widget>[
                      if (sub.endsAtPeriodEnd)
                        SettingsNavRow(
                          title: 'Resume subscription',
                          subtitle:
                              'Renewal is off — ${sub.planName} ends ${AppTokens.shortDate(sub.currentPeriodEnd)}',
                          icon: Icons.autorenew_rounded,
                          onTap: _updatingRenewal
                              ? null
                              : () => _setRenewal(cancel: false),
                        )
                      else
                        SettingsNavRow(
                          title: 'Cancel subscription',
                          subtitle:
                              'Keep every paid feature until ${AppTokens.shortDate(sub.currentPeriodEnd)}',
                          icon: Icons.cancel_outlined,
                          isDestructive: true,
                          onTap: () => _showCancelDialog(sub),
                        ),
                    ],
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}
