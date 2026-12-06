import 'package:alphajournal/features/affiliate_program/models/affiliate_application_model.dart';
import 'package:animations/animations.dart';
import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/admin_console/presentation/pages/admin_settings_page.dart';
import 'package:alphajournal/features/settings/presentation/pages/admin/desk_risk_page.dart';
import 'package:alphajournal/features/settings/presentation/pages/admin/organization_settings_page.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/copilot/data/copilot_controller.dart';
import 'package:alphajournal/features/settings/presentation/pages/affiliate/affiliate_settings_page.dart';
import 'package:alphajournal/features/settings/presentation/pages/shared/account_security_page.dart';
import 'package:alphajournal/features/settings/presentation/pages/shared/ai_copilot_settings_page.dart';
import 'package:alphajournal/features/settings/presentation/pages/shared/appearance_settings_page.dart';
import 'package:alphajournal/features/settings/presentation/pages/shared/delete_account_page.dart';
import 'package:alphajournal/features/settings/presentation/pages/shared/help_about_page.dart';
import 'package:alphajournal/features/settings/presentation/pages/shared/notifications_settings_page.dart';
import 'package:alphajournal/features/settings/presentation/pages/shared/privacy_settings_page.dart';
import 'package:alphajournal/features/settings/presentation/pages/shared/profile_settings_page.dart';
import 'package:alphajournal/features/settings/presentation/pages/trader/billing_settings_page.dart';
import 'package:alphajournal/features/settings/presentation/pages/trader/trader_affiliate_perks_page.dart';
import 'package:alphajournal/features/settings/presentation/pages/trader/trading_preferences_page.dart';
import 'package:alphajournal/features/settings/presentation/widgets/settings_nav_row.dart';
import 'package:alphajournal/features/settings/presentation/widgets/settings_subpage_scope.dart';

class SettingsRootPage extends StatefulWidget {
  const SettingsRootPage({
    super.key,
    this.userRole = UserRole.customer,
    this.initialSectionId,
    this.showNavigationPane = false,
    this.onLogout,
    this.onSubscriptionTierChanged,
    this.subscriptionTier = AppTier.free,
    this.onApplyForAffiliate,
    this.affiliateApplicationStatus,
    this.onOpenPartnerHub,
    this.onRefreshAffiliateStatus,
    this.onOpenPayouts,
    this.onOpenMarketing,
    this.onSwitchToTrader,
    this.onSubpageChanged,
    this.onOpenRef,
    this.communityRepository,
    this.copilotController,
    this.onOpenCopilot,
    this.onOpenUpgrade,
  });

  final UserRole userRole;
  final CommunityRepository? communityRepository;
  final CopilotController? copilotController;
  final VoidCallback? onOpenCopilot;
  final VoidCallback? onOpenUpgrade;
  final String? initialSectionId;
  final bool showNavigationPane;
  final VoidCallback? onLogout;
  final ValueChanged<AppTier>? onSubscriptionTierChanged;
  final AppTier subscriptionTier;
  final VoidCallback? onApplyForAffiliate;
  final AffiliateApplicationStatus? affiliateApplicationStatus;
  final VoidCallback? onOpenPartnerHub,
      onRefreshAffiliateStatus,
      onOpenPayouts,
      onOpenMarketing,
      onSwitchToTrader;
  final void Function(String? title, IconData? icon, VoidCallback? onBack)?
  onSubpageChanged;
  final void Function(AppLinkRef ref)? onOpenRef;

  @override
  State<SettingsRootPage> createState() => _SettingsRootPageState();
}

class _SettingsRootPageState extends State<SettingsRootPage> {
  late String _selectedSectionId;

  /// Settings screens the reader has drilled into, oldest first.
  ///
  /// Replaces the old "one mobile subpage, a side sheet everywhere else" split:
  /// a drill-in is now a page at every width, so the dock and the shell header
  /// behave the same on a phone and on a desktop.
  final List<SettingsSubpageEntry> _stack = <SettingsSubpageEntry>[];

  /// Which way the next transition runs. Drilling in slides forward, coming back
  /// out slides the same distance backwards.
  bool _poppingBack = false;

  @override
  void initState() {
    super.initState();
    _selectedSectionId = widget.initialSectionId ?? 'profile';
  }

  @override
  void didUpdateWidget(SettingsRootPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userRole != widget.userRole ||
        (widget.initialSectionId != null &&
            widget.initialSectionId != oldWidget.initialSectionId)) {
      _selectedSectionId = widget.initialSectionId ?? 'profile';
      if (_stack.isNotEmpty) {
        _stack.clear();
        widget.onSubpageChanged?.call(null, null, null);
      }
    }
  }

  /// Tells the shell which screen is on top, so its header names that screen and
  /// its back affordance unwinds one level of this stack.
  void _reportTop() {
    if (_stack.isEmpty) {
      widget.onSubpageChanged?.call(null, null, null);
      return;
    }
    final SettingsSubpageEntry top = _stack.last;
    widget.onSubpageChanged?.call(top.title, top.icon, _popSubpage);
  }

  void _pushSubpage(SettingsSubpageEntry entry) {
    setState(() {
      _poppingBack = false;
      _stack.add(entry);
    });
    _reportTop();
  }

  void _popSubpage() {
    if (!mounted || _stack.isEmpty) return;
    setState(() {
      _poppingBack = true;
      _stack.removeLast();
    });
    _reportTop();
  }

  void _showLogoutDialog() {
    showDialog(
      context: context,
      builder: (ctx) => UiDialog(
        title: 'Confirm Log Out',
        content: Text(
          'Are you sure you want to end your current session? You will need to sign in again to access live charts and journals.',
          style: context.uiText.body,
        ),
        actions: [
          UiButton(
            label: 'Cancel',
            variant: UiVariant.outline,
            onPressed: () => Navigator.of(ctx).pop(),
          ),
          UiButton(
            label: 'Log Out',
            intent: UiIntent.danger,
            variant: UiVariant.primary,
            onPressed: () {
              Navigator.of(ctx).pop();
              widget.onLogout?.call();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildDetailPane(String sectionId) {
    return switch (sectionId) {
      'profile' => ProfileSettingsPage(
        communityRepository: widget.communityRepository,
        userRole: widget.userRole,
        onOpenRef: widget.onOpenRef,
      ),
      'affiliate_perks' => TraderAffiliatePerksPage(
        onUpgradeToAffiliate: widget.onApplyForAffiliate,
        applicationStatus: widget.affiliateApplicationStatus,
        onOpenPartnerHub: widget.onOpenPartnerHub,
        onRefreshStatus: widget.onRefreshAffiliateStatus,
      ),
      'security' => AccountSecurityPage(
        userRole: widget.userRole,
        onAccountDeleted: widget.onLogout,
      ),
      'affiliate' when widget.userRole != UserRole.affiliate =>
        TraderAffiliatePerksPage(
          applicationStatus: widget.affiliateApplicationStatus,
          onUpgradeToAffiliate: widget.onApplyForAffiliate,
          onOpenPartnerHub: widget.onOpenPartnerHub,
          onRefreshStatus: widget.onRefreshAffiliateStatus,
        ),
      'affiliate' => AffiliateSettingsPage(
        onOpenPayouts: widget.onOpenPayouts,
        onOpenMarketing: widget.onOpenMarketing,
        onSwitchToTrader: widget.onSwitchToTrader,
      ),
      'platform' when widget.userRole == UserRole.userAdmin =>
        const AdminSettingsPage(),
      'organization' when widget.userRole == UserRole.userAdmin =>
        const OrganizationSettingsPage(),
      'desk_risk' when widget.userRole == UserRole.userAdmin =>
        const DeskRiskPage(),
      'notifications' => const NotificationsSettingsPage(),
      'trading' => const TradingPreferencesPage(),
      'ai' => AiCopilotSettingsPage(
        copilotController: widget.copilotController,
        onOpenCopilot: widget.onOpenCopilot,
        onUpgradePlan: widget.onOpenUpgrade,
      ),
      'privacy' => PrivacySettingsPage(
        userRole: widget.userRole,
        onAccountDeleted: widget.onLogout,
      ),
      'appearance' => const AppearanceSettingsPage(),
      'billing' => BillingSettingsPage(
        userRole: widget.userRole,
        onSubscriptionTierChanged: widget.onSubscriptionTierChanged,
      ),
      'help' => const HelpAboutPage(),
      _ => ProfileSettingsPage(
        communityRepository: widget.communityRepository,
        userRole: widget.userRole,
        onOpenRef: widget.onOpenRef,
      ),
    };
  }

  void _navigateToSubpage(Widget page, String title, IconData icon) =>
      _pushSubpage((title: title, subtitle: null, icon: icon, page: page));

  List<Map<String, dynamic>> _getSectionsForRole() {
    switch (widget.userRole) {
      case UserRole.customer:
        return [
          {
            'id': 'profile',
            'title': 'Profile',
            'icon': Icons.person_outline_rounded,
            'subtitle': 'Avatar, bio, and trading experience',
          },
          {
            'id': 'affiliate_perks',
            'title': 'Become an Affiliate',
            'icon': Icons.handshake_outlined,
            'subtitle':
                'Apply for partner access without leaving your trader account',
          },
          {
            'id': 'security',
            'title': 'Email & Security',
            'icon': Icons.lock_outline_rounded,
            'subtitle': 'Password, connected accounts, and active devices',
          },
          {
            'id': 'trading',
            'title': 'Trading & Risk',
            'icon': Icons.candlestick_chart_outlined,
            'subtitle': 'Position sizing, currency, checklist, and watchlists',
          },
          {
            'id': 'ai',
            'title': 'AI & Copilot',
            'icon': Icons.auto_awesome_outlined,
            'subtitle': 'Research, memory, specialists, and MCP connections',
          },
          {
            'id': 'billing',
            'title': 'Subscription & Billing',
            'icon': Icons.credit_card_outlined,
            'subtitle': 'Plan tier, payment methods, invoices',
          },
          {
            'id': 'notifications',
            'title': 'Notifications',
            'icon': Icons.notifications_none_rounded,
            'subtitle': 'Push, email alerts, and quiet hours',
          },
          {
            'id': 'privacy',
            'title': 'Privacy & Data',
            'icon': Icons.security_rounded,
            'subtitle': 'Journal visibility, blocked users, export',
          },
          {
            'id': 'appearance',
            'title': 'Appearance & Charts',
            'icon': Icons.palette_outlined,
            'subtitle': 'Theme mode, chart defaults, density',
          },
          {
            'id': 'help',
            'title': 'Help & Support',
            'icon': Icons.help_outline_rounded,
            'subtitle': 'Contact desk, changelog, legal disclosures',
          },
        ];

      case UserRole.affiliate:
        return [
          {
            'id': 'profile',
            'title': 'Partner Profile',
            'icon': Icons.person_outline_rounded,
            'subtitle': 'Creator alias, channels, bio',
          },
          {
            'id': 'affiliate',
            'title': 'Affiliate & Payouts',
            'icon': Icons.handshake_outlined,
            'subtitle': 'Referral link, slug, commission rates, payout method',
          },
          {
            'id': 'security',
            'title': 'Email & Security',
            'icon': Icons.lock_outline_rounded,
            'subtitle': 'Password, OAuth providers, and active devices',
          },
          {
            'id': 'ai',
            'title': 'AI & Copilot',
            'icon': Icons.auto_awesome_outlined,
            'subtitle': 'Assistant preferences, memory, and connected apps',
          },
          {
            'id': 'notifications',
            'title': 'Referral & Alert Prefs',
            'icon': Icons.notifications_none_rounded,
            'subtitle': 'New signup alerts, payout notices',
          },
          {
            'id': 'privacy',
            'title': 'Privacy & Data',
            'icon': Icons.security_rounded,
            'subtitle': 'Leaderboard display, GDPR export',
          },
          {
            'id': 'appearance',
            'title': 'Appearance',
            'icon': Icons.palette_outlined,
            'subtitle': 'Dark/Light mode preference',
          },
          {
            'id': 'help',
            'title': 'Partner Help & FAQ',
            'icon': Icons.help_outline_rounded,
            'subtitle': 'Affiliate support, terms, payouts guide',
          },
        ];

      case UserRole.userAdmin:
        return [
          {
            'id': 'profile',
            'title': 'Admin Profile',
            'icon': Icons.person_outline_rounded,
            'subtitle': 'Administrator profile and contact information',
          },
          {
            'id': 'platform',
            'title': 'App settings',
            'icon': Icons.tune,
            'subtitle': 'Feature availability and administration policy',
          },
          {
            'id': 'organization',
            'title': 'Organization & team',
            'icon': Icons.business_outlined,
            'subtitle': 'Firm identity, branding and team roles',
          },
          {
            'id': 'desk_risk',
            'title': 'Desk risk policies',
            'icon': Icons.shield_outlined,
            'subtitle': 'Drawdown ceilings, checklists and approval gates',
          },
          {
            'id': 'security',
            'title': 'Admin Security & Auth',
            'icon': Icons.lock_outline_rounded,
            'subtitle': 'Password, sign-in methods, and active devices',
          },
          {
            'id': 'ai',
            'title': 'AI & Copilot',
            'icon': Icons.auto_awesome_outlined,
            'subtitle': 'Copilot controls, specialists, and connected tools',
          },
          {
            'id': 'notifications',
            'title': 'Notifications',
            'icon': Icons.notifications_none_rounded,
            'subtitle': 'Notification preferences and quiet hours',
          },
          {
            'id': 'privacy',
            'title': 'Privacy & Data',
            'icon': Icons.security_rounded,
            'subtitle': 'Your account privacy and data',
          },
          {
            'id': 'appearance',
            'title': 'Appearance & Charts',
            'icon': Icons.palette_outlined,
            'subtitle': 'Terminal theme, workstation density',
          },
          {
            'id': 'help',
            'title': 'Help & Support',
            'icon': Icons.help_outline_rounded,
            'subtitle': 'Product help and contact information',
          },
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    final sections = _getSectionsForRole();

    // Ensure selectedSectionId exists in active role's sections
    if (!sections.any((s) => s['id'] == _selectedSectionId)) {
      _selectedSectionId = sections.first['id'] as String;
    }

    // A parent Settings selection is a chooser at every width. This matters on
    // tablet, where the compact application rail intentionally exposes only
    // the parent icon. Selecting a concrete `settings_<section>` destination
    // still lands directly on its detail page.
    final Widget root = widget.showNavigationPane
        ? _buildSettingsOverview(context)
        : _buildDetailPane(_selectedSectionId);

    // The switcher now wraps every width, not just the phone layout: a drill-in
    // is a page everywhere, so the slide that used to be mobile-only is the
    // transition for all of them.
    return SettingsSubpageScope(
      push: _pushSubpage,
      pop: _popSubpage,
      child: PageTransitionSwitcher(
        duration: const Duration(milliseconds: 240),
        reverse: _poppingBack,
        layoutBuilder: (List<Widget> entries) =>
            Stack(alignment: Alignment.topLeft, children: entries),
        transitionBuilder:
            (
              Widget child,
              Animation<double> primaryAnimation,
              Animation<double> secondaryAnimation,
            ) {
              return SharedAxisTransition(
                animation: primaryAnimation,
                secondaryAnimation: secondaryAnimation,
                transitionType: SharedAxisTransitionType.horizontal,
                fillColor: Colors.transparent,
                child: child,
              );
            },
        child: KeyedSubtree(
          key: ValueKey<String>(
            _stack.isEmpty
                ? 'settings_root_$_selectedSectionId'
                : 'settings_sub_${_stack.length}_${_stack.last.title}',
          ),
          child: _stack.isEmpty ? root : _stack.last.page,
        ),
      ),
    );
  }

  Widget _buildSettingsOverview(BuildContext context) {
    final theme = context.ui;
    final bool usesDockShell = context.uiRes.usesDockShell;
    final double pagePadding = context.sp(theme.spacing.md);
    final double topInset = MediaQuery.paddingOf(context).top + pagePadding;
    final double bottomInset = usesDockShell
        ? context.uiPageBottomInset
        : (pagePadding + MediaQuery.paddingOf(context).bottom);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        pagePadding,
        topInset,
        pagePadding,
        bottomInset,
      ),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.onSwitchToTrader != null) ...[
            UiButton(
              label: 'Trader workspace',
              leadingIcon: Icons.swap_horiz,
              variant: UiVariant.outline,
              onPressed: widget.onSwitchToTrader,
            ),
            SizedBox(height: context.sp(theme.spacing.md)),
          ],
          // Account & Identity Section
          AppSettingsSectionBlock(
            title: 'Account & Security (${widget.userRole.label})',
            children: [
              SettingsNavRow(
                title: widget.userRole == UserRole.customer
                    ? 'Personal Profile'
                    : (widget.userRole == UserRole.affiliate
                          ? 'Partner Identity'
                          : 'Admin Profile'),
                subtitle: widget.userRole == UserRole.customer
                    ? 'Avatar, bio, and trading experience'
                    : (widget.userRole == UserRole.affiliate
                          ? 'Creator alias and promotional bio'
                          : 'Administrator profile and contact information'),
                icon: Icons.person_outline_rounded,
                onTap: () => _navigateToSubpage(
                  ProfileSettingsPage(
                    communityRepository: widget.communityRepository,
                    userRole: widget.userRole,
                    onOpenRef: widget.onOpenRef,
                  ),
                  widget.userRole == UserRole.customer
                      ? 'Personal Profile'
                      : (widget.userRole == UserRole.affiliate
                            ? 'Partner Identity'
                            : 'Admin Profile'),
                  Icons.person_outline_rounded,
                ),
              ),
              SettingsNavRow(
                title: 'Email & Password Security',
                subtitle: 'Password, sessions, and connected OAuth',
                icon: Icons.lock_outline_rounded,
                onTap: () => _navigateToSubpage(
                  AccountSecurityPage(
                    userRole: widget.userRole,
                    onAccountDeleted: widget.onLogout,
                  ),
                  'Email & Security',
                  Icons.lock_outline_rounded,
                ),
              ),
            ],
          ),
          SizedBox(height: context.sp(theme.spacing.lg)),

          // Role-specific primary blocks
          if (widget.userRole == UserRole.affiliate) ...[
            AppSettingsSectionBlock(
              title: 'Affiliate Portal & Payouts',
              children: [
                SettingsNavRow(
                  title: 'Referral Links & Payout Settings',
                  subtitle:
                      'Referral identity, account commission terms, and payment destination',
                  icon: Icons.handshake_outlined,
                  onTap: () => _navigateToSubpage(
                    AffiliateSettingsPage(
                      onOpenPayouts: widget.onOpenPayouts,
                      onOpenMarketing: widget.onOpenMarketing,
                      onSwitchToTrader: widget.onSwitchToTrader,
                    ),
                    'Affiliate & Payouts',
                    Icons.handshake_outlined,
                  ),
                ),
              ],
            ),
            SizedBox(height: context.sp(theme.spacing.lg)),
          ] else if (widget.userRole == UserRole.customer) ...[
            AppSettingsSectionBlock(
              title: 'Affiliate Program',
              children: [
                SettingsNavRow(
                  title: switch (widget.affiliateApplicationStatus) {
                    AffiliateApplicationStatus.approved =>
                      'Partner Hub & application',
                    AffiliateApplicationStatus.pending =>
                      'Affiliate application status',
                    AffiliateApplicationStatus.rejected =>
                      'Revise affiliate application',
                    AffiliateApplicationStatus.suspended =>
                      'Affiliate access status',
                    _ => 'Become an AlphaJournal Affiliate',
                  },
                  subtitle:
                      'Complete the partner application and keep all trader tools',
                  icon: Icons.handshake_outlined,
                  badgeLabel:
                      widget.affiliateApplicationStatus?.name.toUpperCase() ??
                      'APPLY',
                  onTap: () => _navigateToSubpage(
                    TraderAffiliatePerksPage(
                      applicationStatus: widget.affiliateApplicationStatus,
                      onOpenPartnerHub: widget.onOpenPartnerHub,
                      onRefreshStatus: widget.onRefreshAffiliateStatus,
                      onUpgradeToAffiliate: () {
                        // Leave the perks screen before the shell swaps in the
                        // application, so the reader does not come back to it.
                        _popSubpage();
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          widget.onApplyForAffiliate?.call();
                        });
                      },
                    ),
                    'AlphaJournal Affiliate Program',
                    Icons.handshake_outlined,
                  ),
                ),
              ],
            ),
            SizedBox(height: context.sp(theme.spacing.lg)),
          ] else if (widget.userRole == UserRole.userAdmin) ...[
            AppSettingsSectionBlock(
              title: 'Platform administration',
              children: [
                SettingsNavRow(
                  title: 'App settings',
                  subtitle: 'Manage platform feature availability',
                  icon: Icons.tune,
                  onTap: () => _navigateToSubpage(
                    const AdminSettingsPage(),
                    'App settings',
                    Icons.tune,
                  ),
                ),
                SettingsNavRow(
                  title: 'Organization & team',
                  subtitle: 'Firm identity, branding and team roles',
                  icon: Icons.business_outlined,
                  onTap: () => _navigateToSubpage(
                    const OrganizationSettingsPage(),
                    'Organization & team',
                    Icons.business_outlined,
                  ),
                ),
                SettingsNavRow(
                  title: 'Desk risk policies',
                  subtitle: 'Drawdown ceilings, checklists and approval gates',
                  icon: Icons.shield_outlined,
                  onTap: () => _navigateToSubpage(
                    const DeskRiskPage(),
                    'Desk risk policies',
                    Icons.shield_outlined,
                  ),
                ),
              ],
            ),
            SizedBox(height: context.sp(theme.spacing.lg)),
          ],

          // Platform Preferences
          AppSettingsSectionBlock(
            title: 'Platform Preferences',
            children: [
              if (widget.userRole == UserRole.customer)
                SettingsNavRow(
                  title: 'Trading, Risk & Checklists',
                  subtitle:
                      'Default risk sizing, display currency, timezone, and watchlist',
                  icon: Icons.candlestick_chart_outlined,
                  onTap: () => _navigateToSubpage(
                    const TradingPreferencesPage(),
                    'Trading & Risk',
                    Icons.candlestick_chart_outlined,
                  ),
                ),
              SettingsNavRow(
                title: 'AI & Copilot Settings',
                subtitle:
                    'Pause AI work, web research, memory, specialists, and MCP tools',
                icon: Icons.auto_awesome_outlined,
                onTap: () => _navigateToSubpage(
                  AiCopilotSettingsPage(
                    copilotController: widget.copilotController,
                    onOpenCopilot: widget.onOpenCopilot,
                    onUpgradePlan: widget.onOpenUpgrade,
                  ),
                  'AI & Copilot',
                  Icons.auto_awesome_outlined,
                ),
              ),
              SettingsNavRow(
                title: 'Notifications & Alerts',
                subtitle: widget.userRole == UserRole.affiliate
                    ? 'Referral alerts, monthly payout notifications'
                    : 'Push notifications, price alert emails, quiet hours',
                icon: Icons.notifications_none_rounded,
                onTap: () => _navigateToSubpage(
                  const NotificationsSettingsPage(),
                  'Notifications',
                  Icons.notifications_none_rounded,
                ),
              ),
              SettingsNavRow(
                title: 'Privacy & Data Export',
                subtitle: 'Public journals, statistics sharing, blocked users',
                icon: Icons.security_rounded,
                onTap: () => _navigateToSubpage(
                  PrivacySettingsPage(
                    userRole: widget.userRole,
                    onAccountDeleted: widget.onLogout,
                  ),
                  'Privacy & Data',
                  Icons.security_rounded,
                ),
              ),
              SettingsNavRow(
                title: 'Appearance & Chart Theme',
                subtitle: 'Dark / light mode, chart range, density',
                icon: Icons.palette_outlined,
                onTap: () => _navigateToSubpage(
                  const AppearanceSettingsPage(),
                  'Appearance & Charts',
                  Icons.palette_outlined,
                ),
              ),
            ],
          ),
          SizedBox(height: context.sp(theme.spacing.lg)),

          // Subscriptions & Billing (Exclusively for paying Customer / Trader)
          if (widget.userRole == UserRole.customer) ...[
            AppSettingsSectionBlock(
              title: 'Subscription & Billing',
              children: [
                SettingsNavRow(
                  title: 'Subscription & Usage Quotas',
                  subtitle:
                      'Membership tier, renewal date, payment cards, invoices',
                  icon: Icons.credit_card_outlined,
                  badgeLabel: AppTokens.tierLabel(
                    widget.subscriptionTier,
                  ).toUpperCase(),
                  onTap: () => _navigateToSubpage(
                    BillingSettingsPage(
                      userRole: widget.userRole,
                      onSubscriptionTierChanged:
                          widget.onSubscriptionTierChanged,
                    ),
                    'Subscription & Billing',
                    Icons.credit_card_outlined,
                  ),
                ),
              ],
            ),
            SizedBox(height: context.sp(theme.spacing.lg)),
          ],

          // Help & Legal
          AppSettingsSectionBlock(
            title: 'Support & Legal',
            children: [
              SettingsNavRow(
                title: 'Help, Support & Changelog',
                subtitle: 'Desk ticketing, release notes, terms & privacy',
                icon: Icons.help_outline_rounded,
                onTap: () => _navigateToSubpage(
                  const HelpAboutPage(),
                  'Help & Support',
                  Icons.help_outline_rounded,
                ),
              ),
            ],
          ),
          SizedBox(height: context.sp(theme.spacing.lg)),

          // Logout & Account Deletion Action Rows
          SettingsNavRow(
            title: 'Delete Account & Conditional Data Purge',
            subtitle:
                'Close your account and configure immediate or 30-day data deletion conditions',
            icon: Icons.delete_forever_rounded,
            isDestructive: true,
            onTap: () => _navigateToSubpage(
              DeleteAccountPage(
                userRole: widget.userRole,
                onAccountDeleted: widget.onLogout,
              ),
              'Delete Account & Data Purge',
              Icons.delete_forever_rounded,
            ),
          ),
          SizedBox(height: context.sp(theme.spacing.sm)),
          SettingsNavRow(
            title: 'Log Out of Account',
            subtitle: 'End active session securely',
            icon: Icons.logout_rounded,
            isDestructive: true,
            onTap: _showLogoutDialog,
          ),
          SizedBox(height: context.sp(theme.spacing.xl)),
        ],
      ),
    );
  }
}
