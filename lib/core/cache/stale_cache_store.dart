import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Immutable envelope returned when hydrating a persistent stale-while-revalidate
/// cache entry from [StaleCacheStore].
@immutable
class CachedEnvelope<T> {
  const CachedEnvelope({
    required this.data,
    required this.cachedAt,
    required this.actor,
    this.watermark,
    this.version = 1,
  });

  final T data;
  final DateTime cachedAt;
  final String actor;

  /// Optional high-water timestamp (for example the newest `created_at` or
  /// `updated_at` seen in [data]) used to request only incremental deltas from
  /// Supabase instead of full collection refetches.
  final DateTime? watermark;
  final int version;

  Duration age({DateTime? now}) {
    final Duration diff = (now ?? DateTime.now().toUtc()).difference(cachedAt);
    return diff.isNegative ? Duration.zero : diff;
  }

  bool isFresh(Duration ttl, {DateTime? now}) {
    if (StaleCacheStore.isInvalidatedByFreshLaunch(cachedAt)) {
      return false;
    }
    return age(now: now) <= ttl;
  }

  bool isUsableStale(Duration maxStale, {DateTime? now}) =>
      age(now: now) <= maxStale;
}

/// Persistent, actor-scoped stale-while-revalidate (SWR) cache backed by
/// [SharedPreferences] so cold app restarts (including closing and clearing an
/// installed app from recent windows) hydrate instantaneously without
/// re-downloading entire tables from Supabase.
///
/// Security invariant: every entry is scoped to an explicit `actor` (user ID or
/// `'guest'`), and [clearForActor] / [clearAll] purge cached entries on sign-out
/// or plan downgrade. Never store plaintext end-to-end encrypted secrets here.
class StaleCacheStore {
  const StaleCacheStore._();

  static const String keyPrefix = 'aj_swr_v1:';
  static const String throttlePrefix = 'aj_throttle_v1:';
  static const String recentIdsPrefix = 'aj_recent_ids_v1:';

  /// Default per-entry cap (640 KB) so browser `localStorage` stays comfortably
  /// within the 5 MB origin quota across all cached namespaces while giving
  /// rich feed & thread snapshots headroom.
  static const int defaultMaxBytes = 640 * 1024;

  static DateTime? _freshLaunchBoundary;

  /// UTC timestamp recorded on a fresh app/web open (not a warm resume from
  /// OS Recents / recent windows). Cached entries and read-sync throttles
  /// stamped before this boundary are treated as stale so every page fetches
  /// refreshed live data automatically while keeping cached data available for
  /// instant first paint and offline fallback.
  static DateTime? get freshLaunchBoundary => _freshLaunchBoundary;

  /// Marks the start of a fresh app or web open.
  static void markFreshLaunchBoundary({DateTime? at}) {
    _freshLaunchBoundary = (at ?? DateTime.now()).toUtc();
  }

  /// Clears the fresh-launch boundary (for deterministic unit tests).
  @visibleForTesting
  static void clearFreshLaunchBoundaryForTest() {
    _freshLaunchBoundary = null;
  }

  /// Returns `true` when a fresh-launch boundary is active and [timestamp]
  /// predates it (or is null). Once fresh data is synced during the current
  /// session (`timestamp >= _freshLaunchBoundary`), returns `false` so warm
  /// resumes from Recents / recent windows stay fast and non-disruptive.
  static bool isInvalidatedByFreshLaunch(DateTime? timestamp) {
    final DateTime? boundary = _freshLaunchBoundary;
    if (boundary == null) return false;
    if (timestamp == null) return true;
    return timestamp.toUtc().isBefore(boundary);
  }

  /// Estimates the UTF-8 byte length of [data] once JSON-encoded.
  static int estimateEncodedBytes(Object? data) {
    try {
      return utf8.encode(jsonEncode(data)).length;
    } catch (_) {
      return 0;
    }
  }

  static String _normalizeActor(String actor) {
    final String clean = actor.trim();
    return clean.isEmpty ? 'guest' : clean;
  }

  static String storageKey(String namespace, {required String actor}) =>
      '$keyPrefix$namespace:${_normalizeActor(actor)}';

  static String _throttleStorageKey(String key, {required String actor}) =>
      '$throttlePrefix$key:${_normalizeActor(actor)}';

  static String _recentIdsStorageKey(
    String namespace, {
    required String actor,
  }) => '$recentIdsPrefix$namespace:${_normalizeActor(actor)}';

  /// Reads a previously persisted [CachedEnvelope] for [namespace] and [actor].
  ///
  /// Returns `null` when absent, corrupt, version-mismatched, actor-mismatched,
  /// or older than [maxAge].
  static Future<CachedEnvelope<T>?> read<T>(
    String namespace, {
    required String actor,
    required T Function(Object? raw) decode,
    int expectedVersion = 1,
    Duration? maxAge,
    DateTime? now,
  }) async {
    final String normalizedActor = _normalizeActor(actor);
    final String key = storageKey(namespace, actor: normalizedActor);
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return null;

      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) {
        await prefs.remove(key);
        return null;
      }

      final int version = (decoded['v'] as num?)?.toInt() ?? 0;
      final String storedActor = decoded['actor']?.toString() ?? '';
      final DateTime? cachedAt = DateTime.tryParse(
        decoded['cached_at']?.toString() ?? '',
      )?.toUtc();
      if (version != expectedVersion ||
          storedActor != normalizedActor ||
          cachedAt == null) {
        await prefs.remove(key);
        return null;
      }

      final DateTime referenceNow = (now ?? DateTime.now()).toUtc();
      if (maxAge != null && referenceNow.difference(cachedAt) > maxAge) {
        await prefs.remove(key);
        return null;
      }

      final DateTime? watermark = DateTime.tryParse(
        decoded['watermark']?.toString() ?? '',
      )?.toUtc();
      final T value = decode(decoded['data']);
      return CachedEnvelope<T>(
        data: value,
        cachedAt: cachedAt,
        actor: storedActor,
        watermark: watermark,
        version: version,
      );
    } catch (e) {
      debugPrint('[StaleCacheStore] read($namespace) ignored: $e');
      try {
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        await prefs.remove(key);
      } catch (_) {}
      return null;
    }
  }

  /// Writes [data] into the persistent SWR store with a [watermark] timestamp.
  /// Returns `false` if the serialized payload exceeds [maxBytes] or storage is
  /// unavailable.
  static Future<bool> write(
    String namespace, {
    required String actor,
    required Object? data,
    DateTime? watermark,
    int version = 1,
    int maxBytes = defaultMaxBytes,
    DateTime? now,
  }) async {
    final String normalizedActor = _normalizeActor(actor);
    final String key = storageKey(namespace, actor: normalizedActor);
    try {
      final Map<String, dynamic> envelope = <String, dynamic>{
        'v': version,
        'actor': normalizedActor,
        'cached_at': (now ?? DateTime.now()).toUtc().toIso8601String(),
        if (watermark != null) 'watermark': watermark.toUtc().toIso8601String(),
        'data': data,
      };
      final String encoded = jsonEncode(envelope);
      if (utf8.encode(encoded).length > maxBytes) {
        debugPrint(
          '[StaleCacheStore] write($namespace) skipped: payload exceeds $maxBytes bytes.',
        );
        return false;
      }
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      try {
        return await prefs.setString(key, encoded);
      } catch (writeError) {
        if (!kIsWeb) rethrow;
        // Browser localStorage shares a ~5 MB origin quota. Evict the oldest
        // SWR entries (never auth, theme, or consent preferences) and retry once.
        final int evicted = await _evictOldestEntries(
          prefs,
          excludeKey: key,
          maxEvictions: 3,
        );
        if (evicted == 0) rethrow;
        return await prefs.setString(key, encoded);
      }
    } catch (e) {
      debugPrint('[StaleCacheStore] write($namespace) warning: $e');
      return false;
    }
  }

  /// Evicts up to [maxEvictions] oldest `aj_swr_v1:*` entries to reclaim space
  /// when browser `localStorage` reaches quota.
  static Future<int> _evictOldestEntries(
    SharedPreferences prefs, {
    String? excludeKey,
    int maxEvictions = 3,
  }) async {
    final List<({String key, int cachedAtMs})> candidates =
        <({String key, int cachedAtMs})>[];
    for (final String k in prefs.getKeys()) {
      if (!k.startsWith(keyPrefix) || k == excludeKey) continue;
      int cachedAtMs = 0;
      try {
        final String? raw = prefs.getString(k);
        if (raw != null && raw.isNotEmpty) {
          final Object? decoded = jsonDecode(raw);
          if (decoded is Map) {
            final DateTime? ts = DateTime.tryParse(
              decoded['cached_at']?.toString() ?? '',
            )?.toUtc();
            cachedAtMs = ts?.millisecondsSinceEpoch ?? 0;
          }
        }
      } catch (_) {
        cachedAtMs = 0;
      }
      candidates.add((key: k, cachedAtMs: cachedAtMs));
    }
    candidates.sort((a, b) => a.cachedAtMs.compareTo(b.cachedAtMs));
    int removed = 0;
    for (final candidate in candidates.take(maxEvictions)) {
      try {
        await prefs.remove(candidate.key);
        removed++;
      } catch (_) {}
    }
    return removed;
  }

  /// Removes a single cached namespace for [actor].
  static Future<void> remove(String namespace, {required String actor}) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.remove(storageKey(namespace, actor: actor));
    } catch (_) {}
  }

  /// Removes every cached namespace whose key begins with [namespacePrefix]
  /// for [actor] (or across all actors when [actor] is omitted).
  static Future<void> removePrefix(
    String namespacePrefix, {
    String? actor,
  }) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String prefix = '$keyPrefix$namespacePrefix';
      final String? actorSuffix = actor == null
          ? null
          : ':${_normalizeActor(actor)}';
      final List<String> targets = prefs
          .getKeys()
          .where(
            (String k) =>
                k.startsWith(prefix) &&
                (actorSuffix == null || k.endsWith(actorSuffix)),
          )
          .toList(growable: false);
      for (final String k in targets) {
        await prefs.remove(k);
      }
    } catch (_) {}
  }

  /// Purges all SWR cache entries, throttle markers, and recent-ID rings for
  /// [actor] (for example on sign-out or account switch).
  static Future<void> clearForActor(String actor) async {
    final String suffix = ':${_normalizeActor(actor)}';
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final List<String> targets = prefs
          .getKeys()
          .where(
            (String k) =>
                (k.startsWith(keyPrefix) ||
                    k.startsWith(throttlePrefix) ||
                    k.startsWith(recentIdsPrefix)) &&
                k.endsWith(suffix),
          )
          .toList(growable: false);
      for (final String k in targets) {
        await prefs.remove(k);
      }
    } catch (_) {}
  }

  /// Purges every cache entry managed by [StaleCacheStore].
  static Future<void> clearAll() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final List<String> targets = prefs
          .getKeys()
          .where(
            (String k) =>
                k.startsWith(keyPrefix) ||
                k.startsWith(throttlePrefix) ||
                k.startsWith(recentIdsPrefix),
          )
          .toList(growable: false);
      for (final String k in targets) {
        await prefs.remove(k);
      }
    } catch (_) {}
  }

  /// Returns `true` when [throttleKey] was marked within [window].
  ///
  /// When [respectFreshLaunch] is `true` (the default), any throttle stamped
  /// before [freshLaunchBoundary] expires automatically so fresh app/web opens
  /// always sync live settings/data once while warm Recents resumes stay cached.
  static Future<bool> isThrottleWindowActive(
    String throttleKey,
    Duration window, {
    String actor = 'global',
    DateTime? now,
    bool respectFreshLaunch = true,
  }) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? raw = prefs.getString(
        _throttleStorageKey(throttleKey, actor: actor),
      );
      if (raw == null || raw.isEmpty) return false;
      final DateTime? ts = DateTime.tryParse(raw)?.toUtc();
      if (ts == null) return false;
      if (respectFreshLaunch && isInvalidatedByFreshLaunch(ts)) {
        return false;
      }
      final Duration elapsed = (now ?? DateTime.now()).toUtc().difference(ts);
      return !elapsed.isNegative && elapsed < window;
    } catch (_) {
      return false;
    }
  }

  /// Records the current timestamp for [throttleKey] so subsequent cold starts
  /// skip redundant network side-effects until the window expires.
  static Future<void> markThrottleWindow(
    String throttleKey, {
    String actor = 'global',
    DateTime? now,
  }) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _throttleStorageKey(throttleKey, actor: actor),
        (now ?? DateTime.now()).toUtc().toIso8601String(),
      );
    } catch (_) {}
  }

  /// Reads a bounded, TTL-pruned set of recently processed IDs (for example
  /// post view impressions so reopening an installed app does not re-emit view
  /// RPCs for posts the user already viewed).
  static Future<Set<String>> readRecentIdSet(
    String namespace, {
    required String actor,
    Duration maxAge = const Duration(hours: 24),
    int maxEntries = 300,
    DateTime? now,
  }) async {
    final String key = _recentIdsStorageKey(namespace, actor: actor);
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return <String>{};
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) return <String>{};

      final int cutoffMs = (now ?? DateTime.now())
          .toUtc()
          .subtract(maxAge)
          .millisecondsSinceEpoch;
      final List<MapEntry<String, int>> fresh = <MapEntry<String, int>>[];
      for (final MapEntry<dynamic, dynamic> entry in decoded.entries) {
        final String id = entry.key.toString().trim();
        final int tsMs = (entry.value as num?)?.toInt() ?? 0;
        if (id.isNotEmpty && tsMs >= cutoffMs) {
          fresh.add(MapEntry<String, int>(id, tsMs));
        }
      }
      fresh.sort((a, b) => b.value.compareTo(a.value));
      return fresh.take(maxEntries).map((e) => e.key).toSet();
    } catch (_) {
      return <String>{};
    }
  }

  /// Persists [ids] into the bounded TTL-pruned recent-ID set for [namespace].
  static Future<void> addToRecentIdSet(
    String namespace,
    Iterable<String> ids, {
    required String actor,
    Duration maxAge = const Duration(hours: 24),
    int maxEntries = 300,
    DateTime? now,
  }) async {
    final List<String> cleanIds = ids
        .map((String id) => id.trim())
        .where((String id) => id.isNotEmpty)
        .toList(growable: false);
    if (cleanIds.isEmpty) return;

    final String key = _recentIdsStorageKey(namespace, actor: actor);
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final DateTime refNow = (now ?? DateTime.now()).toUtc();
      final int nowMs = refNow.millisecondsSinceEpoch;
      final int cutoffMs = refNow.subtract(maxAge).millisecondsSinceEpoch;

      final Map<String, int> entries = <String, int>{};
      final String? raw = prefs.getString(key);
      if (raw != null && raw.isNotEmpty) {
        final Object? decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final MapEntry<dynamic, dynamic> entry in decoded.entries) {
            final String id = entry.key.toString().trim();
            final int tsMs = (entry.value as num?)?.toInt() ?? 0;
            if (id.isNotEmpty && tsMs >= cutoffMs) {
              entries[id] = tsMs;
            }
          }
        }
      }
      for (final String id in cleanIds) {
        entries[id] = nowMs;
      }

      final List<MapEntry<String, int>> sorted = entries.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      final Map<String, int> trimmed = <String, int>{
        for (final MapEntry<String, int> entry in sorted.take(maxEntries))
          entry.key: entry.value,
      };
      await prefs.setString(key, jsonEncode(trimmed));
    } catch (_) {}
  }
}
