import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/data/app_entitlements.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'community_discussion_models.dart';

export 'community_discussion_models.dart';

// ---------------------------------------------------------------------------
// Author
// ---------------------------------------------------------------------------

/// A community user — trader, affiliate partner, or superadmin desk officer.
@immutable
class CommunityAuthor {
  const CommunityAuthor({
    required this.id,
    required this.handle,
    required this.displayName,
    required this.userRole,
    this.avatarUrl,
    this.bio,
    this.tier = AppTier.free,
    this.subscriptionTier = 'free',
    this.subscriptionExpiresAt,
    this.badgeRevokedAt,
    this.subscriptionStatus,
    bool verified = false,
    this.isFollowing = false,
    this.followers = 0,
    this.following = 0,
    this.winRate,
    this.tradingStyle,
    this.experienceLevel,
    this.primaryMarket,
    this.joinedDate,
    this.mutualFollowers = const <String>[],
    this.postsCount = 0,
    this.referralCode,
    this.channelHandle,
    this.audienceReach,
    this.location,
    this.website,
    this.avgHoldDuration,
    this.riskMantra,
  }) : rawVerified = verified;

  final String id;
  final String handle;
  final String displayName;
  final UserRole userRole;
  final String? avatarUrl;
  final String? bio;
  final AppTier tier;
  final String subscriptionTier;
  final DateTime? subscriptionExpiresAt;
  final DateTime? badgeRevokedAt;
  final String? subscriptionStatus;
  final bool rawVerified;
  final bool isFollowing;
  final int followers;
  final int following;
  final double? winRate;
  final String? tradingStyle;
  final String? experienceLevel;
  final String? primaryMarket;
  final String? joinedDate;

  /// Display names of people the current user also follows who follow this author.
  final List<String> mutualFollowers;
  final int postsCount;

  // Affiliate-specific
  final String? referralCode;
  final String? channelHandle;
  final String? audienceReach;

  // Profile meta
  final String? location;
  final String? website;
  final String? avgHoldDuration;
  final String? riskMantra;

  String get cleanHandle => handle.replaceFirst(RegExp(r'^@+'), '').trim();
  String get displayHandle => '@$cleanHandle';

  /// Raw parsed tier before applying the 7-day unpaid badge expiry rule.
  AppTier get rawEffectiveTier =>
      AppTokens.parseTier(subscriptionTier, fallback: tier);

  /// Whether this author's paid subscription badge has lapsed after 7 days
  /// without renewal/payment.
  bool get isSubscriptionBadgeLapsed => SubscriptionBadgePolicy.isBadgeLapsed(
    role: userRole,
    tier: rawEffectiveTier,
    subscriptionExpiresAt: subscriptionExpiresAt,
    badgeRevokedAt: badgeRevokedAt,
    subscriptionStatus: subscriptionStatus,
  );

  /// Effective subscription tier resolved from [subscriptionTier] and [tier],
  /// automatically falling back to [AppTier.free] when unpaid for >= 7 days.
  AppTier get effectiveTier => SubscriptionBadgePolicy.resolveEffectiveTier(
    role: userRole,
    rawTier: rawEffectiveTier,
    subscriptionExpiresAt: subscriptionExpiresAt,
    badgeRevokedAt: badgeRevokedAt,
    subscriptionStatus: subscriptionStatus,
  );

  /// Plan-based verified tick rule:
  /// - Free (`AppTier.free`) customers never display a verified tick.
  /// - Basic (`AppTier.premium`) customers display a Blue tick while active.
  /// - Pro (`AppTier.enterprise`) customers display an Orange/Gold tick while active.
  /// - Customers whose subscription stays unpaid for 7 days have their verified
  ///   badge automatically removed until they renew.
  /// - Affiliate partners and Desk Superadmins display their role tick.
  bool get verified => SubscriptionBadgePolicy.isVerifiedBadgeActive(
    role: userRole,
    rawTier: rawEffectiveTier,
    subscriptionExpiresAt: subscriptionExpiresAt,
    badgeRevokedAt: badgeRevokedAt,
    subscriptionStatus: subscriptionStatus,
  );

  CommunityAuthor copyWith({
    String? handle,
    String? displayName,
    String? avatarUrl,
    bool clearAvatarUrl = false,
    String? bio,
    bool? isFollowing,
    int? followers,
    int? following,
    int? postsCount,
    String? subscriptionTier,
    AppTier? tier,
    DateTime? subscriptionExpiresAt,
    DateTime? badgeRevokedAt,
    String? subscriptionStatus,
    bool? verified,
    double? winRate,
  }) => CommunityAuthor(
    id: id,
    handle: handle ?? this.handle,
    displayName: displayName ?? this.displayName,
    userRole: userRole,
    avatarUrl: clearAvatarUrl ? null : (avatarUrl ?? this.avatarUrl),
    bio: bio ?? this.bio,
    tier: tier ?? this.tier,
    subscriptionTier: subscriptionTier ?? this.subscriptionTier,
    subscriptionExpiresAt: subscriptionExpiresAt ?? this.subscriptionExpiresAt,
    badgeRevokedAt: badgeRevokedAt ?? this.badgeRevokedAt,
    subscriptionStatus: subscriptionStatus ?? this.subscriptionStatus,
    verified: verified ?? rawVerified,
    isFollowing: isFollowing ?? this.isFollowing,
    followers: followers ?? this.followers,
    following: following ?? this.following,
    winRate: winRate ?? this.winRate,
    tradingStyle: tradingStyle,
    experienceLevel: experienceLevel,
    primaryMarket: primaryMarket,
    joinedDate: joinedDate,
    mutualFollowers: mutualFollowers,
    postsCount: postsCount ?? this.postsCount,
    referralCode: referralCode,
    channelHandle: channelHandle,
    audienceReach: audienceReach,
    location: location,
    website: website,
    avgHoldDuration: avgHoldDuration,
    riskMantra: riskMantra,
  );

  Color verifiedColor(UiTheme theme) => switch (userRole) {
    UserRole.customer => AppTokens.verifiedTickColor(
      effectiveTier,
      freeFallback: theme.colors.foregroundMuted,
    ),
    UserRole.affiliate => AppTokens.verifiedProOrange,
    UserRole.userAdmin => theme.colors.destructive,
  };

  String get roleBadgeText => switch (userRole) {
    UserRole.customer => switch (effectiveTier) {
      AppTier.enterprise => 'PRO PLAN',
      AppTier.premium => 'BASIC PLAN',
      AppTier.free => 'FREE PLAN',
    },
    UserRole.affiliate => 'OFFICIAL PARTNER',
    UserRole.userAdmin => 'DESK SUPERADMIN',
  };

  UiIntent get roleBadgeIntent => switch (userRole) {
    UserRole.userAdmin => UiIntent.danger,
    UserRole.affiliate => UiIntent.warning,
    UserRole.customer => switch (effectiveTier) {
      AppTier.enterprise => UiIntent.success,
      AppTier.premium => UiIntent.primary,
      AppTier.free => UiIntent.neutral,
    },
  };
}

/// Result of querying a trader's Followers or Following list under the
/// mutual-follow privacy policy.
@immutable
class ProfileConnectionsResult {
  const ProfileConnectionsResult({
    required this.allowed,
    required this.viewerFollowsTarget,
    required this.targetFollowsViewer,
    required this.traders,
  });

  /// True when the viewer is the profile owner or mutually follows the target.
  final bool allowed;
  final bool viewerFollowsTarget;
  final bool targetFollowsViewer;
  final List<CommunityAuthor> traders;
}

// ---------------------------------------------------------------------------
// Trade Setup Snippet
// ---------------------------------------------------------------------------

/// Embedded trade execution block within a post.
@immutable
class CommunityTradeSetup {
  const CommunityTradeSetup({
    required this.ticker,
    required this.side,
    required this.entry,
    this.exit,
    this.stopLoss,
    this.target,
    this.rMultiple,
    this.pnl,
    this.isWin,
    this.instrumentType,
    this.catalyst,
    this.timeframe,
    this.candles = const <UiCandle>[],
    this.candlesFromImage = false,
  });

  final String ticker;

  /// 'LONG' or 'SHORT'
  final String side;
  final String entry;
  final String? exit;
  final String? stopLoss;
  final String? target;
  final String? rMultiple;
  final String? pnl;
  final bool? isWin;
  final String? instrumentType;
  final String? catalyst;
  final String? timeframe;
  final List<UiCandle> candles;
  final bool candlesFromImage;

  bool get isBullish => side.toUpperCase() == 'LONG';

  CommunityTradeSetup copyWith({
    String? ticker,
    String? side,
    String? entry,
    String? exit,
    String? stopLoss,
    String? target,
    String? rMultiple,
    String? pnl,
    bool? isWin,
    String? instrumentType,
    String? catalyst,
    String? timeframe,
    List<UiCandle>? candles,
    bool? candlesFromImage,
  }) {
    return CommunityTradeSetup(
      ticker: ticker ?? this.ticker,
      side: side ?? this.side,
      entry: entry ?? this.entry,
      exit: exit ?? this.exit,
      stopLoss: stopLoss ?? this.stopLoss,
      target: target ?? this.target,
      rMultiple: rMultiple ?? this.rMultiple,
      pnl: pnl ?? this.pnl,
      isWin: isWin ?? this.isWin,
      instrumentType: instrumentType ?? this.instrumentType,
      catalyst: catalyst ?? this.catalyst,
      timeframe: timeframe ?? this.timeframe,
      candles: candles ?? this.candles,
      candlesFromImage: candlesFromImage ?? this.candlesFromImage,
    );
  }
}

// ---------------------------------------------------------------------------
// Link Preview
// ---------------------------------------------------------------------------

@immutable
class CommunityLinkPreview {
  const CommunityLinkPreview({
    required this.title,
    required this.domain,
    this.url,
    this.imageUrl,
    this.description,
  });

  final String title;
  final String domain;
  final String? url;
  final String? imageUrl;
  final String? description;

  String get effectiveUrl {
    final String? explicit = url?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    return domain.startsWith('http://') || domain.startsWith('https://')
        ? domain
        : 'https://$domain';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'title': title,
    'domain': domain,
    if (url != null && url!.trim().isNotEmpty) 'url': url!.trim(),
    if (imageUrl != null && imageUrl!.trim().isNotEmpty)
      'image_url': imageUrl!.trim(),
    if (description != null && description!.trim().isNotEmpty)
      'description': description!.trim(),
  };

  static CommunityLinkPreview? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final domain = map['domain']?.toString().trim() ?? '';
    final url = map['url']?.toString().trim();
    final title = map['title']?.toString().trim() ?? '';
    if (domain.isEmpty && (url == null || url.isEmpty)) return null;
    final effectiveDomain = domain.isNotEmpty
        ? domain
        : (Uri.tryParse(url!)?.host.replaceFirst(RegExp(r'^www\.'), '') ?? url);
    return CommunityLinkPreview(
      title: title.isNotEmpty ? title : effectiveDomain,
      domain: effectiveDomain,
      url: url?.isNotEmpty == true ? url : null,
      imageUrl: map['image_url']?.toString().trim().isNotEmpty == true
          ? map['image_url'].toString().trim()
          : null,
      description: map['description']?.toString().trim().isNotEmpty == true
          ? map['description'].toString().trim()
          : null,
    );
  }
}

// ---------------------------------------------------------------------------
// Community Hashtag Directory Item
// ---------------------------------------------------------------------------

/// A normalized `#hashtag` entry from `public.community_tags`.
@immutable
class CommunityTag {
  const CommunityTag({
    required this.slug,
    required this.displayName,
    this.category = 'general',
    this.usageCount = 0,
    this.isFeatured = false,
  });

  final String slug;
  final String displayName;
  final String category;
  final int usageCount;
  final bool isFeatured;

  static String sanitizeDisplayName(String raw) {
    final cleaned = raw
        .trim()
        .replaceFirst(RegExp(r'^[#\$]+'), '')
        .replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    if (cleaned.length > 40) return cleaned.substring(0, 40);
    return cleaned;
  }

  static String normalizeSlug(String raw) =>
      sanitizeDisplayName(raw).toLowerCase();

  static const List<CommunityTag> curatedDefaults = <CommunityTag>[
    CommunityTag(slug: 'breakout', displayName: 'Breakout', category: 'technical', isFeatured: true),
    CommunityTag(slug: 'priceaction', displayName: 'PriceAction', category: 'technical', isFeatured: true),
    CommunityTag(slug: 'swingtrading', displayName: 'SwingTrading', category: 'style', isFeatured: true),
    CommunityTag(slug: 'optionstrading', displayName: 'OptionsTrading', category: 'derivatives', isFeatured: true),
    CommunityTag(slug: 'optionsselling', displayName: 'OptionsSelling', category: 'derivatives', isFeatured: true),
    CommunityTag(slug: 'riskmanagement', displayName: 'RiskManagement', category: 'discipline', isFeatured: true),
    CommunityTag(slug: 'riskreward', displayName: 'RiskReward', category: 'discipline', isFeatured: true),
    CommunityTag(slug: 'nifty50', displayName: 'Nifty50', category: 'india', isFeatured: true),
    CommunityTag(slug: 'banknifty', displayName: 'BankNifty', category: 'india', isFeatured: true),
    CommunityTag(slug: 'earningsplay', displayName: 'EarningsPlay', category: 'fundamentals', isFeatured: true),
    CommunityTag(slug: 'scalping', displayName: 'Scalping', category: 'style', isFeatured: true),
    CommunityTag(slug: 'crypto', displayName: 'Crypto', category: 'digital_assets', isFeatured: true),
    CommunityTag(slug: 'macro', displayName: 'Macro', category: 'macro', isFeatured: true),
    CommunityTag(slug: 'journaling', displayName: 'Journaling', category: 'discipline', isFeatured: true),
  ];
}

// ---------------------------------------------------------------------------
// Audio Attachment
// ---------------------------------------------------------------------------

/// Audio clip / track / trader voice note attached to a community post.
@immutable
class CommunityAudioAttachment {
  const CommunityAudioAttachment({
    required this.url,
    required this.title,
    this.artist,
    this.coverUrl,
    this.durationSeconds,
    this.highlightText,
    this.lyrics,
  });

  final String url;
  final String title;
  final String? artist;
  final String? coverUrl;
  final int? durationSeconds;

  /// Optional highlighted line / takeaway shown in the expanded Threads-style card.
  final String? highlightText;

  /// Optional multi-line lyrics or voice transcript snippet.
  final List<String>? lyrics;

  bool get hasExpandedNote =>
      (highlightText?.trim().isNotEmpty ?? false) ||
      (lyrics != null && lyrics!.any((l) => l.trim().isNotEmpty));

  String get formattedDuration {
    final int? sec = durationSeconds;
    if (sec == null || sec <= 0) return '';
    final int mins = sec ~/ 60;
    final int rem = sec % 60;
    return '$mins:${rem.toString().padLeft(2, '0')}';
  }

  CommunityAudioAttachment copyWith({
    String? url,
    String? title,
    String? artist,
    String? coverUrl,
    int? durationSeconds,
    String? highlightText,
    List<String>? lyrics,
  }) => CommunityAudioAttachment(
    url: url ?? this.url,
    title: title ?? this.title,
    artist: artist ?? this.artist,
    coverUrl: coverUrl ?? this.coverUrl,
    durationSeconds: durationSeconds ?? this.durationSeconds,
    highlightText: highlightText ?? this.highlightText,
    lyrics: lyrics ?? this.lyrics,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'url': url,
    'title': title,
    if (artist != null && artist!.trim().isNotEmpty) 'artist': artist!.trim(),
    if (coverUrl != null && coverUrl!.trim().isNotEmpty)
      'cover_url': coverUrl!.trim(),
    if (durationSeconds != null && durationSeconds! > 0)
      'duration_seconds': durationSeconds,
    if (highlightText != null && highlightText!.trim().isNotEmpty)
      'highlight_text': highlightText!.trim(),
    if (lyrics != null && lyrics!.isNotEmpty) 'lyrics': lyrics,
  };

  static CommunityAudioAttachment? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final url = map['url']?.toString().trim() ?? '';
    final title = map['title']?.toString().trim() ?? '';
    if (url.isEmpty && title.isEmpty) return null;
    final rawLyrics = map['lyrics'];
    final List<String>? lyrics = rawLyrics is List
        ? rawLyrics
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList(growable: false)
        : null;
    return CommunityAudioAttachment(
      url: url,
      title: title.isEmpty ? 'Audio clip' : title,
      artist: map['artist']?.toString().trim(),
      coverUrl: map['cover_url']?.toString().trim(),
      durationSeconds: (map['duration_seconds'] as num?)?.toInt(),
      highlightText: map['highlight_text']?.toString().trim(),
      lyrics: (lyrics != null && lyrics.isNotEmpty) ? lyrics : null,
    );
  }
}

// ---------------------------------------------------------------------------
// Community Topic / Sub-Community
// ---------------------------------------------------------------------------

/// A topical hub that posts can belong to (displayed as `author > icon Topic`).
@immutable
class CommunityTopic {
  const CommunityTopic({
    required this.slug,
    required this.name,
    this.emoji = '📈',
    this.description = '',
    this.category = 'markets',
    this.membersCount = 0,
    this.postsCount = 0,
    this.isJoined = false,
    this.isVerified = false,
    this.linkedStrategyId,
    this.isStrategyTopic = false,
  });

  final String slug;
  final String name;
  final String emoji;
  final String description;
  final String category;
  final int membersCount;
  final int postsCount;
  final bool isJoined;
  final bool isVerified;
  final String? linkedStrategyId;
  final bool isStrategyTopic;

  CommunityTopic copyWith({
    String? name,
    String? emoji,
    String? description,
    String? category,
    int? membersCount,
    int? postsCount,
    bool? isJoined,
    bool? isVerified,
    String? linkedStrategyId,
    bool? isStrategyTopic,
  }) => CommunityTopic(
    slug: slug,
    name: name ?? this.name,
    emoji: emoji ?? this.emoji,
    description: description ?? this.description,
    category: category ?? this.category,
    membersCount: membersCount ?? this.membersCount,
    postsCount: postsCount ?? this.postsCount,
    isJoined: isJoined ?? this.isJoined,
    isVerified: isVerified ?? this.isVerified,
    linkedStrategyId: linkedStrategyId ?? this.linkedStrategyId,
    isStrategyTopic: isStrategyTopic ?? this.isStrategyTopic,
  );

  static String normalizeSlug(String raw) {
    final cleaned = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'^[#$]+'), '')
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return cleaned.isEmpty ? 'general' : cleaned;
  }

  static const List<CommunityTopic> curatedDefaults = <CommunityTopic>[
    CommunityTopic(
      slug: 'price-action',
      name: 'Price Action',
      emoji: '📈',
      description: 'Breakouts, market structure, liquidity sweeps, and chart setups.',
    ),
    CommunityTopic(
      slug: 'options-fno',
      name: 'Options & F&O',
      emoji: '⚡',
      description: 'Index options, Greeks, hedging, spreads, and expiry flows.',
    ),
    CommunityTopic(
      slug: 'crypto-desk',
      name: 'Crypto Desk',
      emoji: '🪙',
      description: 'BTC, ETH, on-chain flows, perpetuals, and digital asset setups.',
    ),
    CommunityTopic(
      slug: 'macro-fx',
      name: 'Macro & FX',
      emoji: '🌍',
      description: 'Central banks, yields, commodities, currencies, and global indices.',
    ),
    CommunityTopic(
      slug: 'earnings-fundamentals',
      name: 'Earnings & Research',
      emoji: '📊',
      description: 'Quarterly results, valuation models, sector rotation, and deep dives.',
    ),
    CommunityTopic(
      slug: 'quant-algo',
      name: 'Quant & Algo',
      emoji: '🤖',
      description: 'Systematic strategies, backtests, expectancy, and automation.',
    ),
    CommunityTopic(
      slug: 'trading-psychology',
      name: 'Trading Psychology',
      emoji: '🧠',
      description: 'Discipline, drawdown recovery, journaling habits, and risk mindset.',
    ),
    CommunityTopic(
      slug: 'ai-threads',
      name: 'AI & Market Tech',
      emoji: '✨',
      description: 'AI workflows, Copilot prompts, research tooling, and market data.',
    ),
    CommunityTopic(
      slug: 'market-news',
      name: 'Market News',
      emoji: '📰',
      description: 'Breaking headlines, catalyst summaries, and live session commentary.',
    ),
  ];

  static CommunityTopic resolve(
    String raw, {
    Iterable<CommunityTopic>? available,
  }) {
    final trimmed = raw.trim();
    final slug = normalizeSlug(trimmed);
    if (available != null) {
      for (final t in available) {
        if (t.slug == slug || t.name.toLowerCase() == trimmed.toLowerCase()) {
          return t;
        }
      }
    }
    for (final t in curatedDefaults) {
      if (t.slug == slug || t.name.toLowerCase() == trimmed.toLowerCase()) {
        return t;
      }
    }
    final cleanName = trimmed.replaceAll(RegExp(r'^[#$]+'), '').trim();
    return CommunityTopic(
      slug: slug,
      name: cleanName.isEmpty ? 'General' : cleanName,
      emoji: '💬',
      description: 'Community discussions and trade ideas around $cleanName.',
    );
  }
}

// ---------------------------------------------------------------------------
// Enums & Sentiment
// ---------------------------------------------------------------------------

/// Sentiment tag for trading posts and market theses.
enum CommunitySentiment {
  bullish,
  bearish,
  neutral;

  String get label => switch (this) {
    CommunitySentiment.bullish => 'Bullish',
    CommunitySentiment.bearish => 'Bearish',
    CommunitySentiment.neutral => 'Neutral',
  };

  IconData get icon => switch (this) {
    CommunitySentiment.bullish => Icons.trending_up_rounded,
    CommunitySentiment.bearish => Icons.trending_down_rounded,
    CommunitySentiment.neutral => Icons.trending_flat_rounded,
  };
}

/// Audience reply permissions for posts.
enum CommunityReplyAudience {
  everyone,
  following,
  mentioned;

  String get label => switch (this) {
    CommunityReplyAudience.everyone => 'Everyone can reply',
    CommunityReplyAudience.following => 'Accounts you follow can reply',
    CommunityReplyAudience.mentioned => 'Only accounts you mention can reply',
  };
}

/// Reasons for reporting a community post or trader.
enum CommunityReportReason {
  spam,
  misleading,
  hateful,
  violence,
  nudity,
  financialScam,
  other;

  String get label => switch (this) {
    CommunityReportReason.spam => 'Spam or automated content',
    CommunityReportReason.misleading =>
      'Misleading trade claims or false returns',
    CommunityReportReason.hateful => 'Hate speech or harassment',
    CommunityReportReason.violence => 'Threats or dangerous activities',
    CommunityReportReason.nudity => 'Explicit or inappropriate imagery',
    CommunityReportReason.financialScam =>
      'Financial fraud, phishing or pump-and-dump',
    CommunityReportReason.other => 'Other issue',
  };
}

// ---------------------------------------------------------------------------
// Polls
// ---------------------------------------------------------------------------

/// A single selectable option within an interactive community poll.
@immutable
class CommunityPollOption {
  const CommunityPollOption({
    required this.id,
    required this.text,
    this.votes = 0,
  });

  final String id;
  final String text;
  final int votes;

  CommunityPollOption copyWith({String? text, int? votes}) =>
      CommunityPollOption(
        id: id,
        text: text ?? this.text,
        votes: votes ?? this.votes,
      );
}

/// An interactive poll attached to a community post.
@immutable
class CommunityPoll {
  const CommunityPoll({
    required this.id,
    required this.question,
    required this.options,
    this.expiresAt,
    this.votedOptionIndex,
    this.votedOptionIndices = const <int>[],
    this.allowMultiple = false,
    this.authorId,
    this.authorDisplayName,
    this.authorAvatarUrl,
    this.voterTradingStyles = const <String, int>{},
    this.voterWinRateTiers = const <String, int>{},
  });

  final String id;
  final String question;
  final List<CommunityPollOption> options;
  final DateTime? expiresAt;
  final int? votedOptionIndex;
  final List<int> votedOptionIndices;
  final bool allowMultiple;
  final String? authorId;
  final String? authorDisplayName;
  final String? authorAvatarUrl;
  final Map<String, int> voterTradingStyles;
  final Map<String, int> voterWinRateTiers;

  int get totalVotes => options.fold(0, (sum, opt) => sum + opt.votes);
  bool get hasVoted =>
      votedOptionIndex != null || votedOptionIndices.isNotEmpty;
  bool get isExpired => expiresAt != null && DateTime.now().isAfter(expiresAt!);

  bool hasVotedFor(int index) =>
      votedOptionIndex == index || votedOptionIndices.contains(index);

  double percentageFor(int index) {
    final total = totalVotes;
    if (total == 0) return 0.0;
    return (options[index].votes / total) * 100.0;
  }

  CommunityPoll copyWith({
    List<CommunityPollOption>? options,
    int? votedOptionIndex,
    List<int>? votedOptionIndices,
    bool? allowMultiple,
    String? authorId,
    String? authorDisplayName,
    String? authorAvatarUrl,
    Map<String, int>? voterTradingStyles,
    Map<String, int>? voterWinRateTiers,
  }) => CommunityPoll(
    id: id,
    question: question,
    options: options ?? this.options,
    expiresAt: expiresAt,
    votedOptionIndex: votedOptionIndex ?? this.votedOptionIndex,
    votedOptionIndices: votedOptionIndices ?? this.votedOptionIndices,
    allowMultiple: allowMultiple ?? this.allowMultiple,
    authorId: authorId ?? this.authorId,
    authorDisplayName: authorDisplayName ?? this.authorDisplayName,
    authorAvatarUrl: authorAvatarUrl ?? this.authorAvatarUrl,
    voterTradingStyles: voterTradingStyles ?? this.voterTradingStyles,
    voterWinRateTiers: voterWinRateTiers ?? this.voterWinRateTiers,
  );
}

// ---------------------------------------------------------------------------
// Post Insights & Moderation
// ---------------------------------------------------------------------------

/// Detailed post analytics metrics.
@immutable
class CommunityPostInsights {
  const CommunityPostInsights({
    required this.postId,
    required this.impressions,
    required this.engagements,
    required this.detailExpands,
    required this.profileVisits,
    required this.linkClicks,
    this.shares = 0,
  });

  final String postId;
  final int impressions;
  final int engagements;
  final int detailExpands;
  final int profileVisits;
  final int linkClicks;
  final int shares;

  double get engagementRate =>
      impressions == 0 ? 0.0 : (engagements / impressions) * 100.0;
}

/// Record of a muted user.
@immutable
class CommunityMuteEntry {
  const CommunityMuteEntry({required this.userId, required this.mutedAt});
  final String userId;
  final DateTime mutedAt;
}

/// Record of a blocked user.
@immutable
class CommunityBlockEntry {
  const CommunityBlockEntry({required this.userId, required this.blockedAt});
  final String userId;
  final DateTime blockedAt;
}

// ---------------------------------------------------------------------------
// Direct Messaging Models
// ---------------------------------------------------------------------------

/// Direct message conversation thread.
@immutable
class CommunityConversation {
  const CommunityConversation({
    required this.id,
    required this.peer,
    required this.lastMessage,
    required this.updatedAt,
    this.unreadCount = 0,
  });

  final String id;
  final CommunityAuthor peer;
  final String lastMessage;
  final DateTime updatedAt;
  final int unreadCount;
}

/// A single chat message in a direct message conversation.
@immutable
class CommunityChatMessage {
  const CommunityChatMessage({
    required this.id,
    required this.senderId,
    required this.text,
    required this.sentAt,
    this.isMine = false,
    this.sharedPost,
  });

  final String id;
  final String senderId;
  final String text;
  final DateTime sentAt;
  final bool isMine;
  final CommunityPost? sharedPost;
}

/// Type alias for pagination cursors.
typedef FeedCursor = String?;

// ---------------------------------------------------------------------------
// Post
// ---------------------------------------------------------------------------

@immutable
class CommunityPost {
  const CommunityPost({
    required this.id,
    required this.author,
    required this.body,
    required this.createdAt,
    this.updatedAt,
    this.isPinned = false,
    this.isPublic = true,
    this.repostedBy,
    this.tickers = const <String>[],
    this.tags = const <String>[],
    this.topic,
    this.tradeSetup,
    this.linkPreview,
    this.imageUrl,
    this.imageUrls = const <String>[],
    this.audioAttachment,
    this.likes = 0,
    this.comments = 0,
    this.reposts = 0,
    this.views = 0,
    this.liked = false,
    this.userReaction,
    this.reactions = const <String>[],
    this.reposted = false,
    this.bookmarked = false,
    this.quoted,
    this.quotedDiscussionId,
    this.quotedDiscussionReplyId,
    this.quotedDiscussion,
    this.promotedDiscussionId,
    this.attachment,
    this.poll,
    this.videoUrl,
    this.gifUrl,
    this.sentiment,
    this.replyAudience = CommunityReplyAudience.everyone,
    this.isDeskAlert = false,
    this.isEdited = false,
    this.editedAt,
    this.scheduledFor,
    this.publishStatus = 'published',
    this.contentWarning,
    this.isNfaDisclosed = false,
    this.threadRootId,
    this.threadPosition = 0,
    this.moderationStatus = 'approved',
  });

  final String id;
  final CommunityAuthor author;
  final String body;
  final DateTime createdAt;
  final DateTime? updatedAt;
  final bool isPinned;
  final bool isPublic;

  /// When non-null this post appears as a repost with a banner.
  final String? repostedBy;

  final List<String> tickers;
  final List<String> tags;

  /// Optional topical community hub this post belongs to (e.g. `Price Action`).
  final String? topic;
  final CommunityTradeSetup? tradeSetup;
  final CommunityLinkPreview? linkPreview;
  final String? imageUrl;
  final List<String> imageUrls;

  /// Optional attached audio clip / music track / trader voice note.
  final CommunityAudioAttachment? audioAttachment;
  final int likes;
  final int comments;
  final int reposts;
  final int views;
  final bool liked;
  final String? userReaction;
  final List<String> reactions;
  final bool reposted;
  final bool bookmarked;

  /// A post this one is quoting.
  final CommunityPost? quoted;

  /// Optional linked Topic Discussion shared onto this feed post.
  final String? quotedDiscussionId;

  /// Optional standout Discussion reply quoted alongside [quotedDiscussionId].
  final String? quotedDiscussionReplyId;

  /// Embedded preview of the shared Topic Discussion.
  final CommunityDiscussionSummary? quotedDiscussion;

  /// If this feed post was promoted into a structured Topic Discussion, its ID.
  final String? promotedDiscussionId;

  /// An attached Writing Desk record.
  final AppWritingPostAttachment? attachment;

  /// Optional attached poll.
  final CommunityPoll? poll;

  /// Optional attached video / screen recording URL.
  final String? videoUrl;

  /// Optional GIF attachment URL.
  final String? gifUrl;

  /// Bullish / Bearish sentiment tag.
  final CommunitySentiment? sentiment;

  /// Allowed reply audience.
  final CommunityReplyAudience replyAudience;

  /// Whether this is a desk superadmin broadcast alert.
  final bool isDeskAlert;

  /// Whether the post was edited after publication.
  final bool isEdited;
  final DateTime? editedAt;

  /// If scheduled, the planned publish timestamp.
  final DateTime? scheduledFor;

  /// Lifecycle status ('draft', 'scheduled', 'published').
  final String publishStatus;

  /// Optional spoiler / content warning label hiding sensitive content until tapped.
  final String? contentWarning;

  /// Whether the author attached an explicit Not Financial Advice (NFA) disclosure.
  final bool isNfaDisclosed;

  /// Optional root post ID for multi-post threads.
  final String? threadRootId;

  /// Zero-based position inside a multi-post thread.
  final int threadPosition;

  /// Moderation review status ('approved', 'pending', 'rejected').
  final String moderationStatus;

  bool get isScheduled => publishStatus.trim().toLowerCase() == 'scheduled';

  /// Evaluates client-side reply eligibility matching the database trigger
  /// `private.enforce_comment_reply_audience()`.
  bool canUserReply({
    required String userId,
    String? userHandle,
    bool isFollowedByAuthor = false,
  }) {
    if (userId.isNotEmpty && userId == author.id) return true;
    switch (replyAudience) {
      case CommunityReplyAudience.everyone:
        return true;
      case CommunityReplyAudience.following:
        return isFollowedByAuthor;
      case CommunityReplyAudience.mentioned:
        final clean = (userHandle ?? '')
            .trim()
            .replaceFirst(RegExp(r'^@+'), '')
            .toLowerCase();
        if (clean.isEmpty) return false;
        return RegExp(
          '(?:^|[^A-Za-z0-9_.-])@${RegExp.escape(clean)}(?![A-Za-z0-9_.-])',
          caseSensitive: false,
        ).hasMatch(body);
    }
  }

  /// Returns true when this post is awaiting moderator approval.
  bool get isPendingApproval =>
      moderationStatus.trim().toLowerCase() == 'pending';

  /// Returns the unique ordered list of emoji reactions to display on the badge.
  /// If the current user has reacted, that emoji is guaranteed to appear first.
  List<String> get displayReactions {
    final result = <String>[];
    if (userReaction != null && userReaction!.trim().isNotEmpty && liked) {
      result.add(userReaction!.trim());
    }
    for (final r in reactions) {
      final clean = r.trim();
      if (clean.isNotEmpty && !result.contains(clean)) {
        result.add(clean);
      }
    }
    if (result.isEmpty && liked) {
      result.add('👍');
    }
    return result;
  }

  List<String> get effectiveImageUrls {
    if (imageUrls.isNotEmpty) return imageUrls;
    if (imageUrl != null && imageUrl!.isNotEmpty) return <String>[imageUrl!];
    return const <String>[];
  }

  static const Object _postSentinel = Object();

  CommunityPost copyWith({
    CommunityAuthor? author,
    String? body,
    int? likes,
    int? comments,
    int? reposts,
    int? views,
    bool? liked,
    Object? userReaction = _postSentinel,
    List<String>? reactions,
    bool? reposted,
    bool? bookmarked,
    bool? isPinned,
    bool? isPublic,
    String? repostedBy,
    AppWritingPostAttachment? attachment,
    bool clearAttachment = false,
    CommunityPoll? poll,
    bool clearPoll = false,
    CommunitySentiment? sentiment,
    bool clearSentiment = false,
    CommunityReplyAudience? replyAudience,
    bool? isEdited,
    DateTime? editedAt,
    DateTime? updatedAt,
    List<String>? imageUrls,
    List<String>? tickers,
    List<String>? tags,
    String? topic,
    bool clearTopic = false,
    CommunityTradeSetup? tradeSetup,
    bool clearTradeSetup = false,
    CommunityPost? quoted,
    bool clearQuoted = false,
    String? quotedDiscussionId,
    String? quotedDiscussionReplyId,
    CommunityDiscussionSummary? quotedDiscussion,
    bool clearQuotedDiscussion = false,
    String? promotedDiscussionId,
    String? videoUrl,
    bool clearVideoUrl = false,
    CommunityAudioAttachment? audioAttachment,
    bool clearAudioAttachment = false,
    CommunityLinkPreview? linkPreview,
    bool clearLinkPreview = false,
    DateTime? scheduledFor,
    bool clearScheduledFor = false,
    String? publishStatus,
    String? contentWarning,
    bool clearContentWarning = false,
    bool? isNfaDisclosed,
    String? threadRootId,
    int? threadPosition,
    String? moderationStatus,
  }) => CommunityPost(
    id: id,
    author: author ?? this.author,
    body: body ?? this.body,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    isPinned: isPinned ?? this.isPinned,
    isPublic: isPublic ?? this.isPublic,
    repostedBy: repostedBy ?? this.repostedBy,
    tickers: tickers ?? this.tickers,

    tags: tags ?? this.tags,
    topic: clearTopic ? null : (topic ?? this.topic),
    tradeSetup: clearTradeSetup ? null : (tradeSetup ?? this.tradeSetup),
    linkPreview: clearLinkPreview ? null : (linkPreview ?? this.linkPreview),
    imageUrl: imageUrls == null
        ? imageUrl
        : (imageUrls.isEmpty ? null : imageUrls.first),
    imageUrls: imageUrls ?? this.imageUrls,
    audioAttachment: clearAudioAttachment
        ? null
        : (audioAttachment ?? this.audioAttachment),
    likes: likes ?? this.likes,
    comments: comments ?? this.comments,
    reposts: reposts ?? this.reposts,
    views: views ?? this.views,
    liked: liked ?? this.liked,
    userReaction: identical(userReaction, _postSentinel)
        ? this.userReaction
        : userReaction as String?,
    reactions: reactions ?? this.reactions,
    reposted: reposted ?? this.reposted,
    bookmarked: bookmarked ?? this.bookmarked,
    quoted: clearQuoted ? null : (quoted ?? this.quoted),
    quotedDiscussionId: clearQuotedDiscussion
        ? null
        : (quotedDiscussionId ?? this.quotedDiscussionId),
    quotedDiscussionReplyId: clearQuotedDiscussion
        ? null
        : (quotedDiscussionReplyId ?? this.quotedDiscussionReplyId),
    quotedDiscussion: clearQuotedDiscussion
        ? null
        : (quotedDiscussion ?? this.quotedDiscussion),
    promotedDiscussionId: promotedDiscussionId ?? this.promotedDiscussionId,
    attachment: clearAttachment ? null : (attachment ?? this.attachment),
    poll: clearPoll ? null : (poll ?? this.poll),
    videoUrl: clearVideoUrl ? null : (videoUrl ?? this.videoUrl),
    gifUrl: gifUrl,
    sentiment: clearSentiment ? null : (sentiment ?? this.sentiment),
    replyAudience: replyAudience ?? this.replyAudience,
    isDeskAlert: isDeskAlert,
    isEdited: isEdited ?? this.isEdited,
    editedAt: editedAt ?? this.editedAt,
    scheduledFor: clearScheduledFor ? null : (scheduledFor ?? this.scheduledFor),
    publishStatus: publishStatus ?? this.publishStatus,
    contentWarning: clearContentWarning
        ? null
        : (contentWarning ?? this.contentWarning),
    isNfaDisclosed: isNfaDisclosed ?? this.isNfaDisclosed,
    threadRootId: threadRootId ?? this.threadRootId,
    threadPosition: threadPosition ?? this.threadPosition,
    moderationStatus: moderationStatus ?? this.moderationStatus,
  );
}

// ---------------------------------------------------------------------------
// Comment
// ---------------------------------------------------------------------------

@immutable
class CommunityComment {
  const CommunityComment({
    required this.id,
    required this.postId,
    required this.author,
    required this.body,
    required this.createdAt,
    this.editedAt,
    this.isPinned = false,
    this.likes = 0,
    this.liked = false,
    this.replies = const <CommunityComment>[],
    this.sentiment,
    this.parentCommentId,
    this.userReaction,
    this.reactions = const <String>[],
  });

  final String id;
  final String postId;
  final CommunityAuthor author;
  final String body;
  final DateTime createdAt;
  final DateTime? editedAt;
  final bool isPinned;
  final int likes;
  final bool liked;
  final List<CommunityComment> replies;
  final String? sentiment;
  final String? parentCommentId;
  final String? userReaction;
  final List<String> reactions;

  bool get isEdited => editedAt != null;
  bool get isLiked => liked;

  /// Returns the unique ordered list of emoji reactions to display on the badge.
  /// If the current user has reacted, that emoji is guaranteed to appear first.
  List<String> get displayReactions {
    final result = <String>[];
    if (userReaction != null && userReaction!.trim().isNotEmpty) {
      result.add(userReaction!.trim());
    }
    for (final r in reactions) {
      final clean = r.trim();
      if (clean.isNotEmpty && !result.contains(clean)) {
        result.add(clean);
      }
    }
    if (result.isEmpty && liked) {
      result.add('👍');
    }
    return result;
  }

  static const Object _sentinel = Object();

  CommunityComment copyWith({
    CommunityAuthor? author,
    String? body,
    DateTime? editedAt,
    bool? isPinned,
    int? likes,
    bool? liked,
    List<CommunityComment>? replies,
    String? sentiment,
    String? parentCommentId,
    Object? userReaction = _sentinel,
    List<String>? reactions,
  }) => CommunityComment(
    id: id,
    postId: postId,
    author: author ?? this.author,
    body: body ?? this.body,
    createdAt: createdAt,
    editedAt: editedAt ?? this.editedAt,
    isPinned: isPinned ?? this.isPinned,
    likes: likes ?? this.likes,
    liked: liked ?? this.liked,
    replies: replies ?? this.replies,
    sentiment: sentiment ?? this.sentiment,
    parentCommentId: parentCommentId ?? this.parentCommentId,
    userReaction: identical(userReaction, _sentinel)
        ? this.userReaction
        : userReaction as String?,
    reactions: reactions ?? this.reactions,
  );
}

// ---------------------------------------------------------------------------
// News Item
// ---------------------------------------------------------------------------

@immutable
class CommunityNewsItem {
  const CommunityNewsItem({
    required this.id,
    required this.headline,
    required this.source,
    required this.publishedAt,
    this.summary,
    this.category = 'News',
    this.sentimentScore = 0.0,
    this.articleUrl,
    this.thumbnail,
    this.relatedTickers = const <String>[],
    this.postCount,
  });

  final String id;
  final String headline;
  final String source;
  final DateTime publishedAt;
  final String? summary;
  final String category;
  final double sentimentScore;
  final String? articleUrl;
  final String? thumbnail;
  final List<String> relatedTickers;
  final String? postCount;
}

// ---------------------------------------------------------------------------
// Trending Item
// ---------------------------------------------------------------------------

@immutable
class CommunityTrendItem {
  const CommunityTrendItem({
    required this.id,
    required this.topic,
    required this.category,
    this.postCount,
  });

  final String id;
  final String topic;
  final String category;
  final String? postCount;
}

// ---------------------------------------------------------------------------
// Notification Entry
// ---------------------------------------------------------------------------

enum CommunityNotificationType {
  like,
  comment,
  reply,
  repost,
  follow,
  followBack,
  mention,
  followerPost,
  followerSetup,
  followerPoll,
  followerArticle,
  followerNote,
  followerJournal,
  followerStrategy,
  followerMilestone,
  liveRoomStarted,
  liveRoomReminder,
  pollEnded,
  recordComment,
  recordReply,
  recordLike,
  discussionReply,
  discussionAcceptedAnswer,
  discussionMention,
  discussionShared,
  signal,
  priceAlert,
  watchlistMover,
  marketBrief,
  tickerNews,
  tradeExecution,
  marginAlert,
  message,
  messageRequest,
  messageReaction,
  groupAdded,
  aiInsight,
  subscriptionUpdate,
  subscriptionExpiringSoon,
  subscriptionBadgeRevoked,
  paymentFailed,
  affiliateUpdate,
  exportReady,
  experienceCheckin,
  reviewResolved,
  milestone,
  adminQueue,
  system,
  security;

  /// Wire string sent by Postgres notification triggers and `push-dispatch`.
  String get wireValue => switch (this) {
    like => 'like',
    comment => 'comment',
    reply => 'reply',
    repost => 'repost',
    follow => 'follow',
    followBack => 'follow_back',
    mention => 'mention',
    followerPost => 'follower_post',
    followerSetup => 'follower_setup',
    followerPoll => 'follower_poll',
    followerArticle => 'follower_article',
    followerNote => 'follower_note',
    followerJournal => 'follower_journal',
    followerStrategy => 'follower_strategy',
    followerMilestone => 'follower_milestone',
    liveRoomStarted => 'live_room_started',
    liveRoomReminder => 'live_room_reminder',
    pollEnded => 'poll_ended',
    recordComment => 'record_comment',
    recordReply => 'record_reply',
    recordLike => 'record_like',
    discussionReply => 'discussion_reply',
    discussionAcceptedAnswer => 'discussion_accepted_answer',
    discussionMention => 'discussion_mention',
    discussionShared => 'discussion_shared',
    signal => 'signal',
    priceAlert => 'price_alert',
    watchlistMover => 'watchlist_mover',
    marketBrief => 'market_brief',
    tickerNews => 'ticker_news',
    tradeExecution => 'trade_execution',
    marginAlert => 'margin_alert',
    message => 'message',
    messageRequest => 'message_request',
    messageReaction => 'message_reaction',
    groupAdded => 'group_added',
    aiInsight => 'ai_ready',
    subscriptionUpdate => 'subscription_updated',
    subscriptionExpiringSoon => 'subscription_expiring_soon',
    subscriptionBadgeRevoked => 'subscription_badge_expired',
    paymentFailed => 'payment_failed',
    affiliateUpdate => 'affiliate_update',
    exportReady => 'export_ready',
    experienceCheckin => 'experience_checkin_2h',
    reviewResolved => 'review_resolved',
    milestone => 'journal_milestone',
    adminQueue => 'admin_queue',
    system => 'system',
    security => 'security',
  };

  /// Parses an arbitrary server `type` string with graceful fallback to
  /// [CommunityNotificationType.system] so older/newer backend subtypes never
  /// crash deserialization.
  static CommunityNotificationType fromWire(String? raw) {
    final normalized = (raw ?? '').trim().toLowerCase();
    return switch (normalized) {
      'like' => like,
      'comment' => comment,
      'reply' => reply,
      'repost' => repost,
      'follow' || 'follow_request' => follow,
      'follow_back' => followBack,
      'mention' => mention,
      'follower_post' => followerPost,
      'follower_setup' => followerSetup,
      'follower_poll' => followerPoll,
      'follower_article' => followerArticle,
      'follower_note' => followerNote,
      'follower_journal' => followerJournal,
      'follower_strategy' => followerStrategy,
      'follower_milestone' => followerMilestone,
      'live_room_started' || 'live_room_live' => liveRoomStarted,
      'live_room_reminder' || 'live_room_scheduled' => liveRoomReminder,
      'poll_ended' => pollEnded,
      'record_comment' => recordComment,
      'record_reply' => recordReply,
      'record_like' => recordLike,
      'discussion_reply' => discussionReply,
      'discussion_accepted_answer' => discussionAcceptedAnswer,
      'discussion_mention' => discussionMention,
      'discussion_shared' => discussionShared,
      'signal' => signal,
      'price_alert' => priceAlert,
      'watchlist_mover' || 'volume_spike' => watchlistMover,
      'market_brief' => marketBrief,
      'ticker_news' => tickerNews,
      'trade_execution' => tradeExecution,
      'margin_alert' => marginAlert,
      'message' => message,
      'message_request' => messageRequest,
      'message_reaction' => messageReaction,
      'group_added' || 'group_renamed' => groupAdded,
      'security' || 'security_login' || 'password_changed' || 'e2ee_reset' =>
        security,
      'payment_failed' => paymentFailed,
      'subscription_expiring_soon' ||
      'subscription_renewal_reminder' ||
      'subscription_grace_warning' => subscriptionExpiringSoon,
      'subscription_badge_expired' ||
      'subscription_badge_revoked' ||
      'badge_revoked' => subscriptionBadgeRevoked,
      'export_ready' => exportReady,
      'review_resolved' => reviewResolved,
      _ when normalized.startsWith('ai_') => aiInsight,
      _ when normalized.startsWith('subscription_') => subscriptionUpdate,
      _ when normalized.startsWith('affiliate_') => affiliateUpdate,
      _ when normalized.startsWith('experience_checkin') => experienceCheckin,
      _ when normalized.endsWith('_milestone') => milestone,
      _ when normalized.startsWith('admin_') => adminQueue,
      _ when normalized.startsWith('live_room_') => liveRoomStarted,
      _ when normalized.startsWith('discussion_') => discussionReply,
      _ when normalized.startsWith('follower_') => followerPost,
      _ => system,
    };
  }

  bool get isFollowingAlert => switch (this) {
    followerPost ||
    followerSetup ||
    followerPoll ||
    followerArticle ||
    followerNote ||
    followerJournal ||
    followerStrategy => true,
    _ => false,
  };

  bool get isLiveAlert => this == liveRoomStarted || this == liveRoomReminder;

  bool get isMessageAlert => switch (this) {
    message || messageRequest || messageReaction || groupAdded => true,
    _ => false,
  };

  bool get isMarketAlert => switch (this) {
    signal ||
    priceAlert ||
    watchlistMover ||
    marketBrief ||
    tickerNews ||
    tradeExecution ||
    marginAlert => true,
    _ => false,
  };

  bool get isDiscussionAlert => switch (this) {
    discussionReply ||
    discussionAcceptedAnswer ||
    discussionMention ||
    discussionShared => true,
    _ => false,
  };

  bool get isReplyOrMention => switch (this) {
    comment ||
    reply ||
    mention ||
    recordComment ||
    recordReply ||
    discussionReply ||
    discussionMention ||
    discussionAcceptedAnswer => true,
    _ => false,
  };

  bool get isFollowAlert => this == follow || this == followBack;

  bool get isSubscriptionAlert => switch (this) {
    subscriptionUpdate ||
    subscriptionExpiringSoon ||
    subscriptionBadgeRevoked ||
    paymentFailed => true,
    _ => false,
  };
}

@immutable
class CommunityNotificationItem {
  const CommunityNotificationItem({
    required this.id,
    this.actor,
    required this.type,
    required this.createdAt,
    this.rawType,
    this.category,
    this.title,
    this.body,
    this.postSnippet,
    this.postId,
    this.postImageUrl,
    this.targetKind,
    this.targetId,
    this.deepLink,
    this.groupKey,
    this.actorCount = 1,
    this.secondaryActorIds = const <String>[],
    this.secondaryAvatarUrls = const <String>[],
    this.imageUrl,
    this.priority,
    this.archivedAt,
    this.data = const <String, dynamic>{},
    this.read = false,
    this.isFollowingBack = false,
  });

  final String id;
  final CommunityAuthor? actor;
  final CommunityNotificationType type;
  final DateTime createdAt;
  final String? rawType;
  final String? category;
  final String? title;
  final String? body;
  final String? postSnippet;
  final String? postId;
  final String? postImageUrl;
  final String? targetKind;
  final String? targetId;
  final String? deepLink;
  final String? groupKey;
  final int actorCount;
  final List<String> secondaryActorIds;
  final List<String> secondaryAvatarUrls;
  final String? imageUrl;
  final String? priority;
  final DateTime? archivedAt;
  final Map<String, dynamic> data;
  final bool read;
  final bool isFollowingBack;

  bool get isArchived => archivedAt != null;
  String? get thumbnailUrl => imageUrl ?? postImageUrl;

  /// Resolved topic discussion identifier when this notification targets a
  /// GitHub-style Community Discussion thread.
  String? get discussionId {
    final fromData = data['discussion_id']?.toString().trim();
    if (fromData != null && fromData.isNotEmpty) return fromData;
    final kind = targetKind?.trim().toLowerCase();
    if (kind == 'community_discussion' || kind == 'discussion') {
      final tid = targetId?.trim();
      if (tid != null && tid.isNotEmpty) return tid;
    }
    return null;
  }

  CommunityNotificationItem copyWith({
    String? id,
    CommunityAuthor? actor,
    CommunityNotificationType? type,
    DateTime? createdAt,
    String? rawType,
    String? category,
    String? title,
    String? body,
    String? postSnippet,
    String? postId,
    String? postImageUrl,
    String? targetKind,
    String? targetId,
    String? deepLink,
    String? groupKey,
    int? actorCount,
    List<String>? secondaryActorIds,
    List<String>? secondaryAvatarUrls,
    String? imageUrl,
    String? priority,
    DateTime? archivedAt,
    bool clearArchivedAt = false,
    Map<String, dynamic>? data,
    bool? read,
    bool? isFollowingBack,
  }) {
    return CommunityNotificationItem(
      id: id ?? this.id,
      actor: actor ?? this.actor,
      type: type ?? this.type,
      createdAt: createdAt ?? this.createdAt,
      rawType: rawType ?? this.rawType,
      category: category ?? this.category,
      title: title ?? this.title,
      body: body ?? this.body,
      postSnippet: postSnippet ?? this.postSnippet,
      postId: postId ?? this.postId,
      postImageUrl: postImageUrl ?? this.postImageUrl,
      targetKind: targetKind ?? this.targetKind,
      targetId: targetId ?? this.targetId,
      deepLink: deepLink ?? this.deepLink,
      groupKey: groupKey ?? this.groupKey,
      actorCount: actorCount ?? this.actorCount,
      secondaryActorIds: secondaryActorIds ?? this.secondaryActorIds,
      secondaryAvatarUrls: secondaryAvatarUrls ?? this.secondaryAvatarUrls,
      imageUrl: imageUrl ?? this.imageUrl,
      priority: priority ?? this.priority,
      archivedAt: clearArchivedAt ? null : (archivedAt ?? this.archivedAt),
      data: data ?? this.data,
      read: read ?? this.read,
      isFollowingBack: isFollowingBack ?? this.isFollowingBack,
    );
  }

  IconData get icon => switch (type) {
    CommunityNotificationType.like ||
    CommunityNotificationType.recordLike => Icons.favorite_rounded,
    CommunityNotificationType.comment ||
    CommunityNotificationType.reply ||
    CommunityNotificationType.recordComment ||
    CommunityNotificationType.recordReply => Icons.chat_bubble_rounded,
    CommunityNotificationType.discussionReply => Icons.forum_rounded,
    CommunityNotificationType.discussionAcceptedAnswer =>
      Icons.check_circle_rounded,
    CommunityNotificationType.discussionMention => Icons.alternate_email_rounded,
    CommunityNotificationType.discussionShared => Icons.share_rounded,
    CommunityNotificationType.repost => Icons.repeat_rounded,
    CommunityNotificationType.follow ||
    CommunityNotificationType.followBack => Icons.person_add_rounded,
    CommunityNotificationType.mention => Icons.alternate_email_rounded,
    CommunityNotificationType.followerPost ||
    CommunityNotificationType.followerArticle =>
      Icons.notifications_active_rounded,
    CommunityNotificationType.followerSetup => Icons.candlestick_chart_rounded,
    CommunityNotificationType.followerPoll ||
    CommunityNotificationType.pollEnded => Icons.poll_rounded,
    CommunityNotificationType.followerNote => Icons.description_outlined,
    CommunityNotificationType.followerJournal => Icons.menu_book_rounded,
    CommunityNotificationType.followerStrategy => Icons.route_rounded,
    CommunityNotificationType.liveRoomStarted ||
    CommunityNotificationType.liveRoomReminder => Icons.podcasts_rounded,
    CommunityNotificationType.signal => Icons.auto_graph_rounded,
    CommunityNotificationType.priceAlert => Icons.alarm_on_rounded,
    CommunityNotificationType.watchlistMover => Icons.trending_up_rounded,
    CommunityNotificationType.marketBrief ||
    CommunityNotificationType.tickerNews => Icons.newspaper_rounded,
    CommunityNotificationType.tradeExecution =>
      Icons.check_circle_outline_rounded,
    CommunityNotificationType.marginAlert => Icons.shield_outlined,
    CommunityNotificationType.message ||
    CommunityNotificationType.messageRequest ||
    CommunityNotificationType.groupAdded => Icons.mark_chat_unread_rounded,
    CommunityNotificationType.messageReaction => Icons.add_reaction_outlined,
    CommunityNotificationType.aiInsight => Icons.auto_awesome_rounded,
    CommunityNotificationType.subscriptionUpdate => Icons.workspace_premium_outlined,
    CommunityNotificationType.subscriptionExpiringSoon => Icons.schedule_rounded,
    CommunityNotificationType.subscriptionBadgeRevoked => Icons.verified_outlined,
    CommunityNotificationType.paymentFailed => Icons.credit_card_off_rounded,
    CommunityNotificationType.affiliateUpdate => Icons.handshake_outlined,
    CommunityNotificationType.exportReady => Icons.download_done_rounded,
    CommunityNotificationType.experienceCheckin ||
    CommunityNotificationType.reviewResolved => Icons.star_rounded,
    CommunityNotificationType.followerMilestone ||
    CommunityNotificationType.milestone => Icons.emoji_events_rounded,
    CommunityNotificationType.adminQueue => Icons.admin_panel_settings_outlined,
    CommunityNotificationType.security => Icons.shield_outlined,
    CommunityNotificationType.system => Icons.info_outline_rounded,
  };

  String get label => switch (type) {
    CommunityNotificationType.like => 'liked your post',
    CommunityNotificationType.recordLike => 'liked your shared record',
    CommunityNotificationType.comment => 'commented on your post',
    CommunityNotificationType.reply => 'replied to your thread',
    CommunityNotificationType.recordComment => 'commented on your shared record',
    CommunityNotificationType.recordReply => 'replied on your shared record',
    CommunityNotificationType.discussionReply => 'replied in a discussion',
    CommunityNotificationType.discussionAcceptedAnswer =>
      'marked your reply as Accepted Answer',
    CommunityNotificationType.discussionMention =>
      'mentioned you in a discussion',
    CommunityNotificationType.discussionShared =>
      'shared your discussion to the feed',
    CommunityNotificationType.repost => 'reposted your setup',
    CommunityNotificationType.follow => 'followed you',
    CommunityNotificationType.followBack => 'followed you back',
    CommunityNotificationType.mention => 'mentioned you',
    CommunityNotificationType.followerPost => 'published a new post',
    CommunityNotificationType.followerSetup => 'shared a new trade setup',
    CommunityNotificationType.followerPoll => 'started a new poll',
    CommunityNotificationType.followerArticle => 'published a new article',
    CommunityNotificationType.followerNote => 'shared a public trader note',
    CommunityNotificationType.followerJournal => 'shared a journal entry',
    CommunityNotificationType.followerStrategy => 'shared a strategy playbook',
    CommunityNotificationType.followerMilestone => 'reached a follower milestone',
    CommunityNotificationType.liveRoomStarted => 'started a live room',
    CommunityNotificationType.liveRoomReminder => 'live room starting soon',
    CommunityNotificationType.pollEnded => 'poll results are in',
    CommunityNotificationType.signal => 'published a new signal',
    CommunityNotificationType.priceAlert => 'price alert triggered',
    CommunityNotificationType.watchlistMover => 'watchlist mover alert',
    CommunityNotificationType.marketBrief => 'market session brief',
    CommunityNotificationType.tickerNews => 'watchlist news update',
    CommunityNotificationType.tradeExecution => 'Trade Execution',
    CommunityNotificationType.marginAlert => 'Margin Alert',
    CommunityNotificationType.message => 'sent you a private message',
    CommunityNotificationType.messageRequest => 'sent you a message request',
    CommunityNotificationType.messageReaction => 'reacted to your message',
    CommunityNotificationType.groupAdded => 'added you to a group chat',
    CommunityNotificationType.aiInsight => 'AI Copilot insight ready',
    CommunityNotificationType.subscriptionUpdate => 'Subscription updated',
    CommunityNotificationType.subscriptionExpiringSoon =>
      'Subscription renewal reminder',
    CommunityNotificationType.subscriptionBadgeRevoked =>
      'Verified badge removed — renew plan',
    CommunityNotificationType.paymentFailed => 'Action needed on billing',
    CommunityNotificationType.affiliateUpdate => 'Partner Hub update',
    CommunityNotificationType.exportReady => 'Data export ready',
    CommunityNotificationType.experienceCheckin => 'Share your experience rating',
    CommunityNotificationType.reviewResolved => 'Your feedback was resolved',
    CommunityNotificationType.milestone => 'Milestone unlocked',
    CommunityNotificationType.adminQueue => 'Admin queue item waiting',
    CommunityNotificationType.security => 'Security Alert',
    CommunityNotificationType.system => 'AlphaJournal System Alert',
  };
}

// ---------------------------------------------------------------------------
// Live Audio Space / Room
// ---------------------------------------------------------------------------

enum LiveRoomStatus { live, scheduled, ended }

@immutable
class LivePinnedSetup {
  const LivePinnedSetup({
    required this.ticker,
    required this.side,
    required this.entry,
    required this.stopLoss,
    required this.target,
    required this.note,
  });

  final String ticker;
  final String side; // 'LONG' or 'SHORT'
  final double entry;
  final double stopLoss;
  final double target;
  final String note;

  double get risk => (entry - stopLoss).abs();
  double get reward => (target - entry).abs();
  double get rrRatio => risk > 0 ? (reward / risk) : 1.0;
}

@immutable
class LiveAudioRoom {
  const LiveAudioRoom({
    required this.id,
    required this.title,
    required this.topic,
    required this.host,
    required this.category,
    this.status = LiveRoomStatus.live,
    this.listenerCount = 0,
    this.speakers = const <String>[],
    this.speakerCount = 1,
    this.pinnedSetup,
    this.scheduledFor,
    this.startedAt,
    this.endedAt,
    this.isRecording = false,
    this.tags = const <String>[],
    this.hasReminder = false,
    this.pollBullishVotes = 0,
    this.pollBearishVotes = 0,
  });

  final String id;
  final String title;
  final String topic;
  final CommunityAuthor host;
  final String category;
  final LiveRoomStatus status;
  final int listenerCount;
  final List<String> speakers;
  final int speakerCount;
  final LivePinnedSetup? pinnedSetup;
  final DateTime? scheduledFor;
  final DateTime? startedAt;
  final DateTime? endedAt;
  final bool isRecording;
  final List<String> tags;
  final bool hasReminder;
  final int pollBullishVotes;
  final int pollBearishVotes;

  bool get isLive => status == LiveRoomStatus.live;
  bool get isScheduled => status == LiveRoomStatus.scheduled;
  bool get isEnded => status == LiveRoomStatus.ended;

  int get totalPollVotes => pollBullishVotes + pollBearishVotes;
  double get bullishPercentage =>
      totalPollVotes == 0 ? 0.5 : pollBullishVotes / totalPollVotes;
  double get bearishPercentage =>
      totalPollVotes == 0 ? 0.5 : pollBearishVotes / totalPollVotes;

  factory LiveAudioRoom.fromMap(
    Map<String, dynamic> map, {
    CommunityAuthor? host,
  }) {
    final statusStr = map['status']?.toString().toLowerCase() ?? 'live';
    final status = switch (statusStr) {
      'scheduled' => LiveRoomStatus.scheduled,
      'ended' => LiveRoomStatus.ended,
      _ => LiveRoomStatus.live,
    };

    LivePinnedSetup? setup;
    final ticker = map['pinned_ticker']?.toString();
    if (ticker != null && ticker.isNotEmpty) {
      setup = LivePinnedSetup(
        ticker: ticker,
        side: (map['pinned_side']?.toString().toUpperCase() == 'SHORT')
            ? 'SHORT'
            : 'LONG',
        entry: (map['pinned_entry'] as num?)?.toDouble() ?? 0.0,
        stopLoss: (map['pinned_stop_loss'] as num?)?.toDouble() ?? 0.0,
        target: (map['pinned_target'] as num?)?.toDouble() ?? 0.0,
        note: map['pinned_note']?.toString() ?? '',
      );
    }

    final rawTags = map['tags'];
    final List<String> tags = [];
    if (rawTags is List) {
      tags.addAll(rawTags.map((e) => e.toString()));
    }

    final author =
        host ??
        CommunityAuthor(
          id: map['host_id']?.toString() ?? '',
          handle: 'host',
          displayName: 'Space Host',
          userRole: UserRole.customer,
        );

    return LiveAudioRoom(
      id: map['id']?.toString() ?? '',
      title: map['title']?.toString() ?? 'Live Audio Space',
      topic: map['topic']?.toString() ?? '',
      host: author,
      category: map['category']?.toString() ?? 'Options Trading',
      status: status,
      listenerCount: (map['listener_count'] as num?)?.toInt() ?? 1,
      speakerCount: (map['speaker_count'] as num?)?.toInt() ?? 1,
      speakers: <String>[author.displayName],
      pinnedSetup: setup,
      scheduledFor: map['scheduled_for'] != null
          ? DateTime.tryParse(map['scheduled_for'].toString())
          : null,
      startedAt: map['started_at'] != null
          ? DateTime.tryParse(map['started_at'].toString())
          : null,
      endedAt: map['ended_at'] != null
          ? DateTime.tryParse(map['ended_at'].toString())
          : null,
      isRecording: map['recording_available'] as bool? ?? true,
      tags: tags,
      hasReminder: map['has_reminder'] as bool? ?? false,
      pollBullishVotes: (map['poll_bullish_votes'] as num?)?.toInt() ?? 0,
      pollBearishVotes: (map['poll_bearish_votes'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'id': id,
      'host_id': host.id,
      'title': title,
      'topic': topic,
      'category': category,
      'status': status.name,
      'listener_count': listenerCount,
      'speaker_count': speakerCount,
      'started_at': startedAt?.toIso8601String(),
      'scheduled_for': scheduledFor?.toIso8601String(),
      'ended_at': endedAt?.toIso8601String(),
      'recording_available': isRecording,
      'tags': tags,
      'pinned_ticker': pinnedSetup?.ticker,
      'pinned_side': pinnedSetup?.side,
      'pinned_entry': pinnedSetup?.entry,
      'pinned_stop_loss': pinnedSetup?.stopLoss,
      'pinned_target': pinnedSetup?.target,
      'pinned_note': pinnedSetup?.note,
      'poll_bullish_votes': pollBullishVotes,
      'poll_bearish_votes': pollBearishVotes,
    };
  }

  LiveAudioRoom copyWith({
    String? id,
    String? title,
    String? topic,
    CommunityAuthor? host,
    String? category,
    LiveRoomStatus? status,
    int? listenerCount,
    List<String>? speakers,
    int? speakerCount,
    LivePinnedSetup? pinnedSetup,
    DateTime? scheduledFor,
    DateTime? startedAt,
    DateTime? endedAt,
    bool? isRecording,
    List<String>? tags,
    bool? hasReminder,
    int? pollBullishVotes,
    int? pollBearishVotes,
  }) {
    return LiveAudioRoom(
      id: id ?? this.id,
      title: title ?? this.title,
      topic: topic ?? this.topic,
      host: host ?? this.host,
      category: category ?? this.category,
      status: status ?? this.status,
      listenerCount: listenerCount ?? this.listenerCount,
      speakers: speakers ?? this.speakers,
      speakerCount: speakerCount ?? this.speakerCount,
      pinnedSetup: pinnedSetup ?? this.pinnedSetup,
      scheduledFor: scheduledFor ?? this.scheduledFor,
      startedAt: startedAt ?? this.startedAt,
      endedAt: endedAt ?? this.endedAt,
      isRecording: isRecording ?? this.isRecording,
      tags: tags ?? this.tags,
      hasReminder: hasReminder ?? this.hasReminder,
      pollBullishVotes: pollBullishVotes ?? this.pollBullishVotes,
      pollBearishVotes: pollBearishVotes ?? this.pollBearishVotes,
    );
  }

  bool get recordingAvailable => isRecording;
}

// ---------------------------------------------------------------------------
// Live Audio Space Participants, Messages, and Q&A
// ---------------------------------------------------------------------------

@immutable
class LiveRoomParticipant {
  const LiveRoomParticipant({
    required this.roomId,
    required this.userId,
    required this.displayName,
    this.handle = 'trader',
    this.avatarUrl,
    this.role = 'listener',
    this.isMuted = true,
    this.isHandRaised = false,
    this.handRaisedAt,
    required this.joinedAt,
    this.lastSeenAt,
    this.talkSeconds = 0,
  });

  final String roomId;
  final String userId;
  final String displayName;
  final String handle;
  final String? avatarUrl;
  final String role; // 'host', 'cohost', 'speaker', 'listener'
  final bool isMuted;
  final bool isHandRaised;
  final DateTime? handRaisedAt;
  final DateTime joinedAt;
  final DateTime? lastSeenAt;
  final int talkSeconds;

  bool get isHost => role == 'host';
  bool get isCoHost => role == 'cohost' || role == 'co_host';
  bool get isSpeaker => role == 'speaker' || isHost || isCoHost;
  bool get isStage => isSpeaker;
  bool get isListener => role == 'listener';

  factory LiveRoomParticipant.fromMap(Map<String, dynamic> map) {
    final profile = map['profiles'] as Map<String, dynamic>?;
    return LiveRoomParticipant(
      roomId: map['room_id']?.toString() ?? '',
      userId: map['user_id']?.toString() ?? '',
      displayName:
          profile?['display_name'] as String? ??
          profile?['handle'] as String? ??
          profile?['username'] as String? ??
          map['display_name'] as String? ??
          'Trader',
      handle:
          profile?['handle'] as String? ??
          profile?['username'] as String? ??
          map['handle'] as String? ??
          'trader',
      avatarUrl:
          profile?['avatar_url'] as String? ?? map['avatar_url'] as String?,
      role: map['role']?.toString().toLowerCase() ?? 'listener',
      isMuted: map['is_muted'] as bool? ?? true,
      isHandRaised: map['is_hand_raised'] as bool? ?? false,
      handRaisedAt: map['hand_raised_at'] != null
          ? DateTime.tryParse(map['hand_raised_at'].toString())
          : null,
      joinedAt: map['joined_at'] != null
          ? DateTime.tryParse(map['joined_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
      lastSeenAt: map['last_seen_at'] != null
          ? DateTime.tryParse(map['last_seen_at'].toString())
          : null,
    );
  }

  LiveRoomParticipant copyWith({
    String? roomId,
    String? userId,
    String? displayName,
    String? handle,
    String? avatarUrl,
    String? role,
    bool? isMuted,
    bool? isHandRaised,
    DateTime? handRaisedAt,
    DateTime? joinedAt,
    DateTime? lastSeenAt,
    int? talkSeconds,
  }) {
    return LiveRoomParticipant(
      roomId: roomId ?? this.roomId,
      userId: userId ?? this.userId,
      displayName: displayName ?? this.displayName,
      handle: handle ?? this.handle,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      role: role ?? this.role,
      isMuted: isMuted ?? this.isMuted,
      isHandRaised: isHandRaised ?? this.isHandRaised,
      handRaisedAt: handRaisedAt ?? this.handRaisedAt,
      joinedAt: joinedAt ?? this.joinedAt,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
      talkSeconds: talkSeconds ?? this.talkSeconds,
    );
  }
}

@immutable
class LiveRoomMessage {
  const LiveRoomMessage({
    required this.id,
    required this.roomId,
    required this.senderId,
    required this.senderName,
    this.senderAvatarUrl,
    this.senderRole = 'listener',
    required this.message,
    this.isPinned = false,
    required this.createdAt,
  });

  final String id;
  final String roomId;
  final String senderId;
  final String senderName;
  final String? senderAvatarUrl;
  final String senderRole;
  final String message;
  final bool isPinned;
  final DateTime createdAt;

  bool get isHost => senderRole == 'host';
  bool get isSpeaker =>
      senderRole == 'speaker' || isHost || senderRole == 'cohost';

  factory LiveRoomMessage.fromMap(Map<String, dynamic> map) {
    final profile = map['profiles'] as Map<String, dynamic>?;
    return LiveRoomMessage(
      id: map['id']?.toString() ?? '',
      roomId: map['room_id']?.toString() ?? '',
      senderId: map['sender_id']?.toString() ?? '',
      senderName:
          profile?['display_name'] as String? ??
          profile?['handle'] as String? ??
          profile?['username'] as String? ??
          map['sender_name'] as String? ??
          'Trader',
      senderAvatarUrl:
          profile?['avatar_url'] as String? ??
          map['sender_avatar_url'] as String?,
      senderRole: map['sender_role']?.toString() ?? 'listener',
      message: map['message']?.toString() ?? '',
      isPinned: map['is_pinned'] as bool? ?? false,
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
    );
  }
}

@immutable
class LiveRoomQuestion {
  const LiveRoomQuestion({
    required this.id,
    required this.roomId,
    required this.authorId,
    required this.authorName,
    this.authorAvatarUrl,
    required this.question,
    this.upvotesCount = 0,
    this.isAnswered = false,
    this.hasUpvoted = false,
    this.answeredAt,
    required this.createdAt,
  });

  final String id;
  final String roomId;
  final String authorId;
  final String authorName;
  final String? authorAvatarUrl;
  final String question;
  final int upvotesCount;
  final bool isAnswered;
  final bool hasUpvoted;
  final DateTime? answeredAt;
  final DateTime createdAt;

  factory LiveRoomQuestion.fromMap(
    Map<String, dynamic> map, {
    bool hasUpvoted = false,
  }) {
    final profile = map['profiles'] as Map<String, dynamic>?;
    return LiveRoomQuestion(
      id: map['id']?.toString() ?? '',
      roomId: map['room_id']?.toString() ?? '',
      authorId: map['author_id']?.toString() ?? '',
      authorName:
          profile?['display_name'] as String? ??
          profile?['handle'] as String? ??
          profile?['username'] as String? ??
          map['author_name'] as String? ??
          'Trader',
      authorAvatarUrl:
          profile?['avatar_url'] as String? ??
          map['author_avatar_url'] as String?,
      question: map['question']?.toString() ?? '',
      upvotesCount: (map['upvotes_count'] as num?)?.toInt() ?? 0,
      isAnswered: map['is_answered'] as bool? ?? false,
      hasUpvoted: hasUpvoted,
      answeredAt: map['answered_at'] != null
          ? DateTime.tryParse(map['answered_at'].toString())
          : null,
      createdAt: map['created_at'] != null
          ? DateTime.tryParse(map['created_at'].toString()) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  LiveRoomQuestion copyWith({
    String? id,
    String? roomId,
    String? authorId,
    String? authorName,
    String? authorAvatarUrl,
    String? question,
    int? upvotesCount,
    bool? isAnswered,
    bool? hasUpvoted,
    DateTime? answeredAt,
    DateTime? createdAt,
  }) {
    return LiveRoomQuestion(
      id: id ?? this.id,
      roomId: roomId ?? this.roomId,
      authorId: authorId ?? this.authorId,
      authorName: authorName ?? this.authorName,
      authorAvatarUrl: authorAvatarUrl ?? this.authorAvatarUrl,
      question: question ?? this.question,
      upvotesCount: upvotesCount ?? this.upvotesCount,
      isAnswered: isAnswered ?? this.isAnswered,
      hasUpvoted: hasUpvoted ?? this.hasUpvoted,
      answeredAt: answeredAt ?? this.answeredAt,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}

/// Category of social activity performed by a user in the community.
enum CommunityActivityType { like, comment, repost, post, pollVote }

/// An Instagram-style user activity record (likes, comments, reposts, trades shared).
@immutable
class CommunityActivityItem {
  const CommunityActivityItem({
    required this.id,
    required this.type,
    required this.title,
    required this.timestamp,
    this.subtitle,
    this.targetPostId,
    this.post,
    this.metadata,
  });

  final String id;
  final CommunityActivityType type;
  final String title;
  final String? subtitle;
  final String? targetPostId;
  final CommunityPost? post;
  final DateTime timestamp;
  final Map<String, dynamic>? metadata;
}
