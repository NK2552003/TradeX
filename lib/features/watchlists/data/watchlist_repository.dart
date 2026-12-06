import 'dart:async' show unawaited;

import 'package:alphajournal/core/cache/stale_cache_store.dart';
import 'package:alphajournal/core/config/customer_data_policy.dart';
import 'package:alphajournal/core/config/customer_limitations.dart';
import 'package:alphajournal/core/config/customer_quota_usage.dart';
import 'package:alphajournal/core/config/record_access.dart';
import 'package:alphajournal/features/market_data/data/asset_market_repository.dart';
import 'package:alphajournal/features/market_data/models/market_snapshot.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show CountOption;

abstract class WatchlistRepository {
  Future<List<AppTicker>> getWatchlistTickers({String? category});
  Future<List<String>> getWatchlists();
  Future<void> createWatchlist(String name);
  Future<void> addTickerToWatchlist(String watchlistName, String symbol);
  Future<void> removeTickerFromWatchlist(String watchlistName, String symbol);
  Future<void> setPriceAlert({
    required String symbol,
    required double threshold,
    required String direction, // 'above' or 'below'
  });
}

class WatchlistRepositoryImpl implements WatchlistRepository {
  WatchlistRepositoryImpl._() {
    if (!CustomerDataPolicy.allowDemo) {
      _inMemoryTickers.clear();
      _inMemoryWatchlists.clear();
    }
  }

  static final WatchlistRepositoryImpl instance = WatchlistRepositoryImpl._();

  factory WatchlistRepositoryImpl() => instance;

  final List<AppTicker> _inMemoryTickers = <AppTicker>[
    const AppTicker(
      symbol: 'RELIANCE',
      name: 'Reliance Industries',
      price: 2912.40,
      changePercent: 1.85,
      category: 'Energy',
      isFavorite: true,
      spark: <double>[100, 102, 101, 104, 103, 106, 108],
    ),
    const AppTicker(
      symbol: 'HDFCBANK',
      name: 'HDFC Bank',
      price: 1684.75,
      changePercent: -0.45,
      category: 'Financials',
      isFavorite: true,
      spark: <double>[100, 99, 98, 99.5, 98.8, 99.2],
    ),
    const AppTicker(
      symbol: 'NIFTY50',
      name: 'Nifty 50 Index',
      price: 24380.55,
      changePercent: 0.92,
      category: 'Index',
      isFavorite: true,
      spark: <double>[100, 101, 102, 103, 102.5, 104],
    ),
    const AppTicker(
      symbol: 'TCS',
      name: 'Tata Consultancy Services',
      price: 3902.10,
      changePercent: 2.15,
      category: 'IT',
      isFavorite: false,
      spark: <double>[100, 101.5, 103, 102.8, 104.2],
    ),
  ];

  final List<String> _inMemoryWatchlists = <String>[
    'Default Watchlist',
    'Options Tracker',
    'Crypto Favorites',
  ];

  Future<Map<String, MarketInstrument>> _loadQuoteMap({
    bool refresh = false,
  }) async {
    try {
      final snap = await AssetMarketRepository.shared.snapshotForCurrentTier(
        refresh: refresh,
      );
      return <String, MarketInstrument>{
        for (final q in snap.instruments) q.symbol: q,
      };
    } catch (_) {
      /* Saved symbols can exist without an available snapshot quote. */
      return const <String, MarketInstrument>{};
    }
  }

  AppTicker _tickerFromQuote(
    String symbol,
    MarketInstrument? quote, {
    String? category,
    bool favorite = false,
  }) {
    return AppTicker(
      symbol: symbol,
      name: quote?.name ?? symbol,
      price: quote?.price ?? double.nan,
      changePercent: quote?.changePercent ?? 0,
      spark: quote?.spark ?? const <double>[],
      category: category,
      isFavorite: favorite,
      currencySymbol: quote?.currency == 'INR'
          ? '₹'
          : quote?.currency == 'USD'
          ? r'$'
          : '${quote?.currency ?? ''} ',
      note: quote == null
          ? 'Quote unavailable'
          : 'Bundled snapshot; may be out of date',
    );
  }

  static const String _watchlistNamesCacheNs = 'watchlists_names_v1';
  static const String _watchlistItemsCacheNs = 'watchlists_items_v1';
  static const Duration _watchlistFreshTtl = Duration(minutes: 5);
  static const Duration _watchlistMaxStale = Duration(days: 7);

  @override
  Future<List<AppTicker>> getWatchlistTickers({
    String? category,
    bool forceRefresh = false,
  }) async {
    List<AppTicker> items;
    if (SupabaseConfig.isConfigured) {
      final client = SupabaseConfig.client!;
      final user = client.auth.currentUser;
      if (user == null) throw StateError('Sign in to load your watchlists.');
      final cached = forceRefresh
          ? null
          : await StaleCacheStore.read<List<Map<String, dynamic>>>(
              _watchlistItemsCacheNs,
              actor: user.id,
              decode: (raw) => raw is List
                  ? raw
                        .whereType<Map>()
                        .map((m) => Map<String, dynamic>.from(m))
                        .toList()
                  : const <Map<String, dynamic>>[],
              maxAge: _watchlistMaxStale,
            );
      List<Map<String, dynamic>> rows;
      if (cached != null && cached.isFresh(_watchlistFreshTtl)) {
        rows = cached.data;
      } else {
        try {
          final remote = await client
              .from('watchlist_items')
              .select('ticker, category, is_favorite, watchlists!inner(user_id, name)')
              .eq('watchlists.user_id', user.id)
              .limit(500);
          rows = (remote as List)
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList(growable: false);
          unawaited(
            StaleCacheStore.write(
              _watchlistItemsCacheNs,
              actor: user.id,
              data: rows,
            ),
          );
        } catch (_) {
          if (cached != null) {
            rows = cached.data;
          } else {
            rethrow;
          }
        }
      }
      // Single shared quote snapshot lookup instead of N concurrent calls.
      final quoteBySymbol = await _loadQuoteMap(refresh: forceRefresh);
      items = <AppTicker>[
        for (final row in rows)
          _tickerFromQuote(
            row['ticker'] as String,
            quoteBySymbol[row['ticker'] as String],
            category: row['category'] as String?,
            favorite: row['is_favorite'] as bool? ?? false,
          ),
      ];
    } else {
      final quoteBySymbol = await _loadQuoteMap(refresh: forceRefresh);
      items = <AppTicker>[
        for (final ticker in _inMemoryTickers)
          _tickerFromQuote(
            ticker.symbol,
            quoteBySymbol[ticker.symbol],
            category: ticker.category,
            favorite: ticker.isFavorite,
          ),
      ];
    }
    return category == null || category.isEmpty
        ? items
        : items.where((t) => t.category == category).toList();
  }

  @override
  Future<List<String>> getWatchlists() async {
    if (!SupabaseConfig.isConfigured) return List.of(_inMemoryWatchlists);
    final client = SupabaseConfig.client!;
    final user = client.auth.currentUser;
    if (user == null) throw StateError('Sign in to load watchlists.');
    final cached = await StaleCacheStore.read<List<String>>(
      _watchlistNamesCacheNs,
      actor: user.id,
      decode: (raw) =>
          raw is List ? raw.map((e) => e.toString()).toList() : const <String>[],
      maxAge: _watchlistMaxStale,
    );
    if (cached != null && cached.isFresh(_watchlistFreshTtl)) {
      return List.of(cached.data);
    }
    try {
      final rows = await client
          .from('watchlists')
          .select('name')
          .eq('user_id', user.id);
      final names = [for (final row in rows) row['name'] as String];
      unawaited(
        StaleCacheStore.write(
          _watchlistNamesCacheNs,
          actor: user.id,
          data: names,
        ),
      );
      return names;
    } catch (_) {
      if (cached != null) return List.of(cached.data);
      rethrow;
    }
  }

  @override
  Future<void> createWatchlist(String name) async {
    RecordAccess.requireService();
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('A watchlist name is required.');
    if (SupabaseConfig.isConfigured) {
      final client = SupabaseConfig.client!;
      final user = client.auth.currentUser;
      if (user == null) throw StateError('Sign in to create watchlists.');
      final existingCount = await client
          .from('watchlists')
          .count()
          .eq('user_id', user.id);
      await CustomerLimitations.assertCanCreateWatchlist(
        currentWatchlistCount: existingCount,
      );
      await client.from('watchlists').insert({
        'user_id': user.id,
        'name': clean,
      });
      await StaleCacheStore.remove(_watchlistNamesCacheNs, actor: user.id);
    } else if (!_inMemoryWatchlists.contains(clean)) {
      await CustomerLimitations.assertCanCreateWatchlist(
        currentWatchlistCount: _inMemoryWatchlists.length,
      );
      _inMemoryWatchlists.add(clean);
    }
  }

  @override
  Future<void> addTickerToWatchlist(String watchlistName, String symbol) async {
    RecordAccess.requireService();
    if (SupabaseConfig.isConfigured) {
      final client = SupabaseConfig.client!;
      final user = client.auth.currentUser;
      if (user == null) throw StateError('Sign in to save symbols.');
      final list = await client
          .from('watchlists')
          .select('id')
          .eq('user_id', user.id)
          .eq('name', watchlistName)
          .single();
      await client.from('watchlist_items').upsert({
        'watchlist_id': list['id'],
        'ticker': symbol,
      }, onConflict: 'watchlist_id,ticker');
      await StaleCacheStore.remove(_watchlistItemsCacheNs, actor: user.id);
    } else if (!_inMemoryTickers.any((t) => t.symbol == symbol)) {
      final quoteBySymbol = await _loadQuoteMap();
      _inMemoryTickers.add(_tickerFromQuote(symbol, quoteBySymbol[symbol]));
    }
  }

  @override
  Future<void> removeTickerFromWatchlist(
    String watchlistName,
    String symbol,
  ) async {
    RecordAccess.requireService();
    if (SupabaseConfig.isConfigured) {
      final client = SupabaseConfig.client!;
      final user = client.auth.currentUser;
      if (user == null) throw StateError('Sign in to remove symbols.');
      final list = await client
          .from('watchlists')
          .select('id')
          .eq('user_id', user.id)
          .eq('name', watchlistName)
          .single();
      await client
          .from('watchlist_items')
          .delete()
          .eq('watchlist_id', list['id'])
          .eq('ticker', symbol);
      await StaleCacheStore.remove(_watchlistItemsCacheNs, actor: user.id);
    } else {
      _inMemoryTickers.removeWhere((t) => t.symbol == symbol);
    }
  }

  @override
  Future<void> setPriceAlert({
    required String symbol,
    required double threshold,
    required String direction,
  }) async {
    if (!threshold.isFinite ||
        threshold <= 0 ||
        !const {'above', 'below'}.contains(direction)) {
      throw ArgumentError(
        'Use a positive alert price and an above/below direction.',
      );
    }
    final client = SupabaseConfig.client;
    final user = client?.auth.currentUser;
    if (!SupabaseConfig.isConfigured || client == null || user == null) {
      throw StateError('Sign in to a connected account to save price alerts.');
    }
    final items = await client
        .from('watchlist_items')
        .select('id, alert_armed, watchlists!inner(user_id)')
        .eq('ticker', symbol)
        .eq('watchlists.user_id', user.id)
        .limit(1);
    if (items.isEmpty) {
      throw StateError(
        'Add this symbol to a watchlist before creating an alert.',
      );
    }
    final bool alreadyArmed = items.first['alert_armed'] == true;
    if (!alreadyArmed) {
      final armedRes = await client
          .from('watchlist_items')
          .select('id, watchlists!inner(user_id)')
          .eq('alert_armed', true)
          .eq('watchlists.user_id', user.id)
          .limit(1)
          .count(CountOption.exact);
      await CustomerLimitations.assertCanCreatePriceAlert(
        currentAlertCount: armedRes.count,
      );
    }
    await client
        .from('watchlist_items')
        .update({
          'price_alert_threshold': threshold,
          'price_alert_direction': direction,
          'alert_armed': true,
        })
        .eq('id', items.first['id'])
        .select('id')
        .single();
    await StaleCacheStore.remove(_watchlistItemsCacheNs, actor: user.id);
    CustomerQuotaUsage.invalidate();
  }
}
