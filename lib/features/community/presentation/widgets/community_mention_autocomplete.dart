import 'dart:async';
import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';

/// Server-backed debounced autocomplete suggestion card for `@mentions`,
/// `$cashtags`, and `#hashtags` (including inline `+ Create #tag`) in Community
/// post and comment composers.
class CommunityMentionAutocomplete extends StatefulWidget {
  const CommunityMentionAutocomplete({
    super.key,
    required this.query,
    required this.traders,
    required this.onSelectTrader,
    required this.onSelectTicker,
    this.onSelectTag,
    this.onCreateTag,
    this.repository,
    this.popularTickers = const <String>[
      'NIFTY',
      'BANKNIFTY',
      'RELIANCE',
      'HDFCBANK',
      'TCS',
      'INFY',
      'AAPL',
      'NVDA',
      'BTC',
      'ETH',
    ],
    this.popularTags = const <String>[
      'Breakout',
      'PriceAction',
      'SwingTrading',
      'OptionsTrading',
      'RiskReward',
      'Nifty50',
      'Crypto',
      'Scalping',
    ],
  });

  final String query;
  final List<CommunityAuthor> traders;
  final ValueChanged<CommunityAuthor> onSelectTrader;
  final ValueChanged<String> onSelectTicker;
  final ValueChanged<String>? onSelectTag;
  final ValueChanged<String>? onCreateTag;
  final CommunityRepository? repository;
  final List<String> popularTickers;
  final List<String> popularTags;

  @override
  State<CommunityMentionAutocomplete> createState() =>
      _CommunityMentionAutocompleteState();
}

class _CommunityMentionAutocompleteState
    extends State<CommunityMentionAutocomplete> {
  Timer? _debounce;
  int _requestId = 0;
  bool _loadingRemote = false;

  List<CommunityAuthor> _remoteTraders = const <CommunityAuthor>[];
  List<CommunityTag> _remoteTags = const <CommunityTag>[];
  List<({String ticker, String name, String exchange})> _remoteTickers =
      const <({String ticker, String name, String exchange})>[];

  @override
  void initState() {
    super.initState();
    _scheduleLookup();
  }

  @override
  void didUpdateWidget(covariant CommunityMentionAutocomplete oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query != widget.query ||
        oldWidget.repository != widget.repository) {
      _scheduleLookup();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _scheduleLookup() {
    _debounce?.cancel();
    final repo = widget.repository;
    final raw = widget.query;
    if (repo == null || raw.isEmpty) {
      _remoteTraders = const <CommunityAuthor>[];
      _remoteTags = const <CommunityTag>[];
      _remoteTickers = const <({String ticker, String name, String exchange})>[];
      _loadingRemote = false;
      return;
    }
    final bool isMention = raw.startsWith('@');
    final bool isHashtag = raw.startsWith('#');
    final bool isCashtag = raw.startsWith('\$');
    if (!isMention && !isHashtag && !isCashtag) return;

    final String clean = raw.substring(1).trim();
    final int req = ++_requestId;

    _debounce = Timer(const Duration(milliseconds: 200), () async {
      if (!mounted || req != _requestId) return;
      setState(() => _loadingRemote = true);
      try {
        if (isMention) {
          final rows = await repo.searchProfilesRemote(clean, limit: 6);
          if (!mounted || req != _requestId) return;
          setState(() {
            _remoteTraders = rows;
            _loadingRemote = false;
          });
        } else if (isHashtag) {
          final rows = await repo.searchTagsRemote(clean, limit: 6);
          if (!mounted || req != _requestId) return;
          setState(() {
            _remoteTags = rows;
            _loadingRemote = false;
          });
        } else if (isCashtag) {
          final rows = await repo.searchMarketTickersRemote(clean, limit: 6);
          if (!mounted || req != _requestId) return;
          setState(() {
            _remoteTickers = rows;
            _loadingRemote = false;
          });
        }
      } catch (_) {
        if (!mounted || req != _requestId) return;
        setState(() => _loadingRemote = false);
      }
    });
  }

  Future<void> _handleCreateTag(String displayName) async {
    final repo = widget.repository;
    if (repo != null) {
      try {
        final created = await repo.createTag(displayName);
        if (!mounted) return;
        if (widget.onCreateTag != null) {
          widget.onCreateTag!(created.displayName);
        } else {
          widget.onSelectTag?.call(created.displayName);
        }
        return;
      } catch (_) {}
    }
    if (widget.onCreateTag != null) {
      widget.onCreateTag!(displayName);
    } else {
      widget.onSelectTag?.call(displayName);
    }
  }

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final bool isMention = widget.query.startsWith('@');
    final bool isCashtag = widget.query.startsWith('\$');
    final bool isHashtag = widget.query.startsWith('#');

    if (!isMention && !isCashtag && !isHashtag) return const SizedBox.shrink();

    final cleanQuery = widget.query.substring(1).trim();
    final cleanLower = cleanQuery.toLowerCase();

    // 1. @ Mentions
    if (isMention) {
      final Map<String, CommunityAuthor> merged = <String, CommunityAuthor>{};
      for (final t in _remoteTraders) {
        merged[t.id] = t;
      }
      for (final t in widget.traders) {
        if (merged.containsKey(t.id)) continue;
        if (cleanLower.isEmpty ||
            t.handle.toLowerCase().contains(cleanLower) ||
            t.displayName.toLowerCase().contains(cleanLower)) {
          merged[t.id] = t;
        }
      }
      final matches = merged.values.take(6).toList(growable: false);
      if (matches.isEmpty && !_loadingRemote) return const SizedBox.shrink();

      return UiCard(
        key: const ValueKey<String>('community-mention-autocomplete'),
        variant: UiCardVariant.surface,
        padding: EdgeInsets.symmetric(vertical: context.sp(theme.spacing.xxs)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (_loadingRemote && matches.isEmpty)
              _buildLoadingRow(context, theme, 'Searching traders…'),
            for (final trader in matches)
              InkWell(
                onTap: () => widget.onSelectTrader(trader),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: context.sp(theme.spacing.sm),
                      vertical: context.sp(theme.spacing.xs),
                    ),
                    child: Row(
                      children: <Widget>[
                        UiAvatar(
                          name: trader.displayName,
                          imageUrl: trader.avatarUrl,
                          size: UiSize.xs,
                          verified: trader.verified,
                          verifiedColor: trader.verifiedColor(theme),
                        ),
                        SizedBox(width: context.sp(theme.spacing.xs)),
                        Expanded(
                          child: Row(
                            children: <Widget>[
                              Flexible(
                                child: Text(
                                  trader.displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.uiText.caption.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: theme.colors.foreground,
                                  ),
                                ),
                              ),
                              if (trader.verified) ...<Widget>[
                                SizedBox(width: context.sp(4)),
                                Icon(
                                  Icons.verified_rounded,
                                  size: context.sz(13),
                                  color: trader.verifiedColor(theme),
                                ),
                              ],
                              SizedBox(width: context.sp(4)),
                              Flexible(
                                child: Text(
                                  trader.displayHandle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.uiText.caption.copyWith(
                                    color: theme.colors.foregroundMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    // 2. # Hashtags (with live server search + inline "+ Create #tag")
    if (isHashtag) {
      final Map<String, CommunityTag> merged = <String, CommunityTag>{};
      for (final tag in _remoteTags) {
        merged[tag.slug] = tag;
      }
      if (widget.repository != null) {
        for (final tag in widget.repository!.trendingTags) {
          if (merged.containsKey(tag.slug)) continue;
          if (cleanLower.isEmpty ||
              tag.slug.contains(cleanLower) ||
              tag.displayName.toLowerCase().contains(cleanLower)) {
            merged[tag.slug] = tag;
          }
        }
      }
      for (final raw in widget.popularTags) {
        final slug = CommunityTag.normalizeSlug(raw);
        if (slug.isEmpty || merged.containsKey(slug)) continue;
        if (cleanLower.isEmpty || slug.contains(cleanLower)) {
          merged[slug] = CommunityTag(slug: slug, displayName: raw);
        }
      }

      final matches = merged.values.take(5).toList(growable: false);
      final String sanitizedCustom = CommunityTag.sanitizeDisplayName(cleanQuery);
      final String customSlug = sanitizedCustom.toLowerCase();
      final bool canCreateNew =
          sanitizedCustom.length >= 2 &&
          !merged.containsKey(customSlug) &&
          (widget.onCreateTag != null || widget.onSelectTag != null);

      if (matches.isEmpty && !canCreateNew && !_loadingRemote) {
        return const SizedBox.shrink();
      }

      return UiCard(
        key: const ValueKey<String>('community-hashtag-autocomplete'),
        variant: UiCardVariant.surface,
        padding: EdgeInsets.symmetric(vertical: context.sp(theme.spacing.xxs)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (_loadingRemote && matches.isEmpty)
              _buildLoadingRow(context, theme, 'Searching tags…'),
            if (canCreateNew)
              InkWell(
                key: ValueKey<String>('autocomplete-create-tag-$customSlug'),
                onTap: () => _handleCreateTag(sanitizedCustom),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: context.sp(theme.spacing.sm),
                      vertical: context.sp(theme.spacing.xs),
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.add_circle_outline_rounded,
                          size: context.sz(16),
                          color: theme.colors.success,
                        ),
                        SizedBox(width: context.sp(theme.spacing.xs)),
                        Expanded(
                          child: Text(
                            'Create #$sanitizedCustom',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.uiText.bodyStrong.copyWith(
                              color: theme.colors.success,
                            ),
                          ),
                        ),
                        const UiBadge(
                          label: 'New tag',
                          intent: UiIntent.success,
                          variant: UiBadgeVariant.soft,
                          size: UiSize.xs,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            for (final tag in matches)
              InkWell(
                onTap: () => widget.onSelectTag?.call(tag.displayName),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: context.sp(theme.spacing.sm),
                      vertical: context.sp(theme.spacing.xs),
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.tag_rounded,
                          size: context.sz(14),
                          color: theme.colors.info,
                        ),
                        SizedBox(width: context.sp(theme.spacing.xs)),
                        Expanded(
                          child: Text(
                            '#${tag.displayName}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.uiText.bodyStrong.copyWith(
                              color: theme.colors.info,
                            ),
                          ),
                        ),
                        if (tag.usageCount > 0)
                          Text(
                            '${uiCompactNumber(tag.usageCount)} ${tag.usageCount == 1 ? 'post' : 'posts'}',
                            style: context.uiText.caption.copyWith(
                              color: theme.colors.foregroundMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    // 3. $ Cashtags
    final Map<String, ({String ticker, String name, String exchange})> merged =
        <String, ({String ticker, String name, String exchange})>{};
    for (final item in _remoteTickers) {
      merged[item.ticker] = item;
    }
    for (final raw in widget.popularTickers) {
      final sym = raw.toUpperCase();
      if (merged.containsKey(sym)) continue;
      if (cleanLower.isEmpty || sym.toLowerCase().contains(cleanLower)) {
        merged[sym] = (ticker: sym, name: '', exchange: '');
      }
    }
    final tickerMatches = merged.values.take(6).toList(growable: false);
    if (tickerMatches.isEmpty && !_loadingRemote) {
      return const SizedBox.shrink();
    }

    return UiCard(
      key: const ValueKey<String>('community-cashtag-autocomplete'),
      variant: UiCardVariant.surface,
      padding: EdgeInsets.symmetric(vertical: context.sp(theme.spacing.xxs)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (_loadingRemote && tickerMatches.isEmpty)
            _buildLoadingRow(context, theme, 'Searching symbols…'),
          for (final item in tickerMatches)
            InkWell(
              onTap: () => widget.onSelectTicker(item.ticker),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: context.sp(theme.spacing.sm),
                    vertical: context.sp(theme.spacing.xs),
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        Icons.show_chart_rounded,
                        size: context.sz(14),
                        color: theme.colors.success,
                      ),
                      SizedBox(width: context.sp(theme.spacing.xs)),
                      Text(
                        '\$${item.ticker}',
                        style: context.uiText.bodyStrong.copyWith(
                          color: theme.colors.success,
                        ),
                      ),
                      if (item.name.isNotEmpty) ...<Widget>[
                        SizedBox(width: context.sp(theme.spacing.xs)),
                        Expanded(
                          child: Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.uiText.caption.copyWith(
                              color: theme.colors.foregroundMuted,
                            ),
                          ),
                        ),
                      ] else
                        const Spacer(),
                      if (item.exchange.isNotEmpty)
                        UiBadge(
                          label: item.exchange,
                          size: UiSize.xs,
                          variant: UiBadgeVariant.soft,
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildLoadingRow(BuildContext context, UiTheme theme, String label) {
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: context.sp(theme.spacing.sm),
        vertical: context.sp(theme.spacing.xs),
      ),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: context.sz(14),
            height: context.sz(14),
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: theme.colors.primary,
            ),
          ),
          SizedBox(width: context.sp(theme.spacing.xs)),
          Text(
            label,
            style: context.uiText.caption.copyWith(
              color: theme.colors.foregroundMuted,
            ),
          ),
        ],
      ),
    );
  }
}
