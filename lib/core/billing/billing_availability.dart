import 'package:flutter/foundation.dart';
import 'package:alphajournal/core/config/env_config.dart';
import 'package:alphajournal/core/config/subdomain_cookie_codec.dart';

/// Shared billing availability policy for web deployments.
///
/// While Razorpay is configured on test API keys (`rzp_test_*`), paid checkout
/// must stay disabled on production `alphajournal.in` / `*.alphajournal.in`
/// web hosts so users cannot launch test-mode payments on the live site.
/// Checkout remains enabled on localhost/staging hosts for testing and
/// automatically re-enables on `alphajournal.in` once live `rzp_live_*` keys
/// are deployed.
class BillingAvailability {
  BillingAvailability._();

  static const String disabledNoticeTitle =
      'Paid checkout temporarily paused on web';

  static const String disabledNoticeMessage =
      'Subscription upgrades are currently disabled on alphajournal.in while payment keys are in test mode. Your existing plan and free features continue working normally.';

  static const String disabledCtaLabel = 'Checkout paused';

  static const String disabledErrorMessage =
      'Paid plan checkout is temporarily disabled on alphajournal.in while billing is in test mode.';

  /// Optional test-only overrides so widget and unit tests can simulate
  /// production `alphajournal.in` hosts and test/live keys deterministically.
  @visibleForTesting
  static bool? debugIsWebOverride;

  @visibleForTesting
  static String? debugHostOverride;

  @visibleForTesting
  static String? debugRazorpayKeyIdOverride;

  @visibleForTesting
  static void resetDebugOverrides() {
    debugIsWebOverride = null;
    debugHostOverride = null;
    debugRazorpayKeyIdOverride = null;
  }

  /// Returns `true` when [keyId] is a Razorpay Test Mode key (`rzp_test_*`).
  static bool isTestRazorpayKey(String keyId) =>
      keyId.trim().toLowerCase().startsWith('rzp_test_');

  /// Returns `true` when [keyId] is a Razorpay Live Mode key (`rzp_live_*`).
  static bool isLiveRazorpayKey(String keyId) =>
      keyId.trim().toLowerCase().startsWith('rzp_live_');

  /// Returns `true` when running on Flutter Web under `alphajournal.in` or any
  /// of its subdomains (`www.`, `app.`, `community.`, `affiliate.`, `admin.`).
  static bool isProductionWebHost({bool? isWeb, String? host}) {
    final bool web = isWeb ?? debugIsWebOverride ?? kIsWeb;
    if (!web) return false;
    final String effectiveHost =
        (host ?? debugHostOverride ?? Uri.base.host).trim().toLowerCase();
    return SubdomainCookieCodec.isProductionDomain(effectiveHost);
  }

  /// Returns `true` when paid checkout must be disabled for [keyId] on the
  /// current host.
  ///
  /// On `alphajournal.in` / `*.alphajournal.in`, only a live `rzp_live_*` key
  /// may open web checkout; test (`rzp_test_*`) or unconfigured keys disable
  /// checkout. Localhost and non-production previews remain enabled for testing.
  static bool isCheckoutDisabledForKey(
    String keyId, {
    bool? isWeb,
    String? host,
  }) {
    if (!isProductionWebHost(isWeb: isWeb, host: host)) return false;
    return !isLiveRazorpayKey(keyId);
  }

  /// Returns `true` when the active build is running on `alphajournal.in` web
  /// with non-live / test Razorpay API keys.
  static bool get isWebCheckoutDisabled => isCheckoutDisabledForKey(
    debugRazorpayKeyIdOverride ?? EnvConfig.razorpayKeyId,
  );
}
