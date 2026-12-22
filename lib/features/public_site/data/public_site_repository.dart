import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/config/customer_data_policy.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/network/request_throttler.dart';
import 'package:alphajournal/features/public_site/models/public_site_content.dart';

abstract class PublicSiteRepository {
  Future<PublicSiteContent> landing();
  Future<Map<String, dynamic>> pricing();
}

/// In-memory fallback fixtures matching database schema.
class MockPublicSiteRepository implements PublicSiteRepository {
  MockPublicSiteRepository({AssetBundle? bundle});

  static Map<String, dynamic> get defaultLanding =>
      jsonDecode(jsonEncode(_defaultLanding)) as Map<String, dynamic>;

  static Map<String, dynamic> get defaultPricing =>
      jsonDecode(jsonEncode(_defaultPricing)) as Map<String, dynamic>;

  static const Map<String, dynamic> _defaultLanding = {
    'brand': 'AlphaJournal',
    'title': 'The Foundation for your Trading System',
    'description':
        'AI analysis, quantitative journaling, market intelligence, and community in one workspace. Built for precision, clarity, and disciplined execution.',
    'signin_label': 'Sign in',
    'start_label': 'Get Started Free',
    'pricing_label': 'Explore Plans',
    'features_title': 'Tools for Every Trading Decision',
    'roles_title': 'Choose Your Workspace',
    'pricing_title': 'Plans for Your Trading Workspace',
    'faq_title': 'Frequently Asked Questions',
    'footer':
        'AlphaJournal · A workspace for disciplined traders. Market information is provided for research; it is not investment advice.',
    'retry_label': 'Try again',
    'error_title': 'Unable to load page content',
    'features': [
      {
        'title': 'Institutional Community',
        'description':
            'Share setups, discuss markets, and follow traders across a curated community.',
        'icon': 'forum',
      },
      {
        'title': 'Quantitative Journaling',
        'description':
            'Record execution, review equity curves, and connect notes with your trading playbooks.',
        'icon': 'book',
      },
      {
        'title': 'Market Intelligence',
        'description':
            'Browse market news, instrument snapshots, price history, and company fundamentals.',
        'icon': 'news',
      },
      {
        'title': 'AI Trading Assistant',
        'description':
            'Review charts and trading ideas with context from your workspace.',
        'icon': 'ai',
      },
    ],
    'roles': [
      {
        'id': 'customer',
        'title': 'Trader',
        'description':
            'Build discipline with journals, strategies, notes, and a trading community.',
        'cta': 'Get Started as Trader',
      },
      {
        'id': 'affiliate',
        'title': 'Affiliate',
        'description':
            'Grow your audience with referral links, campaign tracking, and transparent commissions.',
        'cta': 'Apply as Affiliate',
      },
    ],
    'faqs': [
      {
        'id': 'landing_records',
        'category': 'features',
        'question': 'How do notes, journals, and strategies connect?',
        'answer':
            'Link your private writing records and selectively publish individual records to the community.',
      },
      {
        'id': 'landing_roles',
        'category': 'general',
        'question': 'Can I use AlphaJournal on mobile and web?',
        'answer':
            'Yes, AlphaJournal is fully responsive and synced across web and mobile.',
      },
    ],
  };

  static const Map<String, dynamic> _defaultPricing = {
    'copy': {
      'title': 'Select a Plan',
      'subtitle':
          'Start on Free with Community access, core calculators, and limited market previews. Basic and Pro unlock Markets and Messages.',
      'annual_badge': 'Save 20%',
      'billed_annually': 'Billed annually',
      'monthly': 'Monthly',
      'Recommended': 'MOST POPULAR',
      'current': 'Current Plan',
      'selected': 'Selected Plan',
      'select': 'Select',
      'footer':
          'Free does not call paid Market Intelligence or Messages services. Basic and Pro include monthly and annual Razorpay billing.',
    },
    'plans': [
      {
        'id': 'tier_free',
        'tier': 'free',
        'name': 'Free',
        'tagline':
            'Community access, core calculators, and limited ticker, news, and instrument previews.',
        'monthly_amount': 0.0,
        'annual_monthly_amount': 0.0,
        'currency_symbol': '₹',
        'is_popular': false,
        'is_purchasable': true,
        'badge_label': 'AVAILABLE NOW',
        'cta_label': 'Continue with Free',
        'limits': {
          'notes': 3,
          'trades': 15,
          'live_playbooks': 1,
          'watchlists': 1,
          'alerts': 3,
          'community_posts_per_day': 2,
          'community_comments_per_day': 10,
          'ai_queries_per_month': 5,
          'allow_pdf_export': false,
          'allow_advanced_backtest': false,
        },
        'features': [
          'Up to 3 research notes & 15 logged trades',
          '1 active playbook, 1 watchlist & 3 price alerts',
          'Up to 2 community posts/day & 10 replies/day',
          'Up to 5 AI Copilot prompts per month',
          'Core trading calculators & bounded Community market previews',
          'Instant offline cache, live delta sync & cross-subdomain SSO',
          'Ad-supported · No private Messages or full Market Intelligence',
        ],
      },
      {
        'id': 'tier_pro',
        'tier': 'premium',
        'name': 'Basic',
        'tagline':
            'Full Market Intelligence, encrypted private Messages, advanced calculators, ad-free experience, and expanded workspace limits.',
        'monthly_amount': 299.0,
        'annual_monthly_amount': 239.0,
        'currency_symbol': '₹',
        'is_popular': true,
        'is_purchasable': true,
        'badge_label': 'MOST POPULAR',
        'cta_label': 'Subscribe to Basic',
        'limits': {
          'notes': 25,
          'trades': 100,
          'live_playbooks': 3,
          'watchlists': 5,
          'alerts': 25,
          'community_posts_per_day': 15,
          'community_comments_per_day': 50,
          'ai_queries_per_month': 20,
          'allow_pdf_export': false,
          'allow_advanced_backtest': false,
        },
        'features': [
          'Up to 25 research notes & 100 logged trades',
          'Up to 3 active playbooks, 5 watchlists & 25 price alerts',
          'Up to 15 community posts/day & 50 replies/day',
          'Up to 20 AI Copilot prompts per month',
          'Full Market Intelligence, World Indices & Screeners',
          'Encrypted Private Messages (E2EE) & push alerts',
          'All core & advanced calculators · Ad-free across every surface',
        ],
      },
      {
        'id': 'tier_enterprise',
        'tier': 'enterprise',
        'name': 'Pro',
        'tagline':
            'High-capacity professional workspace with 10,000 notes, 50,000 trades, 5,000 AI prompts, exports, and advanced backtesting.',
        'monthly_amount': 499.0,
        'annual_monthly_amount': 399.0,
        'currency_symbol': '₹',
        'is_popular': false,
        'is_purchasable': true,
        'badge_label': 'FULL ACCESS',
        'cta_label': 'Subscribe to Pro',
        'limits': {
          'notes': 10000,
          'trades': 50000,
          'live_playbooks': 250,
          'watchlists': 100,
          'alerts': 500,
          'community_posts_per_day': 100,
          'community_comments_per_day': 500,
          'ai_queries_per_month': 5000,
          'allow_pdf_export': true,
          'allow_advanced_backtest': true,
        },
        'features': [
          'Everything in Basic, including Markets, E2EE Messages & ad-free UX',
          'Up to 10,000 research notes & 50,000 logged trades',
          'Up to 250 playbooks, 100 watchlists & 500 price alerts',
          'Up to 100 community posts/day & 500 replies/day',
          'Up to 5,000 AI Copilot prompts per month',
          'CSV & PDF performance exports + advanced backtesting & analytics',
        ],
      },
    ],
    'categories': [
      {
        'id': 'workspace_journaling',
        'name': 'Workspace, Journaling & Playbooks',
        'rows': [
          {
            'id': 'notes',
            'title': 'Research Notes',
            'tooltip':
                'Rich markdown research notes with chart embeds and trade cross-links.',
            'free_value': '3',
            'pro_value': '25',
            'enterprise_value': '10,000',
          },
          {
            'id': 'trades',
            'title': 'Logged Journal Trades',
            'tooltip':
                'Structured trade logs with R-multiple, screenshots, tags, and reviews.',
            'free_value': '15',
            'pro_value': '100',
            'enterprise_value': '50,000',
          },
          {
            'id': 'live_playbooks',
            'title': 'Live Strategy Playbooks',
            'tooltip':
                'Active strategy playbooks linked to trades and public thesis posts.',
            'free_value': '1',
            'pro_value': '3',
            'enterprise_value': '250',
          },
          {
            'id': 'watchlists',
            'title': 'Custom Watchlists',
            'tooltip': 'Saved symbol groups synced across devices.',
            'free_value': '1',
            'pro_value': '5',
            'enterprise_value': '100',
          },
          {
            'id': 'alerts',
            'title': 'Active Price Alerts',
            'tooltip': 'Threshold alerts delivered in-app and via web/mobile push.',
            'free_value': '3',
            'pro_value': '25',
            'enterprise_value': '500',
          },
          {
            'id': 'pdf_export',
            'title': 'PDF & CSV Performance Exports',
            'tooltip':
                'Download trade history, equity curves, and tax-ready CSV/PDF reports.',
            'is_boolean': true,
            'free_value': false,
            'pro_value': false,
            'enterprise_value': true,
          },
          {
            'id': 'advanced_backtest',
            'title': 'Advanced Backtesting & Analytics',
            'tooltip':
                'Deep expectancy, drawdown breakdown, and strategy backtest analytics.',
            'is_boolean': true,
            'free_value': false,
            'pro_value': false,
            'enterprise_value': true,
          },
        ],
      },
      {
        'id': 'markets_calculators_ai',
        'name': 'Market Intelligence, Calculators & AI Copilot',
        'rows': [
          {
            'id': 'market_intelligence',
            'title': 'Market Intelligence Workspace',
            'tooltip':
                'Free gets bounded Community sidebar previews; Basic & Pro unlock full Market Intelligence, screeners, and instrument research.',
            'free_value': 'Limited Community previews',
            'pro_value': 'Full workspace & screeners',
            'enterprise_value': 'Full workspace & screeners',
          },
          {
            'id': 'world_indices_assets',
            'title': 'World Indices, Commodities & Crypto',
            'tooltip':
                'Consolidated live market tables for global indices, commodities, FX, yields, and crypto.',
            'free_value': 'Preview only',
            'pro_value': 'Included',
            'enterprise_value': 'Included',
          },
          {
            'id': 'calculators',
            'title': 'Trading & Risk Calculators',
            'tooltip':
                'Free includes core position-sizing & R:R calculators; Basic & Pro unlock options, Black-Scholes, forex, margin, and tax tools.',
            'free_value': 'Core calculators',
            'pro_value': 'All core & advanced tools',
            'enterprise_value': 'All core & advanced tools',
          },
          {
            'id': 'ai_queries_per_month',
            'title': 'AI Copilot Prompts / Month',
            'tooltip':
                'Multi-provider AI across trade analysis, chat, voice, and note refactoring.',
            'free_value': '5 / mo',
            'pro_value': '20 / mo',
            'enterprise_value': '5,000 / mo',
          },
        ],
      },
      {
        'id': 'community_messaging',
        'name': 'Community Threads & Private Messaging',
        'rows': [
          {
            'id': 'community_posts_per_day',
            'title': 'Community Posts / Day',
            'tooltip':
                'Publish trade setups, theses, polls, charts, and articles on AlphaJournal Community.',
            'free_value': '2 / day',
            'pro_value': '15 / day',
            'enterprise_value': '100 / day',
          },
          {
            'id': 'community_comments_per_day',
            'title': 'Threaded Replies & Comments / Day',
            'tooltip':
                'Join threaded discussions, nested replies, and setup reviews.',
            'free_value': '10 / day',
            'pro_value': '50 / day',
            'enterprise_value': '500 / day',
          },
          {
            'id': 'private_messages',
            'title': 'Encrypted Private Messages (E2EE)',
            'tooltip':
                'End-to-end encrypted direct messaging with traders and push notifications. Not enabled on Free accounts.',
            'is_boolean': true,
            'free_value': false,
            'pro_value': true,
            'enterprise_value': true,
          },
          {
            'id': 'ad_free',
            'title': 'Ad-Free Experience',
            'tooltip':
                'Zero promotional slots across Community feed, sidebars, and public views.',
            'is_boolean': true,
            'free_value': false,
            'pro_value': true,
            'enterprise_value': true,
          },
        ],
      },
      {
        'id': 'sync_performance_security',
        'name': 'Sync, Offline Cache & Account Security',
        'rows': [
          {
            'id': 'offline_stale_cache',
            'title': 'Instant Offline Cache & Delta Sync',
            'tooltip':
                'Instant reopen from local stale-while-revalidate cache with lightweight delta updates for new posts, replies, and stories.',
            'is_boolean': true,
            'free_value': true,
            'pro_value': true,
            'enterprise_value': true,
          },
          {
            'id': 'smart_cdn_media',
            'title': 'Smart CDN Media Delivery',
            'tooltip':
                'Automatic WebP compression and Smart CDN edge caching for crisp, fast chart and attachment loading.',
            'free_value': 'Standard',
            'pro_value': 'High-res WebP',
            'enterprise_value': 'Priority CDN & archive',
          },
          {
            'id': 'multi_device_sessions',
            'title': 'Cross-Subdomain SSO & Device Controls',
            'tooltip':
                'Single sign-on across Workspace & Community with active session tracking and remote sign-out.',
            'is_boolean': true,
            'free_value': true,
            'pro_value': true,
            'enterprise_value': true,
          },
          {
            'id': 'billing_gst',
            'title': 'GST-Inclusive INR Billing & Invoices',
            'tooltip':
                'Transparent INR pricing inclusive of 18% GST with itemized receipts via Razorpay.',
            'free_value': 'Free forever',
            'pro_value': '₹299/mo · ₹2,868/yr',
            'enterprise_value': '₹499/mo · ₹4,788/yr',
          },
        ],
      },
    ],
  };

  @override
  Future<PublicSiteContent> landing() async =>
      PublicSiteContent.fromJson(Map<String, dynamic>.from(_defaultLanding));

  @override
  Future<Map<String, dynamic>> pricing() async =>
      Map<String, dynamic>.from(_defaultPricing);
}

class DatabasePublicSiteRepository implements PublicSiteRepository {
  DatabasePublicSiteRepository(
    this.client, {
    PublicSiteRepository? fallback,
    this.requestTimeout = const Duration(seconds: 8),
  }) : _fallback = fallback ?? MockPublicSiteRepository();
  final SupabaseClient client;
  final PublicSiteRepository _fallback;
  final Duration requestTimeout;

  static const Duration _cacheTtl = Duration(minutes: 15);
  PublicSiteContent? _cachedLanding;
  DateTime? _landingCachedAt;
  Future<PublicSiteContent>? _landingInFlight;
  Map<String, dynamic>? _cachedPricing;
  DateTime? _pricingCachedAt;
  Future<Map<String, dynamic>>? _pricingInFlight;

  static const String _landingThrottleKey = 'public_site:landing';
  static const String _pricingThrottleKey = 'public_site:pricing';

  @override
  Future<PublicSiteContent> landing() async {
    final now = DateTime.now();
    if (_cachedLanding != null &&
        _landingCachedAt != null &&
        now.difference(_landingCachedAt!) < _cacheTtl) {
      return _cachedLanding!;
    }
    if (ActionThrottleGuard.shared.remainingCooldown(_landingThrottleKey) >
        Duration.zero) {
      return _cachedLanding ?? await _fallback.landing();
    }
    if (_landingInFlight != null) return await _landingInFlight!;
    final future = () async {
      try {
        final row = await client
            .from('public_site_pages')
            .select('content')
            .eq('id', 'landing')
            .eq('published', true)
            .maybeSingle()
            .timeout(requestTimeout);
        final content = row?['content'];
        if (content is! Map || content.isEmpty) {
          return _cachedLanding ?? await _fallback.landing();
        }
        final parsed = PublicSiteContent.fromJson(
          Map<String, dynamic>.from(content),
        );
        _cachedLanding = parsed;
        _landingCachedAt = DateTime.now();
        return parsed;
      } catch (error) {
        final retryAfter = ActionThrottleGuard.detectRateLimitDuration(error);
        if (retryAfter != null) {
          ActionThrottleGuard.shared.recordServerRateLimit(
            _landingThrottleKey,
            retryAfter: retryAfter,
          );
        }
        return _cachedLanding ?? await _fallback.landing();
      }
    }();
    _landingInFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_landingInFlight, future)) {
        _landingInFlight = null;
      }
    }
  }

  @override
  Future<Map<String, dynamic>> pricing() async {
    final now = DateTime.now();
    if (_cachedPricing != null &&
        _pricingCachedAt != null &&
        now.difference(_pricingCachedAt!) < _cacheTtl) {
      return Map<String, dynamic>.from(_cachedPricing!);
    }
    if (ActionThrottleGuard.shared.remainingCooldown(_pricingThrottleKey) >
        Duration.zero) {
      if (_cachedPricing != null) {
        return Map<String, dynamic>.from(_cachedPricing!);
      }
    }
    if (_pricingInFlight != null) {
      return Map<String, dynamic>.from(await _pricingInFlight!);
    }
    final future = () async {
      try {
        final row = await client
            .from('pricing_catalogues')
            .select('catalogue')
            .eq('id', 'default')
            .eq('published', true)
            .maybeSingle()
            .timeout(requestTimeout);
        final content = row?['catalogue'];
        if (content is! Map || (content['plans'] as List? ?? []).isEmpty) {
          if (_cachedPricing != null) {
            return Map<String, dynamic>.from(_cachedPricing!);
          }
          throw StateError('No published pricing catalogue is available.');
        }
        final copy = Map<String, dynamic>.from(content);
        _cachedPricing = copy;
        _pricingCachedAt = DateTime.now();
        return copy;
      } catch (error) {
        final retryAfter = ActionThrottleGuard.detectRateLimitDuration(error);
        if (retryAfter != null) {
          ActionThrottleGuard.shared.recordServerRateLimit(
            _pricingThrottleKey,
            retryAfter: retryAfter,
          );
        }
        if (_cachedPricing != null) {
          return Map<String, dynamic>.from(_cachedPricing!);
        }
        rethrow;
      }
    }();
    _pricingInFlight = future;
    try {
      return Map<String, dynamic>.from(await future);
    } finally {
      if (identical(_pricingInFlight, future)) {
        _pricingInFlight = null;
      }
    }
  }
}

DatabasePublicSiteRepository? _sharedDatabasePublicSiteRepository;

PublicSiteRepository publicSiteRepository() {
  if (!SupabaseConfig.isConfigured) {
    return _UnconfiguredPublicSiteRepository();
  }
  final client = SupabaseConfig.client!;
  final existing = _sharedDatabasePublicSiteRepository;
  if (existing != null && identical(existing.client, client)) {
    return existing;
  }
  final created = DatabasePublicSiteRepository(client);
  _sharedDatabasePublicSiteRepository = created;
  return created;
}

class _UnconfiguredPublicSiteRepository extends MockPublicSiteRepository {
  @override
  Future<Map<String, dynamic>> pricing() {
    if (CustomerDataPolicy.allowDemo) {
      return super.pricing();
    }
    return Future<Map<String, dynamic>>.error(
      StateError('Supabase is required to load subscription pricing.'),
    );
  }
}
