import 'package:flutter/foundation.dart';

import '../app-ui/models/app_models.dart';

/// Feature-agnostic runtime registry that lets Markdown previews and linking
/// surfaces hydrate live Community Topic Discussion cards (status, consensus,
/// trade setup R:R, poll stats, upvotes, and replies) without creating a
/// `core/` -> `features/community/` dependency cycle.
class AppDiscussionEmbedRegistry {
  AppDiscussionEmbedRegistry._();

  static final ChangeNotifier _notifier = _RegistryNotifier();

  static AppDiscussionLinkSummary? Function(String id)? _lookup;
  static Future<AppDiscussionLinkSummary?> Function(String id)? _fetch;

  /// Fires whenever the backing discussions cache updates (status changed,
  /// new reply/upvote, consensus vote, or initial load completed).
  static Listenable get listenable => _notifier;

  /// Registers the active discussions data source (wired by
  /// `AppLinkGraphService`).
  static void register({
    required AppDiscussionLinkSummary? Function(String id) lookup,
    required Future<AppDiscussionLinkSummary?> Function(String id) fetch,
  }) {
    _lookup = lookup;
    _fetch = fetch;
    notifyChanged();
  }

  /// Clears callbacks (e.g. in tests).
  static void clear() {
    _lookup = null;
    _fetch = null;
    notifyChanged();
  }

  /// Signals mounted preview cards to re-read live discussion metadata.
  static void notifyChanged() {
    (_notifier as _RegistryNotifier).bump();
  }

  /// Synchronous cached lookup for zero-jank rendering.
  static AppDiscussionLinkSummary? lookup(String id) {
    final String clean = id.trim();
    if (clean.isEmpty) return null;
    return _lookup?.call(clean);
  }

  /// Deduplicated, bounded fetch for discussions not yet in memory.
  static Future<AppDiscussionLinkSummary?> fetch(String id) async {
    final String clean = id.trim();
    if (clean.isEmpty) return null;
    final AppDiscussionLinkSummary? cached = lookup(clean);
    if (cached != null) return cached;
    final fn = _fetch;
    if (fn == null) return null;
    final AppDiscussionLinkSummary? fetched = await fn(clean);
    if (fetched != null) {
      notifyChanged();
    }
    return fetched;
  }
}

class _RegistryNotifier extends ChangeNotifier {
  void bump() => notifyListeners();
}
