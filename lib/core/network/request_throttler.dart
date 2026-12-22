import 'dart:async';

/// Exception thrown when a client or server rate limit / throttle window is
/// currently active for an action.
class ThrottledRequestException implements Exception {
  const ThrottledRequestException({
    required this.retryAfter,
    required this.message,
    this.actionKey,
  });

  final Duration retryAfter;
  final String message;
  final String? actionKey;

  int get retryAfterSeconds =>
      retryAfter.inSeconds > 0 ? retryAfter.inSeconds : 1;

  @override
  String toString() => message;
}

/// Snapshot of whether a throttled action may run right now.
class ThrottleDecision {
  const ThrottleDecision._({
    required this.allowed,
    this.retryAfter = Duration.zero,
    this.inFlight = false,
  });

  const ThrottleDecision.allow() : this._(allowed: true);

  const ThrottleDecision.busy() : this._(allowed: false, inFlight: true);

  const ThrottleDecision.cooldown(Duration retryAfter)
    : this._(allowed: false, retryAfter: retryAfter);

  final bool allowed;
  final Duration retryAfter;
  final bool inFlight;

  int get retryAfterSeconds {
    if (retryAfter <= Duration.zero) return 0;
    final int secs = (retryAfter.inMilliseconds / 1000).ceil();
    return secs < 1 ? 1 : secs;
  }

  String formatMessage([String action = 'this request']) {
    if (inFlight) {
      return 'Already processing $action. Please wait…';
    }
    final int s = retryAfterSeconds;
    return 'Too many attempts. Please wait ${s}s before retrying $action.';
  }
}

/// Lightweight, zero-dependency client-side request throttler, single-flight
/// deduplicator, and server 429 cooldown tracker.
///
/// Designed for high-traffic resilience across Auth, Community, Discussions,
/// Writing Desk saves, and Market reads:
/// - Prevents double-submit / rapid button mashing via single-flight locks.
/// - Enforces bounded sliding-window rate limits per action key.
/// - Detects server-side HTTP 429 / Supabase rate-limit errors and activates an
///   explicit cooldown window so UIs can show a calm countdown instead of
///   hammering the backend.
class ActionThrottleGuard {
  ActionThrottleGuard({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static final ActionThrottleGuard shared = ActionThrottleGuard();

  final DateTime Function() _clock;
  final Set<String> _inFlight = <String>{};
  final Map<String, List<DateTime>> _history = <String, List<DateTime>>{};
  final Map<String, DateTime> _cooldownUntil = <String, DateTime>{};

  static const int _maxTrackedKeys = 256;

  bool isInFlight(String key) => _inFlight.contains(key);

  /// Remaining cooldown duration for [key], or [Duration.zero] if ready.
  Duration remainingCooldown(String key) {
    final DateTime? until = _cooldownUntil[key];
    if (until == null) return Duration.zero;
    final Duration diff = until.difference(_clock());
    if (diff <= Duration.zero) {
      _cooldownUntil.remove(key);
      return Duration.zero;
    }
    return diff;
  }

  /// Checks whether [key] can execute right now under [maxRequests] per
  /// [window] and [minInterval] between consecutive executions.
  ThrottleDecision check(
    String key, {
    int maxRequests = 6,
    Duration window = const Duration(seconds: 10),
    Duration minInterval = Duration.zero,
  }) {
    if (_inFlight.contains(key)) {
      return const ThrottleDecision.busy();
    }
    final Duration activeCooldown = remainingCooldown(key);
    if (activeCooldown > Duration.zero) {
      return ThrottleDecision.cooldown(activeCooldown);
    }

    final DateTime now = _clock();
    final List<DateTime>? timestamps = _history[key];
    if (timestamps != null && timestamps.isNotEmpty) {
      timestamps.removeWhere((DateTime t) => now.difference(t) >= window);
      if (minInterval > Duration.zero && timestamps.isNotEmpty) {
        final Duration sinceLast = now.difference(timestamps.last);
        if (sinceLast < minInterval) {
          return ThrottleDecision.cooldown(minInterval - sinceLast);
        }
      }
      if (maxRequests > 0 && timestamps.length >= maxRequests) {
        final Duration wait = window - now.difference(timestamps.first);
        if (wait > Duration.zero) {
          return ThrottleDecision.cooldown(wait);
        }
      }
    }
    return const ThrottleDecision.allow();
  }

  /// Records a server-side rate-limit response (e.g. HTTP 429 or Supabase
  /// `over_email_send_rate_limit`) so subsequent taps stay disabled until
  /// [retryAfter] elapses.
  void recordServerRateLimit(
    String key, {
    Duration retryAfter = const Duration(seconds: 30),
  }) {
    _evictIfNeeded();
    final DateTime until = _clock().add(retryAfter);
    final DateTime? existing = _cooldownUntil[key];
    if (existing == null || until.isAfter(existing)) {
      _cooldownUntil[key] = until;
    }
  }

  /// Runs [action] guarded by single-flight deduplication and sliding-window
  /// throttling. Throws [ThrottledRequestException] when blocked.
  Future<T> run<T>(
    String key,
    Future<T> Function() action, {
    int maxRequests = 6,
    Duration window = const Duration(seconds: 10),
    Duration minInterval = Duration.zero,
    String actionLabel = 'this action',
    Duration serverRateLimitCooldown = const Duration(seconds: 30),
  }) async {
    final ThrottleDecision decision = check(
      key,
      maxRequests: maxRequests,
      window: window,
      minInterval: minInterval,
    );
    if (!decision.allowed) {
      throw ThrottledRequestException(
        retryAfter: decision.retryAfter,
        message: decision.formatMessage(actionLabel),
        actionKey: key,
      );
    }

    _evictIfNeeded();
    _inFlight.add(key);
    final DateTime now = _clock();
    (_history[key] ??= <DateTime>[]).add(now);

    try {
      return await action();
    } catch (error) {
      final Duration? detected = detectRateLimitDuration(
        error,
        fallback: serverRateLimitCooldown,
      );
      if (detected != null) {
        recordServerRateLimit(key, retryAfter: detected);
        throw ThrottledRequestException(
          retryAfter: detected,
          message:
              'Too many requests. Please wait ${detected.inSeconds.clamp(1, 3600)}s and try again.',
          actionKey: key,
        );
      }
      rethrow;
    } finally {
      _inFlight.remove(key);
    }
  }

  /// Inspects an arbitrary exception or error message for HTTP 429 / Supabase
  /// / PostgREST rate-limit signals and extracts any advertised retry seconds.
  static Duration? detectRateLimitDuration(
    Object? error, {
    Duration fallback = const Duration(seconds: 30),
  }) {
    if (error == null) return null;
    if (error is ThrottledRequestException) return error.retryAfter;
    final String raw = error.toString().toLowerCase();
    final bool isRateLimit =
        raw.contains('429') ||
        raw.contains('too many requests') ||
        raw.contains('rate limit') ||
        raw.contains('rate_limit') ||
        raw.contains('over_email_send_rate_limit') ||
        raw.contains('over_request_rate_limit') ||
        raw.contains('over_sms_send_rate_limit') ||
        raw.contains('for security purposes, you can only request this after') ||
        raw.contains('throttl');
    if (!isRateLimit) return null;

    final Match? secMatch = RegExp(
      r'(?:after|in|wait|retry[_\s-]*after[:\s]*)\s*(\d{1,4})\s*(?:s|sec|second)',
      caseSensitive: false,
    ).firstMatch(raw);
    if (secMatch != null) {
      final int? parsed = int.tryParse(secMatch.group(1) ?? '');
      if (parsed != null && parsed > 0) {
        return Duration(seconds: parsed.clamp(1, 3600));
      }
    }
    return fallback;
  }

  static bool isRateLimitError(Object? error) =>
      detectRateLimitDuration(error) != null;

  void clearKey(String key) {
    _inFlight.remove(key);
    _history.remove(key);
    _cooldownUntil.remove(key);
  }

  void reset() {
    _inFlight.clear();
    _history.clear();
    _cooldownUntil.clear();
  }

  void _evictIfNeeded() {
    if (_history.length <= _maxTrackedKeys &&
        _cooldownUntil.length <= _maxTrackedKeys) {
      return;
    }
    final DateTime now = _clock();
    _cooldownUntil.removeWhere((_, DateTime until) => !until.isAfter(now));
    if (_history.length > _maxTrackedKeys) {
      final int toRemove = _history.length - (_maxTrackedKeys ~/ 2);
      final List<String> keys = _history.keys.take(toRemove).toList();
      for (final String k in keys) {
        if (!_inFlight.contains(k)) {
          _history.remove(k);
        }
      }
    }
  }
}

/// Lightweight leading+trailing frame/scroll throttler so high-frequency scroll
/// or resize events never call expensive layout lookups every pixel.
class TrailingThrottle {
  TrailingThrottle(this.interval);

  final Duration interval;
  DateTime? _lastRun;
  Timer? _trailing;
  void Function()? _pending;

  void call(void Function() callback) {
    final DateTime now = DateTime.now();
    if (_lastRun == null || now.difference(_lastRun!) >= interval) {
      _lastRun = now;
      _trailing?.cancel();
      _trailing = null;
      _pending = null;
      callback();
      return;
    }
    _pending = callback;
    if (_trailing == null || !_trailing!.isActive) {
      final Duration remaining = interval - now.difference(_lastRun!);
      _trailing = Timer(remaining, () {
        _lastRun = DateTime.now();
        final void Function()? fn = _pending;
        _pending = null;
        fn?.call();
      });
    }
  }

  void dispose() {
    _trailing?.cancel();
    _trailing = null;
    _pending = null;
  }
}
