import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/billing/billing_availability.dart';
import 'package:alphajournal/core/config/customer_limitations.dart';
import 'package:alphajournal/core/data/app_session.dart';
import 'package:alphajournal/features/auth/models/pricing_models.dart';
import 'package:alphajournal/features/public_site/presentation/public_pricing_content.dart';
import 'package:alphajournal/features/settings/data/repositories/billing_settings_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    AppSession.instance.reset();
    BillingAvailability.resetDebugOverrides();
  });

  tearDown(() {
    BillingAvailability.resetDebugOverrides();
    AppSession.instance.reset();
  });

  group('BillingAvailability policy', () {
    test(
      'disables test and non-live keys on alphajournal.in and all subdomains',
      () {
        for (final host in const <String>[
          'alphajournal.in',
          'www.alphajournal.in',
          'app.alphajournal.in',
          'community.alphajournal.in',
          'affiliate.alphajournal.in',
          'admin.alphajournal.in',
        ]) {
          expect(
            BillingAvailability.isCheckoutDisabledForKey(
              'rzp_test_abc123',
              isWeb: true,
              host: host,
            ),
            isTrue,
            reason: 'Test key must be disabled on $host',
          );
          expect(
            BillingAvailability.isCheckoutDisabledForKey(
              '',
              isWeb: true,
              host: host,
            ),
            isTrue,
            reason: 'Empty key must be disabled on $host',
          );
          expect(
            BillingAvailability.isCheckoutDisabledForKey(
              'rzp_live_abc123',
              isWeb: true,
              host: host,
            ),
            isFalse,
            reason: 'Live key must remain enabled on $host',
          );
        }
      },
    );

    test('keeps test keys enabled on localhost, previews, and native apps', () {
      expect(
        BillingAvailability.isCheckoutDisabledForKey(
          'rzp_test_abc123',
          isWeb: true,
          host: 'localhost',
        ),
        isFalse,
      );
      expect(
        BillingAvailability.isCheckoutDisabledForKey(
          'rzp_test_abc123',
          isWeb: true,
          host: '127.0.0.1',
        ),
        isFalse,
      );
      expect(
        BillingAvailability.isCheckoutDisabledForKey(
          'rzp_test_abc123',
          isWeb: true,
          host: 'preview.pages.dev',
        ),
        isFalse,
      );
      expect(
        BillingAvailability.isCheckoutDisabledForKey(
          'rzp_test_abc123',
          isWeb: false,
          host: 'app.alphajournal.in',
        ),
        isFalse,
      );
    });

    test(
      'BillingSettingsRepositoryImpl rejects startCheckout and verifyCheckout when test keys run on alphajournal.in',
      () async {
        BillingAvailability.debugIsWebOverride = true;
        BillingAvailability.debugHostOverride = 'app.alphajournal.in';
        BillingAvailability.debugRazorpayKeyIdOverride = 'rzp_test_12345';

        final repo = BillingSettingsRepositoryImpl();

        await expectLater(
          () => repo.startCheckout('tier_pro', 'monthly'),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              BillingAvailability.disabledErrorMessage,
            ),
          ),
        );
        await expectLater(
          () => repo.verifyCheckout(subscriptionId: 'sub_test_123'),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              BillingAvailability.disabledErrorMessage,
            ),
          ),
        );
      },
    );
  });

  group('Billing UI paused-checkout state on alphajournal.in test mode', () {
    testWidgets(
      'showPlanUpgradeDialog displays paused notice and disables paid buttons',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        AppSession.instance.changeTier(AppTier.free);
        BillingAvailability.debugIsWebOverride = true;
        BillingAvailability.debugHostOverride = 'app.alphajournal.in';
        BillingAvailability.debugRazorpayKeyIdOverride = 'rzp_test_demo';

        await tester.pumpWidget(
          UiThemeScope(
            theme: UiTheme.dark(),
            child: MaterialApp(
              theme: UiTheme.dark().toThemeData(),
              home: Builder(
                builder: (context) => Scaffold(
                  body: Center(
                    child: UiButton(
                      label: 'Open plans',
                      onPressed: () =>
                          CustomerLimitations.showPlanUpgradeDialog(
                            context,
                            featureTitle: 'Messages · Basic or Pro',
                            reason:
                                'Private Messages are included with AlphaJournal Basic and Pro.',
                          ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open plans'));
        await tester.pumpAndSettle();

        expect(
          find.text(BillingAvailability.disabledNoticeTitle),
          findsOneWidget,
        );
        expect(
          find.text(BillingAvailability.disabledCtaLabel),
          findsNWidgets(2),
        );
        expect(find.text('Get Basic'), findsNothing);
        expect(find.text('Get Pro'), findsNothing);
      },
    );

    testWidgets(
      'PublicPricingContent disables paid plan selection while allowing Free when paused',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        PricingPlanModel? selectedPlan;
        const catalogue = PricingCatalogueResponse(
          annualDiscountPercent: 20,
          annualMonthsBilled: 12,
          copy: <String, String>{},
          plans: <PricingPlanModel>[
            PricingPlanModel(
              id: 'tier_free',
              tier: AppTier.free,
              name: 'Free',
              subtitle: 'Core desk',
              monthlyAmount: 0,
              annualMonthlyAmount: 0,
              currencySymbol: '₹',
              highlighted: false,
              isCurrent: false,
              isPurchasable: true,
              ctaLabel: 'Start Free',
              featuresSummary: <String>[],
            ),
            PricingPlanModel(
              id: 'tier_pro',
              tier: AppTier.premium,
              name: 'Basic',
              subtitle: 'Full intelligence',
              monthlyAmount: 299,
              annualMonthlyAmount: 239,
              currencySymbol: '₹',
              highlighted: true,
              isCurrent: false,
              isPurchasable: true,
              ctaLabel: 'Get Basic',
              featuresSummary: <String>[],
            ),
          ],
          categories: <PlanFeatureCategory>[],
          faqs: <PricingFaqItem>[],
        );

        await tester.pumpWidget(
          UiThemeScope(
            theme: UiTheme.dark(),
            child: MaterialApp(
              theme: UiTheme.dark().toThemeData(),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: PublicPricingContent(
                    catalogue: catalogue,
                    annual: true,
                    isAuthenticated: true,
                    paidCheckoutDisabled: true,
                    onAnnualChanged: (_) {},
                    onSelect: (plan) => selectedPlan = plan,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text(BillingAvailability.disabledNoticeTitle),
          findsOneWidget,
        );
        expect(find.text(BillingAvailability.disabledCtaLabel), findsOneWidget);

        // Tapping the disabled paid CTA must not invoke onSelect.
        await tester.tap(find.text(BillingAvailability.disabledCtaLabel));
        await tester.pump();
        expect(selectedPlan, isNull);

        // Free tier remains selectable.
        await tester.tap(find.text('Switch to Free'));
        await tester.pump();
        expect(selectedPlan?.tier, AppTier.free);
      },
    );
  });
}
