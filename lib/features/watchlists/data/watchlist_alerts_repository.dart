import 'package:flutter/foundation.dart';

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/config/supabase_config.dart';

enum PriceAlertDirection {
  above('above', 'Rises above'),
  below('below', 'Drops below');

  const PriceAlertDirection(this.wireValue, this.label);
  final String wireValue;
  final String label;

  static PriceAlertDirection fromWire(String? raw) =>
      raw?.toLowerCase().trim() == 'below' ? below : above;
}

@immutable
class WatchlistPriceAlert {
  const WatchlistPriceAlert({
    required this.id,
    required this.symbol,
    required this.direction,
    required this.targetPrice,
    this.exchange,
    this.repeat = false,
    this.isActive = true,
    this.triggeredAt,
    this.createdAt,
  });

  final String id;
  final String symbol;
  final PriceAlertDirection direction;
  final double targetPrice;
  final String? exchange;
  final bool repeat;
  final bool isActive;
  final DateTime? triggeredAt;
  final DateTime? createdAt;

  factory WatchlistPriceAlert.fromMap(Map<String, dynamic> map) {
    return WatchlistPriceAlert(
      id: map['id']?.toString() ?? '',
      symbol: map['symbol']?.toString().toUpperCase().trim() ?? '',
      direction: PriceAlertDirection.fromWire(
        (map['condition'] ?? map['direction'])?.toString(),
      ),
      targetPrice:
          ((map['target_value'] ?? map['target_price']) as num?)?.toDouble() ??
          0,
      exchange: map['exchange']?.toString(),
      repeat: map['repeat'] == true,
      isActive: map['is_active'] != false,
      triggeredAt: DateTime.tryParse(
        (map['last_triggered_at'] ?? map['triggered_at'])?.toString() ?? '',
      ),
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? ''),
    );
  }
}

/// Manages per-user watchlist price alerts backed by `public.price_alerts`.
///
/// Server-side `private.enforce_price_alert_quota()` strictly enforces the
/// authoritative tier cap (Free = 3 active alerts, Basic/Pro = 50 active
/// alerts); [quotaForTier] mirrors that value for immediate UI feedback.
class WatchlistAlertsRepository extends ChangeNotifier {
  WatchlistAlertsRepository._();

  static final WatchlistAlertsRepository instance =
      WatchlistAlertsRepository._();

  static const int freeQuota = 3;
  static const int paidQuota = 50;

  static int quotaForTier(AppTier tier) =>
      tier.index >= AppTier.premium.index ? paidQuota : freeQuota;

  List<WatchlistPriceAlert> _alerts = const <WatchlistPriceAlert>[];
  bool _loading = false;
  bool _loaded = false;
  String? _loadedUserId;
  Future<List<WatchlistPriceAlert>>? _inFlightFetch;
  String? _error;

  List<WatchlistPriceAlert> get alerts => _alerts;
  List<WatchlistPriceAlert> get activeAlerts =>
      _alerts.where((a) => a.isActive).toList(growable: false);
  bool get loading => _loading;
  bool get loaded => _loaded;
  String? get error => _error;

  List<WatchlistPriceAlert> alertsForSymbol(String symbol) {
    final normalized = symbol.trim().toUpperCase();
    return _alerts
        .where((a) => a.symbol == normalized && a.isActive)
        .toList(growable: false);
  }

  Future<List<WatchlistPriceAlert>> fetchAll({bool force = false}) async {
    final client = SupabaseConfig.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      final bool hadState =
          _alerts.isNotEmpty || _loaded || _loading || _error != null;
      _alerts = const <WatchlistPriceAlert>[];
      _loaded = false;
      _loadedUserId = null;
      _inFlightFetch = null;
      _loading = false;
      _error = null;
      if (hadState) notifyListeners();
      return _alerts;
    }
    if (_loaded && !force && _loadedUserId == user.id) return _alerts;
    if (_inFlightFetch != null && !force && _loadedUserId == user.id) {
      return _inFlightFetch!;
    }

    final String targetUserId = user.id;
    _loadedUserId = targetUserId;
    final Future<List<WatchlistPriceAlert>> request = () async {
      _loading = true;
      _error = null;
      notifyListeners();
      try {
        final rows = await client
            .from('price_alerts')
            .select(
              'id,symbol,exchange,condition,target_value,repeat,is_active,last_triggered_at,created_at',
            )
            .eq('user_id', targetUserId)
            .order('created_at', ascending: false)
            .limit(100);
        if (SupabaseConfig.client?.auth.currentUser?.id != targetUserId) {
          return _alerts;
        }
        _alerts = (rows as List<dynamic>)
            .whereType<Map<String, dynamic>>()
            .map(WatchlistPriceAlert.fromMap)
            .toList(growable: false);
        _loaded = true;
        _loadedUserId = targetUserId;
      } catch (err) {
        if (SupabaseConfig.client?.auth.currentUser?.id == targetUserId) {
          _error = 'Unable to load price alerts.';
        }
      } finally {
        _loading = false;
        notifyListeners();
      }
      return _alerts;
    }();
    _inFlightFetch = request;
    try {
      return await request;
    } finally {
      if (identical(_inFlightFetch, request)) {
        _inFlightFetch = null;
      }
    }
  }

  Future<WatchlistPriceAlert> createAlert({
    required String symbol,
    required PriceAlertDirection direction,
    required double targetPrice,
    required AppTier tier,
    String? exchange,
    bool repeat = false,
  }) async {
    final normalized = symbol.trim().toUpperCase();
    if (normalized.isEmpty) {
      throw ArgumentError('Symbol is required.');
    }
    if (targetPrice <= 0 || !targetPrice.isFinite) {
      throw ArgumentError('Enter a valid target price above 0.');
    }
    final cap = quotaForTier(tier);
    if (activeAlerts.length >= cap) {
      throw StateError(
        tier.index >= AppTier.premium.index
            ? 'You reached the limit of $paidQuota active price alerts.'
            : 'Free accounts can keep up to $freeQuota active price alerts. Upgrade to Basic or Pro for up to $paidQuota.',
      );
    }
    final client = SupabaseConfig.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) {
      throw StateError('Sign in to save price alerts.');
    }
    final cleanExchange = exchange?.trim().toUpperCase();
    final row = await client
        .from('price_alerts')
        .insert(<String, dynamic>{
          'user_id': user.id,
          'symbol': normalized,
          if (cleanExchange != null && cleanExchange.isNotEmpty)
            'exchange': cleanExchange.length > 16
                ? cleanExchange.substring(0, 16)
                : cleanExchange,
          'condition': direction.wireValue,
          'target_value': targetPrice,
          'repeat': repeat,
          'is_active': true,
        })
        .select(
          'id,symbol,exchange,condition,target_value,repeat,is_active,last_triggered_at,created_at',
        )
        .single();
    final created = WatchlistPriceAlert.fromMap(row);
    _alerts = <WatchlistPriceAlert>[created, ..._alerts];
    _loaded = true;
    _loadedUserId = user.id;
    notifyListeners();
    return created;
  }

  Future<void> deleteAlert(String id) async {
    final previous = _alerts;
    _alerts = _alerts.where((a) => a.id != id).toList(growable: false);
    notifyListeners();
    final client = SupabaseConfig.client;
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    try {
      await client
          .from('price_alerts')
          .delete()
          .eq('id', id)
          .eq('user_id', user.id);
    } catch (_) {
      _alerts = previous;
      notifyListeners();
      rethrow;
    }
  }

  void resetForSignOut() {
    _alerts = const <WatchlistPriceAlert>[];
    _loading = false;
    _loaded = false;
    _loadedUserId = null;
    _inFlightFetch = null;
    _error = null;
    notifyListeners();
  }
}
