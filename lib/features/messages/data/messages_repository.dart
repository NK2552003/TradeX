import 'package:alphajournal/core/cache/stale_cache_store.dart';
import 'package:alphajournal/core/security/message_cipher.dart';
import 'package:alphajournal/core/security/private_message_service.dart';
import 'private_chat_payload.dart';
import 'package:alphajournal/core/config/customer_data_policy.dart';
import 'package:alphajournal/core/utils/app_visibility.dart';
import 'package:alphajournal/core/utils/attachment_compression_service.dart';
import 'package:alphajournal/core/data/demo_data_source.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/config/supabase_storage_egress.dart';
import 'package:alphajournal/features/auth/data/services/supabase_auth_backend_service.dart';
import 'package:alphajournal/features/linking/entity_ticker_links_repository.dart';
import 'package:alphajournal/features/linking/link_graph_service.dart';
import 'package:alphajournal/features/messages/data/messages_seed_data.dart';
import 'package:alphajournal/features/messages/models/messages_models.dart';
import 'package:alphajournal/features/settings/data/repositories/privacy_repository.dart';

/// Reactive store for the Messages feature.
///
/// A plain [ChangeNotifier] — views `addListener`/`removeListener` and rebuild.
/// State is initialized with seed fallback when offline, or live Supabase tables
/// and Realtime channels when connected.
class MessagesRepository extends ChangeNotifier {
  MessagesRepository({bool autoConnect = true}) : _accessEnabled = autoConnect {
    _threads = [];
    _requests = [];
    _messages = {};
    if (CustomerDataPolicy.allowDemo) {
      _threads = MessagesSeed.threads();
      _requests = MessagesSeed.requests();
      _messages = MessagesSeed.messagesByThread();
    }
    if (_canUseSupabase) _startSupabaseAccess();
    _unlockListener = _onEncryptionUnlockChanged;
    PrivateMessageService.instance.unlockRevision.addListener(_unlockListener!);
    _privacyListener = _onPrivacySettingsChanged;
    PrivacyRepositoryImpl.instance.settingsNotifier.addListener(
      _privacyListener!,
    );
    _visibilityListener = _onVisibilityChanged;
    AppVisibility.instance.addListener(_visibilityListener!);
  }

  bool _disposed = false;
  ValueChanged<bool>? _visibilityListener;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  static const Duration _resumeSyncCooldown = Duration(seconds: 45);

  void _onVisibilityChanged(bool isVisible) {
    if (_disposed || !isVisible) return;
    if (!_canUseSupabase || _resolveUserId().isEmpty) return;
    _realtimeRetryAttempt = 0;
    _realtimeRetryTimer?.cancel();
    _realtimeRetryTimer = null;
    final bool neededReconnect =
        !_isRealtimeSubscribed || _realtimeChannel == null;
    if (neededReconnect) {
      _subscribeRealtime();
    }
    if (_activeThreadId != null && _activeThreadChannelId != _activeThreadId) {
      _subscribeActiveThreadChannel(_activeThreadId);
    }
    final DateTime? lastSync = _lastSyncedAt;
    final bool isStale =
        lastSync == null ||
        DateTime.now().toUtc().difference(lastSync) >= _resumeSyncCooldown;
    if (neededReconnect || isStale) {
      unawaited(syncIncremental());
    }
  }

  bool _accessEnabled;

  bool get accessEnabled => _accessEnabled;
  bool get _canUseSupabase => _accessEnabled && SupabaseConfig.isConfigured;

  void _requireAccess() {
    if (!_accessEnabled) {
      throw StateError('Messages require an AlphaJournal Basic or Pro plan.');
    }
  }

  /// Enables network-backed messaging only after the active subscription has
  /// been verified. Disabling access immediately tears down Realtime and clears
  /// paid conversation data from memory.
  void setAccessEnabled(bool enabled) {
    if (_accessEnabled == enabled) return;
    _accessEnabled = enabled;
    if (enabled) {
      if (_canUseSupabase) _startSupabaseAccess();
      notifyListeners();
      return;
    }
    unawaited(_authSubscription?.cancel());
    _authSubscription = null;
    final actor = _resolveUserId();
    if (actor.isNotEmpty) {
      unawaited(StaleCacheStore.remove(_cacheNamespace, actor: actor));
    } else {
      unawaited(StaleCacheStore.removePrefix(_cacheNamespace));
    }
    _resetOnAccountSwitch();
  }

  void _startSupabaseAccess() {
    if (!_canUseSupabase) return;
    unawaited(_initSupabase());
    if (_authSubscription != null) return;
    var account = _resolveUserId();
    _authSubscription = SupabaseConfig.client!.auth.onAuthStateChange.listen((
      event,
    ) {
      if (!_accessEnabled) return;
      final next = event.session?.user.id ?? '';
      if (next == account) return;
      account = next;
      _resetOnAccountSwitch();
      if (next.isNotEmpty) unawaited(_initSupabase());
    });
  }

  void _resetOnAccountSwitch() {
    _fetchGeneration++;
    _threads.clear();
    _requests.clear();
    _messages.clear();
    _lockedRawPayloads.clear();
    _encryptedMessageCache.clear();
    _lastUploadedPathByUrl.clear();
    _decryptedAttachmentDataByKey.clear();
    _pinnedMessages.clear();
    _typing.clear();
    _activeThreadId = null;
    _lastSyncedAt = null;
    _hydratedFromCache = false;
    _persistCacheScheduled = false;
    for (final timer in _pending) {
      timer.cancel();
    }
    _pending.clear();
    _realtimeRetryTimer?.cancel();
    _realtimeRetryTimer = null;
    _realtimeRetryAttempt = 0;
    _isRealtimeSubscribed = false;
    _tearDownRealtimeChannels();
    notifyListeners();
  }

  static bool _isEncryptedPlaceholder(String text) {
    final trimmed = text.trim();
    return trimmed.isEmpty ||
        trimmed == 'Encrypted message' ||
        trimmed == 'Encrypted conversation' ||
        trimmed == 'Encrypted message — unlock history to view.' ||
        trimmed == 'Encrypted message unavailable on this device.' ||
        trimmed.startsWith(MessageCipher.prefix);
  }

  void _onEncryptionUnlockChanged() {
    if (PrivateMessageService.instance.isLocallyUnlockedFast) {
      unawaited(redecryptLockedMessages());
    }
  }

  Future<ChatMessage> _decryptMessage(
    ChatMessage message,
    String sender, {
    String? contextOverride,
  }) async {
    if (!message.body.startsWith(MessageCipher.prefix)) {
      _lockedRawPayloads.remove(message.id);
      return message;
    }
    final String context =
        contextOverride ?? 'chat/${message.threadId}/${message.id}';
    // Retain only the authenticated ciphertext envelope for cold-restart
    // cache hydration; decrypted plaintext is never written to SharedPreferences.
    _encryptedMessageCache[message.id] = (
      rawBody: message.body,
      senderId: sender,
      context: context,
    );
    if (decryptOverride == null &&
        !PrivateMessageService.instance.isLocallyUnlockedFast) {
      _lockedRawPayloads[message.id] = (
        rawBody: message.body,
        senderId: sender,
        context: context,
      );
      return message.copyWith(
        body: 'Encrypted message — unlock history to view.',
      );
    }
    try {
      final plain = decryptOverride != null
          ? await decryptOverride!(message.body, context, sender)
          : await PrivateMessageService.instance.decrypt(
              message.body,
              context,
              sender,
            );
      _lockedRawPayloads.remove(message.id);
      final payload = decodePrivateChat(plain);
      var attachment = payload.attachment;
      if (attachment?.storagePath != null) {
        final url = await _createAttachmentSignedUrl(attachment!.storagePath!);
        attachment = attachment.copyWith(url: url, thumbnailUrl: url);
      }
      return message.copyWith(
        body: payload.body,
        attachment: attachment,
        sharedRef: payload.ref,
      );
    } catch (e) {
      // Keep the raw ciphertext queued so post-unlock or key-recovery passes
      // can always retry decryption instead of leaving texts permanently stuck.
      _lockedRawPayloads[message.id] = (
        rawBody: message.body,
        senderId: sender,
        context: context,
      );
      if (_loggedDecryptFailures.add(message.id)) {
        debugPrint(
          '[MessagesRepository] decrypt deferred for ${message.id}: $e',
        );
      }
      final isUnlockedNow =
          decryptOverride != null ||
          PrivateMessageService.instance.isLocallyUnlockedFast;
      return message.copyWith(
        body: isUnlockedNow
            ? 'Encrypted message unavailable on this device.'
            : 'Encrypted message — unlock history to view.',
      );
    }
  }

  /// Global singleton instance so messages can be opened or sent from any feature.
  /// Fail-closed in live Supabase builds until server-verified entitlement calls
  /// [setAccessEnabled(true)].
  static final MessagesRepository instance = MessagesRepository(
    autoConnect: CustomerDataPolicy.allowDemo,
  );

  static const String chatAttachmentsBucket = 'chat-attachments';
  static const int signedUrlTtlSeconds = 300;
  static const String _cacheNamespace = 'messages_threads_v1';
  static const Duration _cacheMaxStaleAge = Duration(days: 7);

  late List<MessageThread> _threads;
  late List<MessageThread> _requests;
  late Map<String, List<ChatMessage>> _messages;
  final Set<String> _typing = <String>{};
  final List<Timer> _pending = <Timer>[];
  final Map<String, String> _pinnedMessages = <String, String>{};
  final Set<String> _loggedDecryptFailures = <String>{};
  final Map<String, Future<void>> _pendingThreadCreations =
      <String, Future<void>>{};
  final Map<String, String> _lastUploadedPathByUrl = <String, String>{};
  final Map<String, String> _decryptedAttachmentDataByKey = <String, String>{};
  final Map<String, ({String rawBody, String senderId, String context})>
  _lockedRawPayloads =
      <String, ({String rawBody, String senderId, String context})>{};
  final Map<String, ({String rawBody, String senderId, String context})>
  _encryptedMessageCache =
      <String, ({String rawBody, String senderId, String context})>{};
  int _fetchGeneration = 0;
  bool _redecrypting = false;
  bool _redecryptPending = false;
  String? _activeThreadId;
  String? get activeThreadId => _activeThreadId;
  RealtimeChannel? _realtimeChannel;
  RealtimeChannel? _activeThreadChannel;
  String? _activeThreadChannelId;
  bool _isRealtimeSubscribed = false;
  bool _hydratedFromCache = false;
  bool _syncingIncremental = false;
  DateTime? _lastSyncedAt;
  bool _persistCacheScheduled = false;
  Timer? _realtimeRetryTimer;
  int _realtimeRetryAttempt = 0;
  StreamSubscription<AuthState>? _authSubscription;
  VoidCallback? _unlockListener;
  VoidCallback? _privacyListener;

  bool get hydratedFromCache => _hydratedFromCache;
  DateTime? get lastSyncedAt => _lastSyncedAt;

  void _onPrivacySettingsChanged() {
    notifyListeners();
  }

  Future<String> Function(String ciphertext, String context, String sender)?
  decryptOverride;

  /// Optional overrides for unit testing private chat storage without live Supabase.
  Future<void> Function({
    required String bucket,
    required String path,
    required Uint8List bytes,
    required String contentType,
    required bool upsert,
  })?
  storageUploadOverride;

  Future<String> Function({
    required String bucket,
    required String path,
    required int expiresInSeconds,
  })?
  storageSignUrlOverride;

  Future<void> Function({required String bucket, required List<String> paths})?
  storageRemoveOverride;

  Future<void> Function({
    required ChatMessage message,
    required String uploaderId,
    required String? storagePath,
  })?
  messagePersistOverride;

  static bool _isUuid(String id) {
    final uuidRegex = RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    );
    return uuidRegex.hasMatch(id);
  }

  /// Validates that [path] follows the canonical `<thread_id>/<uploader_id>/<filename>`
  /// structure in `chat-attachments`, contains no traversal segments, and matches
  /// the expected [expectedThreadId] and [expectedUploaderId] when supplied.
  static bool isValidChatStoragePath(
    String path, {
    String? expectedThreadId,
    String? expectedUploaderId,
  }) {
    final clean = path.trim();
    if (clean.isEmpty || clean.contains('..') || clean.startsWith('/')) {
      return false;
    }
    final parts = clean.split('/');
    if (parts.length != 3) return false;
    final threadSegment = parts[0].trim();
    final uploaderSegment = parts[1].trim();
    final filenameSegment = parts[2].trim();
    if (threadSegment.isEmpty ||
        uploaderSegment.isEmpty ||
        filenameSegment.isEmpty) {
      return false;
    }
    if (expectedThreadId != null &&
        expectedThreadId.isNotEmpty &&
        threadSegment != expectedThreadId) {
      return false;
    }
    if (expectedUploaderId != null &&
        expectedUploaderId.isNotEmpty &&
        uploaderSegment != expectedUploaderId) {
      return false;
    }
    return true;
  }

  /// Normalizes canonical `<thread_id>/<uploader_id>/<file>` paths as well as both
  /// legacy chat path layouts:
  /// 1. `<user_id>/chat/<thread_id>/<file>` -> `<thread_id>/<user_id>/<file>`
  /// 2. `chat/<thread_id>/<file>` -> `<thread_id>/<fallbackUploaderId>/<file>`
  static String? normalizeLegacyChatStoragePath(
    String? rawUrlOrPath, {
    String? fallbackThreadId,
    String? fallbackUploaderId,
  }) {
    if (rawUrlOrPath == null) return null;
    var candidate = rawUrlOrPath.trim();
    if (candidate.isEmpty || candidate.startsWith('data:')) return null;

    if (candidate.startsWith('http://') || candidate.startsWith('https://')) {
      final uri = Uri.tryParse(candidate);
      if (uri == null) return null;
      final fullPath = Uri.decodeComponent(uri.path);
      const bucketMarkers = <String>[
        '/chat-attachments/',
        '/community-attachments/',
      ];
      String? extracted;
      for (final marker in bucketMarkers) {
        final idx = fullPath.indexOf(marker);
        if (idx != -1) {
          extracted = fullPath.substring(idx + marker.length);
          break;
        }
      }
      if (extracted == null || extracted.isEmpty) return null;
      candidate = extracted;
    }

    if (candidate.contains('?')) {
      candidate = candidate.split('?').first;
    }
    while (candidate.startsWith('/')) {
      candidate = candidate.substring(1);
    }
    if (candidate.isEmpty || candidate.contains('..')) return null;

    final parts = candidate.split('/');
    // Legacy layout 1: <user_id>/chat/<thread_id>/<file>
    if (parts.length == 4 && parts[1] == 'chat') {
      final userId = parts[0].trim();
      final threadId = parts[2].trim();
      final file = parts[3].trim();
      if (userId.isNotEmpty && threadId.isNotEmpty && file.isNotEmpty) {
        return '$threadId/$userId/$file';
      }
      return null;
    }
    // Legacy layout 2: chat/<thread_id>/<file>
    if (parts.length == 3 && parts[0] == 'chat') {
      final threadId = parts[1].trim();
      final file = parts[2].trim();
      final uploaderId = (fallbackUploaderId ?? '').trim();
      if (threadId.isNotEmpty && uploaderId.isNotEmpty && file.isNotEmpty) {
        return '$threadId/$uploaderId/$file';
      }
      return null;
    }
    // Canonical layout: <thread_id>/<uploader_id>/<file>
    if (parts.length == 3 && parts[0] != 'chat' && parts[1] != 'chat') {
      final threadId = parts[0].trim();
      final uploaderId = parts[1].trim();
      final file = parts[2].trim();
      if (threadId.isNotEmpty && uploaderId.isNotEmpty && file.isNotEmpty) {
        if (fallbackThreadId != null &&
            fallbackThreadId.isNotEmpty &&
            threadId != fallbackThreadId) {
          return null;
        }
        return '$threadId/$uploaderId/$file';
      }
    }
    return null;
  }

  String _resolveUserId() {
    if (!_accessEnabled) return '';
    if (_canUseSupabase) {
      final uid = SupabaseConfig.client?.auth.currentUser?.id;
      if (uid != null && uid.isNotEmpty) return uid;
    }
    final stored = SupabaseAuthBackendService.instance.currentUserProfile?.id;
    if (stored != null && stored.isNotEmpty) return stored;
    return '';
  }

  Future<void> _initSupabase() async {
    if (!_accessEnabled) return;
    if (!PrivateMessageService.instance.isLocallyUnlockedFast) {
      try {
        await PrivateMessageService.instance.checkStatus();
      } catch (_) {}
    }
    final bool hydrated = await hydrateFromPersistentCache();
    _subscribeRealtime();
    final bool hasCachedMessages = _messages.values.any((list) => list.isNotEmpty);
    final bool invalidatedByFreshLaunch =
        StaleCacheStore.isInvalidatedByFreshLaunch(_lastSyncedAt);
    if (!invalidatedByFreshLaunch &&
        hydrated &&
        (_threads.isNotEmpty || _requests.isNotEmpty) &&
        hasCachedMessages &&
        _lockedRawPayloads.isEmpty) {
      await syncIncremental();
    } else {
      await fetchFromSupabase();
    }
  }

  static const int _maxCacheDataUriChars = 2048;
  static const int _maxCachedCipherBodyChars = 16 * 1024;
  static const int _maxCachePayloadBytes = 520 * 1024;

  static String? _cacheableAvatarUrl(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (trimmed.startsWith('data:') &&
        trimmed.length > _maxCacheDataUriChars) {
      return null;
    }
    return trimmed;
  }

  static Map<String, dynamic> _encodeTraderForCache(AppTrader t) {
    final safeAvatar = _cacheableAvatarUrl(t.avatarUrl);
    return <String, dynamic>{
      'id': t.id,
      'handle': t.handle,
      'display_name': t.displayName,
      'avatar_url': ?safeAvatar,
      'tier': t.tier.name,
      'verified': t.verified,
    };
  }

  static AppTrader _decodeTraderFromCache(Object? raw) {
    final map = raw is Map
        ? Map<String, dynamic>.from(raw)
        : const <String, dynamic>{};
    return AppTrader(
      id: map['id']?.toString() ?? '',
      handle: map['handle']?.toString() ?? 'trader',
      displayName: map['display_name']?.toString() ?? 'Trader',
      avatarUrl: map['avatar_url']?.toString(),
      tier: AppTokens.parseTier(map['tier']?.toString() ?? 'free'),
      verified: map['verified'] == true,
    );
  }

  /// Hydrates thread metadata and E2EE ciphertext envelopes from disk cache
  /// (never plaintext) and decrypts them locally via [PrivateMessageService].
  Future<bool> hydrateFromPersistentCache({String? actorOverride}) async {
    if (!_accessEnabled) return false;
    final currentUserId = actorOverride ?? _resolveUserId();
    if (currentUserId.isEmpty) return false;
    try {
      final envelope = await StaleCacheStore.read<Map<String, dynamic>>(
        _cacheNamespace,
        actor: currentUserId,
        decode: (raw) => raw is Map
            ? Map<String, dynamic>.from(raw)
            : const <String, dynamic>{},
        maxAge: _cacheMaxStaleAge,
      );
      if (envelope == null || !_accessEnabled) return false;
      final data = envelope.data;
      final rawThreads = data['threads'] as List<dynamic>? ?? const <dynamic>[];
      final rawMessages =
          data['messages'] as Map<dynamic, dynamic>? ??
          const <dynamic, dynamic>{};
      if (rawThreads.isEmpty) return false;

      final List<MessageThread> loadedThreads = <MessageThread>[];
      final List<MessageThread> loadedRequests = <MessageThread>[];
      final Map<String, List<ChatMessage>> loadedMessages =
          <String, List<ChatMessage>>{};

      // Preload all unique sender public keys in a single batch query before decrypting.
      final cacheSenders = <String>{};
      for (final rawList in rawMessages.values) {
        if (rawList is! List) continue;
        for (final mRaw in rawList) {
          if (mRaw is! Map) continue;
          final body = mRaw['cipher_body']?.toString() ?? '';
          final sid = mRaw['sender_id']?.toString() ?? '';
          if (body.startsWith(MessageCipher.prefix) && sid.isNotEmpty) {
            cacheSenders.add(sid);
          }
        }
      }
      if (cacheSenders.isNotEmpty &&
          PrivateMessageService.instance.isLocallyUnlockedFast) {
        await PrivateMessageService.instance.preloadPeerKeys(cacheSenders);
      }

      for (final item in rawThreads) {
        if (item is! Map) continue;
        final tmap = Map<String, dynamic>.from(item);
        final tid = tmap['id']?.toString() ?? '';
        if (tid.isEmpty) continue;
        final peer = _decodeTraderFromCache(tmap['peer']);
        final participants =
            (tmap['participants'] as List<dynamic>? ?? const <dynamic>[])
                .map(_decodeTraderFromCache)
                .toList();

        final threadMsgs = <ChatMessage>[];
        final encodedMsgs =
            rawMessages[tid] as List<dynamic>? ?? const <dynamic>[];
        for (final mRaw in encodedMsgs) {
          if (mRaw is! Map) continue;
          final mmap = Map<String, dynamic>.from(mRaw);
          final cipherBody = mmap['cipher_body']?.toString() ?? '';
          if (!cipherBody.startsWith(MessageCipher.prefix)) continue;
          final senderId = mmap['sender_id']?.toString() ?? '';
          final msgId = mmap['id']?.toString() ?? '';
          if (msgId.isEmpty) continue;
          final statusStr = mmap['status']?.toString() ?? 'sent';
          final decrypted = await _decryptMessage(
            ChatMessage(
              id: msgId,
              threadId: tid,
              body: cipherBody,
              fromMe: senderId == currentUserId,
              sentAt:
                  DateTime.tryParse(mmap['sent_at']?.toString() ?? '') ??
                  DateTime.now(),
              status: MessageStatus.values.firstWhere(
                (s) => s.name == statusStr,
                orElse: () => MessageStatus.sent,
              ),
              replyToId: mmap['reply_to_id']?.toString(),
              systemNotice: mmap['system_notice'] == true,
            ),
            senderId,
          );
          threadMsgs.add(decrypted);
        }
        threadMsgs.sort((a, b) => a.sentAt.compareTo(b.sentAt));

        final lastAt =
            DateTime.tryParse(tmap['last_message_at']?.toString() ?? '') ??
            (threadMsgs.isNotEmpty ? threadMsgs.last.sentAt : DateTime.now());
        final String preview =
            threadMsgs.isNotEmpty &&
                !_lockedRawPayloads.containsKey(threadMsgs.last.id)
            ? _previewFor(threadMsgs.last)
            : 'Encrypted conversation';

        final thread = MessageThread(
          id: tid,
          peer: peer,
          participants: participants,
          isGroup: tmap['is_group'] == true,
          groupTitle: tmap['group_title']?.toString(),
          lastMessagePreview: preview,
          lastMessageAt: lastAt,
          lastFromMe: threadMsgs.isNotEmpty
              ? threadMsgs.last.fromMe
              : tmap['last_from_me'] == true,
          lastStatus: threadMsgs.isNotEmpty
              ? threadMsgs.last.status
              : MessageStatus.sent,
          unread: (tmap['unread'] as num?)?.toInt() ?? 0,
          pinned: tmap['pinned'] == true,
          archived: tmap['archived'] == true,
          isRequest: tmap['is_request'] == true,
        );
        if (thread.isRequest) {
          loadedRequests.add(thread);
        } else {
          loadedThreads.add(thread);
        }
        loadedMessages[tid] = threadMsgs;
      }

      if ((actorOverride ?? _resolveUserId()) != currentUserId ||
          !_accessEnabled) {
        return false;
      }
      _threads = loadedThreads;
      _requests = loadedRequests;
      _messages = loadedMessages;
      _lastSyncedAt = envelope.watermark ?? envelope.cachedAt;
      _hydratedFromCache = true;
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('[MessagesRepository] hydrateFromPersistentCache error: $e');
      return false;
    }
  }

  void _schedulePersistCache() {
    if (!_accessEnabled || _persistCacheScheduled) return;
    _persistCacheScheduled = true;
    scheduleMicrotask(() {
      _persistCacheScheduled = false;
      if (_accessEnabled) {
        unawaited(persistCacheNow());
      }
    });
  }

  @visibleForTesting
  void seedThreadsForTesting(List<MessageThread> threads) {
    _threads = List<MessageThread>.from(threads);
    notifyListeners();
  }

  /// Persists ONLY thread metadata and bounded authenticated E2EE ciphertext
  /// envelopes (fitting safely within [StaleCacheStore.maxEntryBytes]).
  /// Decrypted message bodies and plaintext previews are never written to disk.
  Future<bool> persistCacheNow({String? actorOverride}) async {
    if (!_accessEnabled) return false;
    final actor = actorOverride ?? _resolveUserId();
    if (actor.isEmpty) return false;
    final allThreads = <MessageThread>[..._threads, ..._requests]
        .take(40)
        .toList(growable: false);
    if (allThreads.isEmpty) return false;

    DateTime? watermark;
    final encodedThreads = <Map<String, dynamic>>[];

    for (final t in allThreads) {
      final utc = t.lastMessageAt.toUtc();
      if (watermark == null || utc.isAfter(watermark)) watermark = utc;
      encodedThreads.add(<String, dynamic>{
        'id': t.id,
        'peer': _encodeTraderForCache(t.peer),
        'participants': t.participants
            .take(8)
            .map(_encodeTraderForCache)
            .toList(growable: false),
        'is_group': t.isGroup,
        if (t.groupTitle != null) 'group_title': t.groupTitle,
        'last_message_at': t.lastMessageAt.toUtc().toIso8601String(),
        'last_from_me': t.lastFromMe,
        'unread': t.unread,
        'pinned': t.pinned,
        'archived': t.archived,
        'is_request': t.isRequest,
      });
    }

    Map<String, List<Map<String, dynamic>>> buildBoundedMessages(
      int perThreadLimit,
      int maxCipherChars,
    ) {
      final encodedMessages = <String, List<Map<String, dynamic>>>{};
      if (perThreadLimit <= 0) return encodedMessages;
      for (final t in allThreads) {
        final msgs = _messages[t.id] ?? const <ChatMessage>[];
        final recentEncrypted = <Map<String, dynamic>>[];
        final start = msgs.length > perThreadLimit
            ? msgs.length - perThreadLimit
            : 0;
        for (var i = start; i < msgs.length; i++) {
          final m = msgs[i];
          final cipher = _encryptedMessageCache[m.id];
          if (cipher == null ||
              !cipher.rawBody.startsWith(MessageCipher.prefix) ||
              cipher.rawBody.length > maxCipherChars) {
            continue;
          }
          final mUtc = m.sentAt.toUtc();
          final currentWatermark = watermark;
          if (currentWatermark == null || mUtc.isAfter(currentWatermark)) {
            watermark = mUtc;
          }
          recentEncrypted.add(<String, dynamic>{
            'id': m.id,
            'sender_id': cipher.senderId,
            'cipher_body': cipher.rawBody,
            'sent_at': m.sentAt.toUtc().toIso8601String(),
            'status': m.status.name,
            if (m.replyToId != null) 'reply_to_id': m.replyToId,
            'system_notice': m.systemNotice,
          });
        }
        if (recentEncrypted.isNotEmpty) {
          encodedMessages[t.id] = recentEncrypted;
        }
      }
      return encodedMessages;
    }

    // Progressively shrink cached message envelopes until the serialized JSON
    // payload fits comfortably under StaleCacheStore's 640 KB entry ceiling.
    Map<String, dynamic> payload = <String, dynamic>{
      'threads': encodedThreads,
      'messages': const <String, List<Map<String, dynamic>>>{},
    };
    for (final tier in const <({int limit, int maxChars})>[
      (limit: 12, maxChars: _maxCachedCipherBodyChars),
      (limit: 6, maxChars: 8 * 1024),
      (limit: 2, maxChars: 4 * 1024),
      (limit: 0, maxChars: 0),
    ]) {
      final candidate = <String, dynamic>{
        'threads': encodedThreads,
        'messages': buildBoundedMessages(tier.limit, tier.maxChars),
      };
      final int encodedBytes = utf8.encode(jsonEncode(candidate)).length;
      if (encodedBytes <= _maxCachePayloadBytes) {
        payload = candidate;
        break;
      }
    }

    return StaleCacheStore.write(
      _cacheNamespace,
      actor: actor,
      data: payload,
      watermark: watermark ?? _lastSyncedAt,
    );
  }

  /// Delta-fetches only threads updated and messages created after the local
  /// watermark instead of re-downloading all 40 threads × 30 messages.
  Future<void> syncIncremental() async {
    if (!_canUseSupabase || _syncingIncremental) return;
    final client = SupabaseConfig.client;
    if (client == null) return;
    final currentUserId = _resolveUserId();
    if (currentUserId.isEmpty) return;

    if (_threads.isEmpty && _requests.isEmpty) {
      await fetchFromSupabase();
      return;
    }

    _syncingIncremental = true;
    try {
      DateTime? latestAt = _lastSyncedAt;
      for (final t in [..._threads, ..._requests]) {
        final utc = t.lastMessageAt.toUtc();
        if (latestAt == null || utc.isAfter(latestAt)) latestAt = utc;
      }
      for (final list in _messages.values) {
        for (final m in list) {
          final utc = m.sentAt.toUtc();
          if (latestAt == null || utc.isAfter(latestAt)) latestAt = utc;
        }
      }
      if (latestAt == null) {
        await fetchFromSupabase();
        return;
      }
      final sinceIso = latestAt
          .subtract(const Duration(seconds: 10))
          .toUtc()
          .toIso8601String();

      final updatedThreadsRes = await client
          .from('chat_threads')
          .select('''
            id,
            type,
            title,
            created_by,
            is_pinned,
            is_archived,
            is_request,
            last_message_preview,
            last_message_at,
            created_at,
            chat_participants(
              user_id,
              role,
              last_read_at,
              profiles(id, handle, display_name, avatar_url, subscription_tier, verified)
            )
          ''')
          .gt('last_message_at', sinceIso)
          .order('last_message_at', ascending: false)
          .limit(20);

      final updatedThreadRows = (updatedThreadsRes as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .toList();

      final knownThreadIds = <String>{
        ..._threads.map((t) => t.id),
        ..._requests.map((t) => t.id),
        ...updatedThreadRows
            .map((r) => r['id']?.toString() ?? '')
            .where((id) => id.isNotEmpty),
      }.where(_isUuid).toList();

      bool changed = false;

      for (final tmap in updatedThreadRows) {
        final tid = tmap['id']?.toString() ?? '';
        if (tid.isEmpty) continue;
        final existing = threadById(tid);
        if (existing == null) {
          final parsed = _parseThreadMetadataRow(tmap, currentUserId);
          if (parsed.isRequest) {
            _requests.insert(0, parsed);
          } else {
            _threads.insert(0, parsed);
          }
          _messages.putIfAbsent(tid, () => <ChatMessage>[]);
          changed = true;
        }
      }

      DateTime? maxServerCreatedAt;
      if (knownThreadIds.isNotEmpty) {
        String cursorIso = sinceIso;
        const int pageSize = 60;
        const int maxPages = 10;
        for (int page = 0; page < maxPages; page++) {
          final deltaMsgRows = await client
              .from('chat_messages')
              .select(
                'id, thread_id, sender_id, body, reply_to_id, system_notice, status, created_at',
              )
              .inFilter('thread_id', knownThreadIds)
              .gt('created_at', cursorIso)
              .order('created_at', ascending: true)
              .limit(pageSize);

          final rows = (deltaMsgRows as List<dynamic>)
              .whereType<Map>()
              .map((r) => Map<String, dynamic>.from(r))
              .toList();
          if (rows.isEmpty) break;

          String? pageLastIso;
          for (final map in rows) {
            final createdRaw = map['created_at']?.toString();
            final parsedAt = createdRaw != null
                ? DateTime.tryParse(createdRaw)?.toUtc()
                : null;
            if (parsedAt != null &&
                (maxServerCreatedAt == null ||
                    parsedAt.isAfter(maxServerCreatedAt))) {
              maxServerCreatedAt = parsedAt;
              pageLastIso = createdRaw;
            }
            final tid = map['thread_id']?.toString() ?? '';
            final mid = map['id']?.toString() ?? '';
            if (tid.isEmpty || mid.isEmpty) continue;
            final existingList = _messages[tid] ?? const <ChatMessage>[];
            if (existingList.any((m) => m.id == mid)) continue;
            await ingestRealtimeMessageRow(
              map,
              currentUserIdOverride: currentUserId,
            );
            changed = true;
          }
          if (rows.length < pageSize ||
              pageLastIso == null ||
              pageLastIso == cursorIso) {
            break;
          }
          cursorIso = pageLastIso;
        }
      }

      if (maxServerCreatedAt != null) {
        _lastSyncedAt = maxServerCreatedAt;
      } else {
        _lastSyncedAt ??= DateTime.now().toUtc();
      }
      if (changed) {
        _schedulePersistCache();
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[MessagesRepository] syncIncremental error: $e');
    } finally {
      _syncingIncremental = false;
    }
  }

  /// Fetches a single newly created thread + its recent messages instead of
  /// re-downloading the entire inbox when a realtime event references a thread
  /// not yet present in local state.
  Future<void> _fetchSingleThread(String threadId) async {
    if (!_canUseSupabase || !_isUuid(threadId)) return;
    final client = SupabaseConfig.client;
    if (client == null) return;
    final currentUserId = _resolveUserId();
    if (currentUserId.isEmpty) return;

    try {
      final row = await client
          .from('chat_threads')
          .select('''
            id,
            type,
            title,
            created_by,
            is_pinned,
            is_archived,
            is_request,
            last_message_preview,
            last_message_at,
            created_at,
            chat_participants(
              user_id,
              role,
              last_read_at,
              profiles(id, handle, display_name, avatar_url, subscription_tier, verified)
            )
          ''')
          .eq('id', threadId)
          .maybeSingle();
      if (row == null) return;
      final parsed = _parseThreadMetadataRow(
        Map<String, dynamic>.from(row),
        currentUserId,
      );
      _threads.removeWhere((t) => t.id == threadId);
      _requests.removeWhere((t) => t.id == threadId);
      if (parsed.isRequest) {
        _requests.insert(0, parsed);
      } else {
        _threads.insert(0, parsed);
      }

      final msgRows = await client
          .from('chat_messages')
          .select(
            'id, thread_id, sender_id, body, reply_to_id, system_notice, status, created_at',
          )
          .eq('thread_id', threadId)
          .order('created_at', ascending: false)
          .limit(20);
      for (final raw
          in (msgRows as List<dynamic>).reversed.whereType<Map>()) {
        await ingestRealtimeMessageRow(
          Map<String, dynamic>.from(raw),
          currentUserIdOverride: currentUserId,
        );
      }
      _schedulePersistCache();
      notifyListeners();
    } catch (e) {
      debugPrint('[MessagesRepository] _fetchSingleThread error: $e');
    }
  }

  MessageThread _parseThreadMetadataRow(
    Map<String, dynamic> tmap,
    String currentUserId,
  ) {
    final threadId = tmap['id'] as String;
    final isGroup = tmap['type'] == 'group' || tmap['type'] == 'desk';
    final participantsData = tmap['chat_participants'] as List<dynamic>? ?? [];
    final List<AppTrader> traders = [];
    AppTrader? peer;
    for (final p in participantsData) {
      final pmap = p as Map<String, dynamic>;
      final prof = pmap['profiles'] as Map<String, dynamic>? ?? {};
      final pId = prof['id']?.toString() ?? pmap['user_id']?.toString() ?? '';
      final subTier =
          (prof['subscription_tier'] as String?)?.toLowerCase().trim() ?? 'free';
      final trader = AppTrader(
        id: pId,
        handle: prof['handle'] as String? ?? 'trader',
        displayName:
            prof['display_name'] as String? ??
            prof['handle'] as String? ??
            'Trader',
        avatarUrl: prof['avatar_url'] as String?,
        tier: AppTokens.parseTier(subTier),
        verified: prof['verified'] as bool? ?? false,
      );
      traders.add(trader);
      if (pId != currentUserId && peer == null) peer = trader;
    }
    peer ??=
        traders.firstOrNull ??
        AppTrader(
          id: 'peer',
          handle: 'trader',
          displayName: tmap['title'] as String? ?? 'Trader',
        );
    final lastAt =
        DateTime.tryParse(tmap['last_message_at']?.toString() ?? '') ??
        DateTime.now();
    return MessageThread(
      id: threadId,
      peer: peer,
      participants: traders,
      isGroup: isGroup,
      groupTitle: isGroup ? (tmap['title'] as String?) : null,
      lastMessagePreview: tmap['last_message_preview'] as String? ?? '',
      lastMessageAt: lastAt,
      lastFromMe: false,
      lastStatus: MessageStatus.sent,
      unread: 0,
      pinned: tmap['is_pinned'] as bool? ?? false,
      archived: tmap['is_archived'] as bool? ?? false,
      isRequest: tmap['is_request'] as bool? ?? false,
    );
  }

  /// Tracks the currently focused thread so incoming realtime messages keep its
  /// unread counter clear and attach a dedicated per-thread low-latency channel.
  /// Pass [notify] = false when invoking from [State.initState] or
  /// [State.didUpdateWidget] to avoid calling [notifyListeners] during build.
  void setActiveThread(String? threadId, {bool notify = true}) {
    if (_activeThreadId == threadId) return;
    _activeThreadId = threadId;
    if (threadId != null && notify) {
      markThreadRead(threadId);
    }
    _subscribeActiveThreadChannel(threadId);
  }

  /// Clears active-thread tracking when [threadId] is closed.
  void clearActiveThread(String threadId) {
    if (_activeThreadId == threadId) {
      setActiveThread(null);
    }
  }

  Future<void> fetchFromSupabase() async {
    if (!_canUseSupabase) return;
    final client = SupabaseConfig.client;
    if (client == null) return;
    final currentUserId = _resolveUserId();
    if (currentUserId.isEmpty) return;

    final int fetchGen = ++_fetchGeneration;
    if (!PrivateMessageService.instance.isLocallyUnlockedFast) {
      try {
        await PrivateMessageService.instance.checkStatus();
      } catch (_) {}
    }
    final int unlockRevAtStart =
        PrivateMessageService.instance.unlockRevision.value;

    try {
      final threadRows = await client
          .from('chat_threads')
          .select('''
            id,
            type,
            title,
            created_by,
            is_pinned,
            is_archived,
            is_request,
            last_message_preview,
            last_message_at,
            created_at,
            chat_participants(
              user_id,
              role,
              last_read_at,
              profiles(id, handle, display_name, avatar_url, subscription_tier, verified)
            )
          ''')
          .order('last_message_at', ascending: false)
          .limit(40);

      final List<MessageThread> loadedThreads = [];
      final List<MessageThread> loadedRequests = [];
      final Map<String, List<ChatMessage>> loadedMessages = {};

      final threadIds = (threadRows as List<dynamic>)
          .map((r) => (r as Map<String, dynamic>)['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();

      // Batch per-thread recent messages via LATERAL-join RPC so high-volume
      // groups never starve quiet threads under PostgREST's 1,000-row cap.
      // Falls back to batched table query until the RPC migration is applied.
      final Map<String, List<Map<String, dynamic>>> msgRowsByThread = {};
      if (threadIds.isNotEmpty) {
        List<dynamic> allMsgRows;
        try {
          final rpcRes = await client.rpc(
            'get_recent_thread_messages',
            params: <String, dynamic>{
              'p_thread_ids': threadIds,
              'p_per_thread': 30,
            },
          );
          allMsgRows = rpcRes is List<dynamic> ? rpcRes : const <dynamic>[];
        } on PostgrestException catch (error) {
          if (error.code != 'PGRST202' && error.code != '42883') rethrow;
          allMsgRows = await client
              .from('chat_messages')
              .select('''
                id,
                thread_id,
                sender_id,
                body,
                reply_to_id,
                system_notice,
                status,
                created_at,
                chat_attachments(id, kind, url, storage_path, title, file_size_bytes, duration_seconds),
                chat_reactions(id, user_id, emoji),
                chat_shared_refs(id, ref_id, kind, title, subtitle, ticker, tags)
              ''')
              .inFilter('thread_id', threadIds)
              .order('created_at', ascending: false)
              .limit(threadIds.length * 30);
        }

        final allSenderIds = <String>{};
        for (final rawRow in allMsgRows) {
          if (rawRow is! Map) continue;
          final mmap = Map<String, dynamic>.from(rawRow);
          final tid = mmap['thread_id']?.toString() ?? '';
          final sid = mmap['sender_id']?.toString() ?? '';
          final body = mmap['body']?.toString() ?? '';
          if (sid.isNotEmpty && body.startsWith(MessageCipher.prefix)) {
            allSenderIds.add(sid);
          }
          if (tid.isNotEmpty) {
            (msgRowsByThread[tid] ??= <Map<String, dynamic>>[]).add(mmap);
          }
        }
        if (allSenderIds.isNotEmpty) {
          await PrivateMessageService.instance.preloadPeerKeys(allSenderIds);
        }
        for (final list in msgRowsByThread.values) {
          list.sort(
            (a, b) => (a['created_at']?.toString() ?? '').compareTo(
              b['created_at']?.toString() ?? '',
            ),
          );
        }
      }

      for (final tmap in threadRows) {
        final threadId = tmap['id'] as String;
        final isGroup = tmap['type'] == 'group' || tmap['type'] == 'desk';
        final isRequest = tmap['is_request'] as bool? ?? false;
        final isPinned = tmap['is_pinned'] as bool? ?? false;
        final isArchived = tmap['is_archived'] as bool? ?? false;
        final lastPreview = tmap['last_message_preview'] as String? ?? '';
        final lastAt =
            DateTime.tryParse(tmap['last_message_at']?.toString() ?? '') ??
            DateTime.now();

        final participantsData =
            tmap['chat_participants'] as List<dynamic>? ?? [];
        final List<AppTrader> traders = [];
        AppTrader? peer;
        DateTime? myLastReadAt;

        for (final p in participantsData) {
          final pmap = p as Map<String, dynamic>;
          final prof = pmap['profiles'] as Map<String, dynamic>? ?? {};
          final pId =
              prof['id']?.toString() ?? pmap['user_id']?.toString() ?? '';
          if (pId == currentUserId && pmap['last_read_at'] != null) {
            myLastReadAt = DateTime.tryParse(
              pmap['last_read_at'].toString(),
            )?.toUtc();
          }
          final subTier =
              (prof['subscription_tier'] as String?)?.toLowerCase().trim() ??
              'free';
          final trader = AppTrader(
            id: pId,
            handle: prof['handle'] as String? ?? 'trader',
            displayName:
                prof['display_name'] as String? ??
                prof['handle'] as String? ??
                'Trader',
            avatarUrl: prof['avatar_url'] as String?,
            tier: AppTokens.parseTier(subTier),
            verified: prof['verified'] as bool? ?? false,
          );
          traders.add(trader);
          if (pId != currentUserId && peer == null) {
            peer = trader;
          }
        }

        peer ??=
            traders.firstOrNull ??
            AppTrader(
              id: 'peer',
              handle: 'trader',
              displayName: tmap['title'] as String? ?? 'Trader',
            );

        final msgRows =
            msgRowsByThread[threadId] ?? const <Map<String, dynamic>>[];

        final threadMsgs = <ChatMessage>[];
        for (final mmap in msgRows) {
          final msgId = mmap['id'] as String;
          final senderId = mmap['sender_id'] as String? ?? '';
          final fromMe = senderId == currentUserId;
          final body = mmap['body'] as String? ?? '';
          final sentAt =
              DateTime.tryParse(mmap['created_at']?.toString() ?? '') ??
              DateTime.now();
          final statusStr = mmap['status'] as String? ?? 'sent';
          final status = MessageStatus.values.firstWhere(
            (s) => s.name == statusStr,
            orElse: () => MessageStatus.sent,
          );
          final systemNotice = mmap['system_notice'] as bool? ?? false;
          final replyToId = mmap['reply_to_id'] as String?;

          // Attachments
          MessageAttachment? attachment;
          final attList = mmap['chat_attachments'] as List<dynamic>?;
          if (attList != null && attList.isNotEmpty) {
            final attMap = attList.first as Map<String, dynamic>;
            final kindStr = attMap['kind'] as String? ?? 'image';
            final attKind = MessageAttachmentKind.values.firstWhere(
              (k) => k.name == kindStr,
              orElse: () => MessageAttachmentKind.image,
            );
            var rawUrl = attMap['url'] as String?;
            final rawStoragePath = attMap['storage_path'] as String?;
            final normalizedStoragePath = normalizeLegacyChatStoragePath(
              rawStoragePath ?? rawUrl,
              fallbackThreadId: threadId,
              fallbackUploaderId: senderId,
            );
            DateTime? signedExpiresAt;
            if (normalizedStoragePath != null &&
                normalizedStoragePath.isNotEmpty) {
              try {
                rawUrl = await _createAttachmentSignedUrl(
                  normalizedStoragePath,
                );
                signedExpiresAt = DateTime.now().add(
                  const Duration(seconds: signedUrlTtlSeconds),
                );
              } catch (e) {
                debugPrint(
                  '[MessagesRepository] signed URL resolution error for $normalizedStoragePath: $e',
                );
                rawUrl = null;
              }
            }
            attachment = MessageAttachment(
              id: attMap['id'] as String,
              kind: attKind,
              title: attMap['title'] as String? ?? '',
              url: rawUrl,
              thumbnailUrl: rawUrl,
              storagePath: normalizedStoragePath,
              signedUrlExpiresAt: signedExpiresAt,
            );
          }

          // Shared refs
          AppLinkRef? sharedRef;
          final refList = mmap['chat_shared_refs'] as List<dynamic>?;
          if (refList != null && refList.isNotEmpty) {
            final refMap = refList.first as Map<String, dynamic>;
            final kindStr = refMap['kind'] as String? ?? 'note';
            final refId = refMap['ref_id'] as String? ?? '';
            AppLinkKind refKind =
                AppLinkKind.fromHost(kindStr) ??
                AppLinkKind.values.firstWhere(
                  (k) =>
                      k.name.toLowerCase() ==
                      kindStr.toLowerCase().replaceAll('_', ''),
                  orElse: () => AppLinkKind.note,
                );
            // Intelligent heuristic fallback if kind was recorded as generic note:
            if (refKind == AppLinkKind.note) {
              if (refId.startsWith('post_') ||
                  refId.startsWith('pst_') ||
                  refId.startsWith('community')) {
                refKind = AppLinkKind.communityPost;
              } else if (refId.startsWith('trade_') ||
                  refId.startsWith('entry_') ||
                  refId.startsWith('trn_') ||
                  refId.startsWith('journal_')) {
                refKind = AppLinkKind.journal;
              } else if (refId.startsWith('strat_') ||
                  refId.startsWith('strategy_')) {
                refKind = AppLinkKind.strategy;
              }
            }
            sharedRef = AppLinkRef(
              id: refId,
              kind: refKind,
              title: refMap['title'] as String? ?? '',
              subtitle: refMap['subtitle'] as String?,
            );
          }

          // Reactions
          final Map<String, int> reactions = {};
          final Set<String> myReactions = {};
          final reactList = mmap['chat_reactions'] as List<dynamic>?;
          if (reactList != null) {
            for (final r in reactList) {
              final rmap = r as Map<String, dynamic>;
              final emoji = rmap['emoji'] as String? ?? '';
              final rUserId = rmap['user_id'] as String? ?? '';
              if (emoji.isNotEmpty) {
                reactions[emoji] = (reactions[emoji] ?? 0) + 1;
                if (rUserId == currentUserId) {
                  myReactions.add(emoji);
                }
              }
            }
          }

          threadMsgs.add(
            await _decryptMessage(
              ChatMessage(
                id: msgId,
                threadId: threadId,
                body: body,
                fromMe: fromMe,
                sentAt: sentAt,
                status: status,
                attachment: attachment,
                sharedRef: sharedRef,
                reactions: reactions,
                myReactions: myReactions,
                replyToId: replyToId,
                systemNotice: systemNotice,
              ),
              senderId,
            ),
          );
        }

        // Preserve any newer realtime/optimistic messages received while this fetch ran.
        final existingThreadMsgs = _messages[threadId];
        if (existingThreadMsgs != null) {
          for (final em in existingThreadMsgs) {
            if (!threadMsgs.any((m) => m.id == em.id)) {
              threadMsgs.add(em);
            }
          }
          threadMsgs.sort((a, b) => a.sentAt.compareTo(b.sentAt));
        }

        String effectivePreview = lastPreview;
        bool lastFromMe = false;
        MessageStatus lastStatus = MessageStatus.sent;
        DateTime effectiveLastAt = lastAt;
        if (threadMsgs.isNotEmpty) {
          final latest = threadMsgs.last;
          lastFromMe = latest.fromMe;
          lastStatus = latest.status;
          if (latest.sentAt.isAfter(effectiveLastAt)) {
            effectiveLastAt = latest.sentAt;
          }
          if (!_lockedRawPayloads.containsKey(latest.id)) {
            if (_isEncryptedPlaceholder(effectivePreview)) {
              effectivePreview = _previewFor(latest);
            }
          }
        }

        final existingThread = threadById(threadId);
        final int computedUnread = _activeThreadId == threadId
            ? 0
            : (myLastReadAt != null
                  ? threadMsgs
                        .where(
                          (m) =>
                              !m.fromMe &&
                              m.sentAt.toUtc().isAfter(myLastReadAt!),
                        )
                        .length
                  : (existingThread?.unread ?? 0));
        final thread = MessageThread(
          id: threadId,
          peer: peer,
          participants: traders,
          isGroup: isGroup,
          groupTitle: isGroup ? (tmap['title'] as String?) : null,
          lastMessagePreview: effectivePreview,
          lastMessageAt: effectiveLastAt,
          lastFromMe: lastFromMe,
          lastStatus: lastStatus,
          unread: computedUnread,
          pinned: isPinned,
          archived: isArchived,
          isRequest: isRequest,
        );

        if (isRequest) {
          loadedRequests.add(thread);
        } else {
          loadedThreads.add(thread);
        }

        loadedMessages[threadId] = threadMsgs;
      }

      if (_resolveUserId() != currentUserId || fetchGen != _fetchGeneration) {
        return;
      }
      _threads = loadedThreads;
      _requests = loadedRequests;
      _messages = loadedMessages;
      _lastSyncedAt = DateTime.now().toUtc();
      _schedulePersistCache();
      notifyListeners();

      // If E2EE unlocked while this fetch was in-flight, immediately re-decrypt
      // any messages that were populated as locked placeholders during the fetch.
      if (PrivateMessageService.instance.unlockRevision.value !=
              unlockRevAtStart &&
          PrivateMessageService.instance.isLocallyUnlockedFast &&
          _lockedRawPayloads.isNotEmpty) {
        unawaited(redecryptLockedMessages(fetchRemote: false));
      }
    } catch (e) {
      debugPrint(
        '[MessagesRepository] fetchFromSupabase notice: $e. Falling back to conversations table.',
      );
      await _fetchFromConversationsTable(
        client,
        currentUserId,
        fetchGen: fetchGen,
      );
      if (_threads.isEmpty && CustomerDataPolicy.allowDemo) {
        _threads = MessagesSeed.threads();
        _requests = MessagesSeed.requests();
        _messages = MessagesSeed.messagesByThread();
        notifyListeners();
      }
    }
  }

  Future<void> _fetchFromConversationsTable(
    SupabaseClient client,
    String currentUserId, {
    int? fetchGen,
  }) async {
    try {
      final res = await client
          .from('conversations')
          .select('''
            id,
            last_message_at,
            created_at,
            user_a_id,
            user_b_id,
            user_a:profiles!conversations_user_a_id_fkey(id, handle, display_name, avatar_url),
            user_b:profiles!conversations_user_b_id_fkey(id, handle, display_name, avatar_url)
          ''')
          .or('user_a_id.eq.$currentUserId,user_b_id.eq.$currentUserId')
          .order('last_message_at', ascending: false)
          .limit(40);

      final List<MessageThread> loadedThreads = [];
      final Map<String, List<ChatMessage>> loadedMessages = {};

      final convIds = (res as List)
          .map((r) => (r as Map<String, dynamic>)['id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();
      final Map<String, List<Map<String, dynamic>>> msgsByConv = {};
      if (convIds.isNotEmpty) {
        final allConvMsgs = await client
            .from('messages')
            .select('id, conversation_id, content, sender_id, created_at')
            .inFilter('conversation_id', convIds)
            .order('created_at', ascending: false)
            .limit(convIds.length * 30);
        for (final m in allConvMsgs) {
          final cid = m['conversation_id']?.toString() ?? '';
          if (cid.isNotEmpty) {
            (msgsByConv[cid] ??= <Map<String, dynamic>>[]).add(m);
          }
        }
        for (final list in msgsByConv.values) {
          list.sort(
            (a, b) => (a['created_at']?.toString() ?? '').compareTo(
              b['created_at']?.toString() ?? '',
            ),
          );
        }
      }

      for (final tmap in res) {
        final convId = tmap['id']?.toString() ?? '';
        final userAId = tmap['user_a_id']?.toString() ?? '';
        final peerMap =
            (userAId == currentUserId ? tmap['user_b'] : tmap['user_a'])
                as Map<String, dynamic>? ??
            {};

        final peerId = peerMap['id']?.toString() ?? 'usr_peer';
        final peerHandle = peerMap['handle'] as String? ?? 'trader';
        final peerName = peerMap['display_name'] as String? ?? peerHandle;
        final peerAvatar = peerMap['avatar_url'] as String?;

        final peerTrader = AppTrader(
          id: peerId,
          handle: peerHandle,
          displayName: peerName,
          avatarUrl: peerAvatar,
        );

        final msgsRes = msgsByConv[convId] ?? const <Map<String, dynamic>>[];

        final List<ChatMessage> threadMsgs = [];
        String lastPreview = '';
        DateTime lastAt =
            DateTime.tryParse(tmap['last_message_at']?.toString() ?? '') ??
            DateTime.now();

        for (final m in msgsRes) {
          final mId = m['id']?.toString() ?? '';
          final rawBody = m['content'] as String? ?? '';
          final senderId = m['sender_id']?.toString() ?? '';
          final sentAt =
              DateTime.tryParse(m['created_at']?.toString() ?? '') ??
              DateTime.now();
          final decryptedMsg = await _decryptMessage(
            ChatMessage(
              id: mId,
              threadId: convId,
              body: rawBody,
              fromMe: senderId == currentUserId,
              sentAt: sentAt,
            ),
            senderId,
            contextOverride: 'legacy/$convId/$mId',
          );
          lastPreview = _previewFor(decryptedMsg);
          lastAt = sentAt;
          threadMsgs.add(decryptedMsg);
        }

        loadedMessages[convId] = threadMsgs;
        loadedThreads.add(
          MessageThread(
            id: convId,
            peer: peerTrader,
            participants: [peerTrader],
            lastMessagePreview: lastPreview,
            lastMessageAt: lastAt,
          ),
        );
      }

      if (_resolveUserId() != currentUserId ||
          (fetchGen != null && fetchGen != _fetchGeneration)) {
        return;
      }
      if (loadedThreads.isNotEmpty) {
        _threads = loadedThreads;
        _messages = loadedMessages;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[MessagesRepository] fallback conversations error: $e');
    }
  }

  /// Re-decrypts any cached locked messages in-memory immediately upon E2EE
  /// unlock and triggers a background sync + realtime reconnect.
  Future<void> redecryptLockedMessages({bool fetchRemote = true}) async {
    if (_redecrypting) {
      _redecryptPending = true;
      return;
    }
    _redecrypting = true;
    try {
      do {
        _redecryptPending = false;
        final candidates =
            <String, ({String rawBody, String senderId, String context})>{
              ..._lockedRawPayloads,
            };
        for (final list in _messages.values) {
          for (final msg in list) {
            if (!candidates.containsKey(msg.id) &&
                _isEncryptedPlaceholder(msg.body)) {
              final cached = _encryptedMessageCache[msg.id];
              if (cached != null) {
                candidates[msg.id] = cached;
              }
            }
          }
        }

        if (candidates.isNotEmpty) {
          var changed = false;
          for (final entry in _messages.entries) {
            final threadId = entry.key;
            final list = entry.value;
            for (var i = 0; i < list.length; i++) {
              final current = list[i];
              final locked = candidates[current.id];
              if (locked == null) continue;
              _loggedDecryptFailures.remove(current.id);
              final decrypted = await _decryptMessage(
                current.copyWith(body: locked.rawBody),
                locked.senderId,
                contextOverride: locked.context,
              );
              if (!_lockedRawPayloads.containsKey(decrypted.id)) {
                list[i] = decrypted;
                changed = true;
              }
            }
            if (list.isNotEmpty &&
                !_lockedRawPayloads.containsKey(list.last.id)) {
              final latest = list.last;
              final existingThread = threadById(threadId);
              final nextPreview = _previewFor(latest);
              if (existingThread == null ||
                  _isEncryptedPlaceholder(existingThread.lastMessagePreview) ||
                  existingThread.lastMessagePreview != nextPreview) {
                _touchThread(
                  threadId,
                  preview: nextPreview,
                  fromMe: latest.fromMe,
                  status: latest.status,
                  at: latest.sentAt,
                );
                changed = true;
              }
            }
          }
          if (changed) {
            _schedulePersistCache();
            notifyListeners();
          }
        }
      } while (_redecryptPending);

      if (fetchRemote && _canUseSupabase && _resolveUserId().isNotEmpty) {
        ensureRealtimeSubscribed();
        await fetchFromSupabase();
      }
    } finally {
      _redecrypting = false;
    }
  }

  /// Ensures Supabase Realtime listeners are connected for the current account.
  void ensureRealtimeSubscribed() {
    if (!_canUseSupabase || _resolveUserId().isEmpty) return;
    if (_realtimeChannel == null || !_isRealtimeSubscribed) {
      _subscribeRealtime();
    }
    if (_activeThreadId != null && _activeThreadChannelId != _activeThreadId) {
      _subscribeActiveThreadChannel(_activeThreadId);
    }
  }

  void _tearDownRealtimeChannels() {
    if (!SupabaseConfig.isConfigured) {
      _realtimeChannel = null;
      _activeThreadChannel = null;
      _activeThreadChannelId = null;
      return;
    }
    final client = SupabaseConfig.client;
    if (client == null) return;
    if (_realtimeChannel != null) {
      unawaited(client.removeChannel(_realtimeChannel!));
      _realtimeChannel = null;
    }
    if (_activeThreadChannel != null) {
      unawaited(client.removeChannel(_activeThreadChannel!));
      _activeThreadChannel = null;
      _activeThreadChannelId = null;
    }
  }

  static const int _maxRealtimeReconnectAttempts = 10;

  void _scheduleRealtimeReconnect() {
    if (_realtimeRetryTimer != null) return;
    if (!_canUseSupabase || _resolveUserId().isEmpty) return;
    if (_realtimeRetryAttempt >= _maxRealtimeReconnectAttempts) return;
    final delaySec = min(300, 2 << min(_realtimeRetryAttempt, 8));
    _realtimeRetryAttempt++;
    _realtimeRetryTimer = Timer(Duration(seconds: delaySec), () {
      _realtimeRetryTimer = null;
      if (_canUseSupabase && _resolveUserId().isNotEmpty) {
        _subscribeRealtime();
        unawaited(syncIncremental());
      }
    });
  }

  void _subscribeActiveThreadChannel(String? threadId) {
    if (!_canUseSupabase) return;
    final client = SupabaseConfig.client;
    if (client == null) return;
    if (_activeThreadChannel != null) {
      unawaited(client.removeChannel(_activeThreadChannel!));
      _activeThreadChannel = null;
      _activeThreadChannelId = null;
    }
    if (threadId == null || !_isUuid(threadId) || _resolveUserId().isEmpty) {
      return;
    }
    _activeThreadChannelId = threadId;
    try {
      // Private broadcast-only active-thread channel for instant peer
      // ciphertext push. Validate thread_id, E2EE ciphertext prefix, non-system
      // flag, and known participant sender_id so untrusted broadcasts can never
      // spoof plaintext or system notices into an active E2EE chat.
      _activeThreadChannel = client.channel(
        'rt:thread:$threadId',
        opts: const RealtimeChannelConfig(private: true),
      )
        ..onBroadcast(
          event: 'chat_msg',
          callback: (payload) {
            if (_disposed) return;
            if (payload['thread_id']?.toString() != threadId) return;
            if (payload['system_notice'] == true) return;
            final rawBody = payload['body']?.toString() ?? '';
            if (!rawBody.startsWith(MessageCipher.prefix)) return;
            final sender = payload['sender_id']?.toString() ?? '';
            final thread = threadById(threadId);
            if (sender.isEmpty ||
                thread == null ||
                !thread.participants.any((p) => p.id == sender)) {
              return;
            }
            unawaited(ingestRealtimeMessageRow(payload));
          },
        )
        ..subscribe((status, error) {
          if (status == RealtimeSubscribeStatus.channelError ||
              status == RealtimeSubscribeStatus.timedOut ||
              status == RealtimeSubscribeStatus.closed) {
            if (_activeThreadChannelId == threadId && !_disposed) {
              _activeThreadChannelId = null;
            }
          }
        });
    } catch (e) {
      debugPrint(
        '[MessagesRepository] _subscribeActiveThreadChannel error: $e',
      );
    }
  }

  void _subscribeRealtime() {
    if (!_canUseSupabase) return;
    final client = SupabaseConfig.client;
    final currentUserId = _resolveUserId();
    if (client == null || currentUserId.isEmpty) return;

    try {
      if (_realtimeChannel != null) {
        unawaited(client.removeChannel(_realtimeChannel!));
        _realtimeChannel = null;
      }
      _isRealtimeSubscribed = false;
      final topic = 'public:messages_rt_${identityHashCode(this)}';
      _realtimeChannel = client.channel(topic)
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'chat_messages',
          callback: (payload) => _handleRealtimeMessageChange(payload),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'chat_threads',
          callback: (payload) => _handleRealtimeThreadChange(payload),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'chat_participants',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: currentUserId,
          ),
          callback: (payload) => _handleRealtimeParticipantChange(payload),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'chat_reactions',
          callback: (payload) => _handleRealtimeReactionChange(payload),
        )
        ..subscribe((status, [error]) {
          if (status == RealtimeSubscribeStatus.subscribed) {
            final wasReconnect = _realtimeRetryAttempt > 0;
            _isRealtimeSubscribed = true;
            _realtimeRetryAttempt = 0;
            _realtimeRetryTimer?.cancel();
            _realtimeRetryTimer = null;
            if (wasReconnect) {
              unawaited(syncIncremental());
            }
          } else if (status == RealtimeSubscribeStatus.channelError ||
              status == RealtimeSubscribeStatus.timedOut ||
              status == RealtimeSubscribeStatus.closed) {
            _isRealtimeSubscribed = false;
            debugPrint(
              '[MessagesRepository] realtime status=$status error=$error',
            );
            _scheduleRealtimeReconnect();
          }
        });
    } catch (e) {
      debugPrint('[MessagesRepository] subscribeRealtime error: $e');
      _scheduleRealtimeReconnect();
    }
  }

  /// Processes an incoming realtime or broadcast chat_messages record,
  /// decrypting and updating both thread messages and inbox previews.
  Future<void> ingestRealtimeMessageRow(
    Map<String, dynamic> row, {
    String? currentUserIdOverride,
  }) async {
    final currentUserId = currentUserIdOverride ?? _resolveUserId();
    final threadId = row['thread_id']?.toString();
    if (threadId == null || threadId.isEmpty) return;
    final senderId = row['sender_id']?.toString() ?? '';
    final fromMe = senderId == currentUserId;
    final msgId = row['id']?.toString() ?? const Uuid().v4();

    final existingList = _messages[threadId] ?? <ChatMessage>[];
    if (existingList.any((m) => m.id == msgId)) return;

    final newMsg = await _decryptMessage(
      ChatMessage(
        id: msgId,
        threadId: threadId,
        body: row['body']?.toString() ?? '',
        fromMe: fromMe,
        sentAt:
            DateTime.tryParse(row['created_at']?.toString() ?? '') ??
            DateTime.now(),
        status: MessageStatus.sent,
        systemNotice: row['system_notice'] as bool? ?? false,
        replyToId: row['reply_to_id']?.toString(),
      ),
      senderId,
    );

    if ((currentUserIdOverride ?? _resolveUserId()) != currentUserId) return;
    final currentList = _messages.putIfAbsent(threadId, () => <ChatMessage>[]);
    if (currentList.any((m) => m.id == msgId)) return;
    currentList.add(newMsg);
    currentList.sort((a, b) => a.sentAt.compareTo(b.sentAt));

    final bool threadExists = threadById(threadId) != null;
    if (threadExists) {
      _touchThread(
        threadId,
        preview: _previewFor(newMsg),
        fromMe: fromMe,
        status: MessageStatus.sent,
        at: newMsg.sentAt,
        incrementUnread: !fromMe && _activeThreadId != threadId,
      );
      _schedulePersistCache();
      notifyListeners();
    } else {
      notifyListeners();
      unawaited(_fetchSingleThread(threadId));
    }
  }

  Future<void> _handleRealtimeMessageChange(
    PostgresChangePayload payload,
  ) async {
    try {
      if (payload.eventType == PostgresChangeEvent.insert) {
        await ingestRealtimeMessageRow(payload.newRecord);
      } else if (payload.eventType == PostgresChangeEvent.update) {
        final row = payload.newRecord;
        final threadId = row['thread_id']?.toString();
        final msgId = row['id']?.toString();
        if (threadId == null || msgId == null) return;
        final list = _messages[threadId];
        if (list == null) return;
        final idx = list.indexWhere((m) => m.id == msgId);
        if (idx != -1) {
          final m = list[idx];
          final senderId = row['sender_id']?.toString() ?? '';
          final updated = await _decryptMessage(
            m.copyWith(body: row['body']?.toString() ?? m.body, edited: true),
            senderId,
          );
          list[idx] = updated;
          if (idx == list.length - 1 &&
              !_lockedRawPayloads.containsKey(updated.id)) {
            _touchThread(
              threadId,
              preview: _previewFor(updated),
              fromMe: updated.fromMe,
              status: updated.status,
              at: updated.sentAt,
            );
          }
          notifyListeners();
        }
      } else if (payload.eventType == PostgresChangeEvent.delete) {
        final oldRow = payload.oldRecord;
        final msgId = oldRow['id']?.toString();
        if (msgId == null) return;
        _lockedRawPayloads.remove(msgId);
        for (final entry in _messages.entries) {
          final beforeLen = entry.value.length;
          entry.value.removeWhere((m) => m.id == msgId);
          if (entry.value.length != beforeLen) {
            notifyListeners();
            break;
          }
        }
      }
    } catch (e) {
      debugPrint('[MessagesRepository] realtime message error: $e');
    }
  }

  void _handleRealtimeThreadChange(PostgresChangePayload payload) {
    try {
      if (payload.eventType == PostgresChangeEvent.insert) {
        final newId = payload.newRecord['id']?.toString();
        if (newId != null && newId.isNotEmpty) {
          unawaited(_fetchSingleThread(newId));
        } else {
          unawaited(syncIncremental());
        }
        return;
      }
      if (payload.eventType == PostgresChangeEvent.update) {
        final row = payload.newRecord;
        final threadId = row['id']?.toString();
        if (threadId == null) return;
        final idx = _threads.indexWhere((t) => t.id == threadId);
        if (idx != -1) {
          _threads[idx] = _threads[idx].copyWith(
            pinned: row['is_pinned'] as bool? ?? _threads[idx].pinned,
            archived: row['is_archived'] as bool? ?? _threads[idx].archived,
            isRequest: row['is_request'] as bool? ?? _threads[idx].isRequest,
          );
          _schedulePersistCache();
          notifyListeners();
        } else {
          final rIdx = _requests.indexWhere((t) => t.id == threadId);
          if (rIdx == -1) {
            unawaited(_fetchSingleThread(threadId));
          } else {
            _requests[rIdx] = _requests[rIdx].copyWith(
              pinned: row['is_pinned'] as bool? ?? _requests[rIdx].pinned,
              archived: row['is_archived'] as bool? ?? _requests[rIdx].archived,
              isRequest:
                  row['is_request'] as bool? ?? _requests[rIdx].isRequest,
            );
            _schedulePersistCache();
            notifyListeners();
          }
        }
      } else if (payload.eventType == PostgresChangeEvent.delete) {
        final oldId = payload.oldRecord['id']?.toString();
        if (oldId != null) {
          _threads.removeWhere((t) => t.id == oldId);
          _requests.removeWhere((t) => t.id == oldId);
          _messages.remove(oldId);
          _schedulePersistCache();
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('[MessagesRepository] realtime thread error: $e');
    }
  }

  void _handleRealtimeParticipantChange(PostgresChangePayload payload) {
    final row = payload.eventType == PostgresChangeEvent.delete
        ? payload.oldRecord
        : payload.newRecord;
    final uid = row['user_id']?.toString();
    final tid = row['thread_id']?.toString();
    if (uid == _resolveUserId() || (tid != null && threadById(tid) != null)) {
      if (tid != null && tid.isNotEmpty && threadById(tid) == null) {
        unawaited(_fetchSingleThread(tid));
      } else {
        unawaited(syncIncremental());
      }
    }
  }

  void _handleRealtimeReactionChange(PostgresChangePayload payload) {
    try {
      final bool isDelete = payload.eventType == PostgresChangeEvent.delete;
      final row = isDelete ? payload.oldRecord : payload.newRecord;
      final msgId = row['message_id']?.toString();
      final emoji = row['emoji']?.toString();
      final rUserId = row['user_id']?.toString();
      if (msgId == null || msgId.isEmpty || emoji == null || emoji.isEmpty) {
        return;
      }
      final currentUserId = _resolveUserId();
      // Local user reactions are already applied optimistically.
      if (rUserId != null && rUserId == currentUserId) return;

      for (final list in _messages.values) {
        final idx = list.indexWhere((m) => m.id == msgId);
        if (idx == -1) continue;
        final m = list[idx];
        final nextReactions = Map<String, int>.from(m.reactions);
        if (isDelete) {
          final nextCount = (nextReactions[emoji] ?? 1) - 1;
          if (nextCount <= 0) {
            nextReactions.remove(emoji);
          } else {
            nextReactions[emoji] = nextCount;
          }
        } else {
          nextReactions[emoji] = (nextReactions[emoji] ?? 0) + 1;
        }
        list[idx] = m.copyWith(reactions: nextReactions);
        notifyListeners();
        return;
      }
    } catch (e) {
      debugPrint('[MessagesRepository] realtime reaction error: $e');
    }
  }

  final Random _rng = Random(7);

  static const List<String> _autoReplies = <String>[
    'Got it — thanks for sharing 🙏',
    'On it. Give me a few minutes to look.',
    'Solid. That lines up with what I am seeing.',
    'Nice one. Let us review it after the close.',
    'Appreciate it. Adding this to my notes now.',
    'Good call. I will mirror that in my rules.',
  ];

  // ---------------------------------------------------------------------------
  // Reads
  // ---------------------------------------------------------------------------

  /// Active (non-archived) threads, pinned first then most-recent.
  List<MessageThread> get threads {
    final List<MessageThread> live =
        _threads.where((MessageThread t) => !t.archived).toList()
          ..sort(_byPinnedThenRecency);
    return live;
  }

  static bool isLikelySpamRequest(MessageThread thread) {
    final hay =
        '${thread.lastMessagePreview} ${thread.peer.displayName ?? ''} ${thread.peer.bio ?? ''}'
            .toLowerCase();
    const spamSignals = <String>[
      '1000%',
      'guaranteed profit',
      'guaranteed return',
      't.me/',
      'telegram',
      'whatsapp',
      'free signal',
      'pump signal',
      'airdrop',
      'send usdt',
      'dm for vip',
      'double your',
    ];
    return spamSignals.any(hay.contains);
  }

  Iterable<MessageThread> get _visibleRequests {
    final privacy = PrivacyRepositoryImpl.instance.cachedSettings;
    return _requests.where((MessageThread t) {
      if (privacy.filterSpamRequests && isLikelySpamRequest(t)) {
        return false;
      }
      return true;
    });
  }

  List<MessageThread> get archivedThreads =>
      _threads.where((MessageThread t) => t.archived).toList()
        ..sort(_byPinnedThenRecency);

  List<MessageThread> get requests =>
      List<MessageThread>.unmodifiable(_visibleRequests.toList());

  /// Total unread across active threads + pending requests, for the nav badge.
  int get unreadCount =>
      threads.fold<int>(0, (int sum, MessageThread t) => sum + t.unread) +
      _visibleRequests.fold<int>(
        0,
        (int sum, MessageThread t) => sum + t.unread,
      );

  int get requestCount => _visibleRequests.length;

  bool isTyping(String threadId) => _typing.contains(threadId);

  MessageThread? threadById(String id) {
    for (final MessageThread t in _threads) {
      if (t.id == id) return t;
    }
    for (final MessageThread t in _requests) {
      if (t.id == id) return t;
    }
    return null;
  }

  List<ChatMessage> messagesFor(String threadId) =>
      List<ChatMessage>.unmodifiable(
        _messages[threadId] ?? const <ChatMessage>[],
      );

  String? pinnedMessageId(String threadId) => _pinnedMessages[threadId];

  ChatMessage? pinnedMessageFor(String threadId) {
    final String? msgId = _pinnedMessages[threadId];
    if (msgId == null) return null;
    final List<ChatMessage> list = messagesFor(threadId);
    return list.where((ChatMessage m) => m.id == msgId).firstOrNull;
  }

  void togglePinMessage(String threadId, String messageId) {
    if (_pinnedMessages[threadId] == messageId) {
      _pinnedMessages.remove(threadId);
    } else {
      _pinnedMessages[threadId] = messageId;
    }
    notifyListeners();
  }

  /// Current Writing Desk records the composer can attach. These come from the
  /// live link-graph snapshot instead of a static demo list, so deletes and
  /// visibility changes are reflected before a message is sent.
  List<AppLinkRef> get shareableRefs {
    final graph = AppLinkGraphService.instance.current;
    final refs = <AppLinkRef>[
      ...graph.options(AppLinkKind.note),
      ...graph.options(AppLinkKind.journal),
      ...graph.options(AppLinkKind.strategy),
    ];
    if (refs.isNotEmpty) return refs;
    return CustomerDataPolicy.allowDemo
        ? MessagesSeed.shareableRefs()
        : const <AppLinkRef>[];
  }

  /// Emoji offered in the composer's quick-reaction row.
  List<String> get quickReactions => MessagesSeed.quickReactions;

  /// Applies the inbox [filter] then a free-text [query] over title + preview.
  List<MessageThread> filtered(ThreadFilter filter, String query) {
    Iterable<MessageThread> base = switch (filter) {
      ThreadFilter.requests => _visibleRequests,
      _ => threads,
    };
    base = switch (filter) {
      ThreadFilter.unread => base.where((MessageThread t) => t.hasUnread),
      ThreadFilter.direct => base.where((MessageThread t) => !t.isGroup),
      ThreadFilter.groups => base.where((MessageThread t) => t.isGroup),
      _ => base,
    };
    final String q = query.trim().toLowerCase();
    if (q.isEmpty) return base.toList();
    return base
        .where(
          (MessageThread t) =>
              t.title.toLowerCase().contains(q) ||
              t.lastMessagePreview.toLowerCase().contains(q) ||
              t.peer.handle.toLowerCase().contains(q),
        )
        .toList();
  }

  int _byPinnedThenRecency(MessageThread a, MessageThread b) {
    if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
    return b.lastMessageAt.compareTo(a.lastMessageAt);
  }

  // ---------------------------------------------------------------------------
  // Mutations
  // ---------------------------------------------------------------------------

  Future<String> _createAttachmentSignedUrl(
    String storagePath, {
    int expiresInSeconds = signedUrlTtlSeconds,
  }) async {
    if (storageSignUrlOverride != null) {
      return storageSignUrlOverride!(
        bucket: chatAttachmentsBucket,
        path: storagePath,
        expiresInSeconds: expiresInSeconds,
      );
    }
    final client = SupabaseConfig.client;
    if (!_canUseSupabase || client == null) {
      throw StateError('Supabase is not configured to sign attachment URLs.');
    }
    if (storagePath.endsWith('.enc')) {
      final cacheKey = '${_resolveUserId()}:$storagePath';
      final cachedDataUri = _decryptedAttachmentDataByKey[cacheKey];
      if (cachedDataUri != null && cachedDataUri.isNotEmpty) {
        return cachedDataUri;
      }
      final bytes = await client.storage
          .from(chatAttachmentsBucket)
          .download(storagePath);
      final plaintext = await PrivateMessageService.instance.decrypt(
        utf8.decode(bytes),
        'file/$storagePath',
        storagePath.split('/')[1],
      );
      final data = jsonDecode(plaintext) as Map<String, dynamic>;
      final dataUri = 'data:${data['mime']};base64,${data['bytes']}';
      if (_decryptedAttachmentDataByKey.length >= 64) {
        _decryptedAttachmentDataByKey.clear();
      }
      _decryptedAttachmentDataByKey[cacheKey] = dataUri;
      return dataUri;
    }
    return client.storage
        .from(chatAttachmentsBucket)
        .createSignedUrl(storagePath, expiresInSeconds);
  }

  /// Resolves or refreshes a short-lived signed URL for [attachment] in
  /// `chat-attachments`, updating the in-memory message state when refreshed.
  Future<String?> resolveAttachmentUrl(
    MessageAttachment attachment, {
    String? threadId,
    String? uploaderId,
    bool forceRefresh = false,
  }) async {
    final currentUrl = attachment.url ?? attachment.thumbnailUrl;
    if (!forceRefresh &&
        currentUrl != null &&
        currentUrl.isNotEmpty &&
        currentUrl.startsWith('data:')) {
      return currentUrl;
    }

    final resolvedPath =
        attachment.storagePath ??
        _lastUploadedPathByUrl[currentUrl] ??
        normalizeLegacyChatStoragePath(
          currentUrl,
          fallbackThreadId: threadId,
          fallbackUploaderId: uploaderId ?? _resolveUserId(),
        );

    if (!forceRefresh &&
        currentUrl != null &&
        currentUrl.isNotEmpty &&
        !attachment.isSignedUrlExpired &&
        (currentUrl.startsWith('http://') ||
            currentUrl.startsWith('https://')) &&
        !currentUrl.contains('/community-attachments/')) {
      return currentUrl;
    }

    if (resolvedPath == null || resolvedPath.isEmpty) {
      return currentUrl;
    }

    if (threadId != null &&
        threadId.isNotEmpty &&
        !isValidChatStoragePath(resolvedPath, expectedThreadId: threadId)) {
      throw StateError(
        'Attachment storage path does not belong to thread $threadId.',
      );
    }

    final signedUrl = await _createAttachmentSignedUrl(resolvedPath);
    final expiresAt = DateTime.now().add(
      const Duration(seconds: signedUrlTtlSeconds),
    );
    _lastUploadedPathByUrl[signedUrl] = resolvedPath;

    // Update cached message attachment with the refreshed signed URL
    for (final entry in _messages.entries) {
      if (threadId != null && entry.key != threadId) continue;
      final list = entry.value;
      for (var i = 0; i < list.length; i++) {
        final msg = list[i];
        if (msg.attachment?.id == attachment.id) {
          list[i] = msg.copyWith(
            attachment: msg.attachment!.copyWith(
              url: signedUrl,
              thumbnailUrl: signedUrl,
              storagePath: resolvedPath,
              signedUrlExpiresAt: expiresAt,
            ),
          );
          notifyListeners();
          break;
        }
      }
    }
    return signedUrl;
  }

  /// Sends a message and awaits persistence when backed by Supabase or a test
  /// persistence override. Throws on persistence failure after cleaning up any
  /// optimistic message and orphaned private storage object.
  Future<ChatMessage> sendMessageAsync(
    String threadId, {
    String body = '',
    MessageAttachment? attachment,
    AppLinkRef? sharedRef,
    String? replyToId,
    String? senderIdOverride,
  }) async {
    _requireAccess();
    if (!_canUseSupabase &&
        !CustomerDataPolicy.allowDemo &&
        messagePersistOverride == null) {
      throw StateError('Connect and sign in before sending messages.');
    }
    if (body.trim().isEmpty && attachment == null && sharedRef == null) {
      throw ArgumentError('Message must have text, attachment, or sharedRef.');
    }
    final currentUserId = senderIdOverride ?? _resolveUserId();
    String? resolvedStoragePath;
    if (attachment != null) {
      resolvedStoragePath =
          attachment.storagePath ??
          _lastUploadedPathByUrl[attachment.url] ??
          normalizeLegacyChatStoragePath(
            attachment.url,
            fallbackThreadId: threadId,
            fallbackUploaderId: currentUserId,
          );
      if (resolvedStoragePath != null &&
          !isValidChatStoragePath(
            resolvedStoragePath,
            expectedThreadId: threadId,
            expectedUploaderId: currentUserId.isNotEmpty ? currentUserId : null,
          )) {
        throw StateError(
          'Attachment storage path does not match the active thread and uploader.',
        );
      }
      if (resolvedStoragePath != null &&
          attachment.storagePath != resolvedStoragePath) {
        attachment = attachment.copyWith(storagePath: resolvedStoragePath);
      }
    }

    final msgId = _canUseSupabase
        ? const Uuid().v4()
        : 'msg_${DateTime.now().microsecondsSinceEpoch}';
    final ChatMessage message = ChatMessage(
      id: msgId,
      threadId: threadId,
      body: body.trim(),
      fromMe: true,
      sentAt: DateTime.now(),
      status: MessageStatus.sending,
      attachment: attachment,
      sharedRef: sharedRef,
      replyToId: replyToId,
    );
    _messages.putIfAbsent(threadId, () => <ChatMessage>[]).add(message);
    _touchThread(
      threadId,
      preview: _previewFor(message),
      fromMe: true,
      status: MessageStatus.sending,
      clearDraft: true,
    );
    notifyListeners();

    if (messagePersistOverride != null) {
      try {
        await messagePersistOverride!(
          message: message,
          uploaderId: currentUserId,
          storagePath: resolvedStoragePath,
        );
        _setStatus(threadId, message.id, MessageStatus.sent);
      } catch (e) {
        _messages[threadId]?.removeWhere((m) => m.id == message.id);
        if (resolvedStoragePath != null && storageRemoveOverride != null) {
          try {
            await storageRemoveOverride!(
              bucket: chatAttachmentsBucket,
              paths: <String>[resolvedStoragePath],
            );
          } catch (_) {}
        }
        notifyListeners();
        rethrow;
      }
    } else if (_canUseSupabase) {
      final client = SupabaseConfig.client;
      if (client == null) {
        _messages[threadId]?.removeWhere((m) => m.id == message.id);
        notifyListeners();
        throw StateError('Supabase client is not initialized.');
      }
      final pendingCreate = _pendingThreadCreations[threadId];
      if (pendingCreate != null) {
        await pendingCreate;
      }
      try {
        final encrypted = await PrivateMessageService.instance.encryptChat(
          encodePrivateChat(message),
          threadId,
          message.id,
        );
        await client.from('chat_messages').insert({
          'id': message.id,
          'thread_id': _isUuid(threadId) ? threadId : null,
          'sender_id': currentUserId,
          'body': encrypted,
          'reply_to_id':
              message.replyToId != null && _isUuid(message.replyToId!)
              ? message.replyToId
              : null,
          'system_notice': false,
          'status': 'sent',
          'created_at': message.sentAt.toIso8601String(),
        });
        if (_isUuid(threadId)) {
          // Database trigger admin_refresh_chat_preview already updates
          // chat_threads.last_message_preview & last_message_at on insert, so
          // avoid issuing a redundant client-side UPDATE write.
          // Also push low-latency broadcast payload over the thread channel so
          // open peers receive the new ciphertext instantaneously.
          if (_activeThreadChannel != null &&
              _activeThreadChannelId == threadId) {
            unawaited(
              _activeThreadChannel!
                  .sendBroadcastMessage(
                    event: 'chat_msg',
                    payload: <String, dynamic>{
                      'id': message.id,
                      'thread_id': threadId,
                      'sender_id': currentUserId,
                      'body': encrypted,
                      'reply_to_id': message.replyToId,
                      'system_notice': false,
                      'created_at': message.sentAt.toIso8601String(),
                    },
                  )
                  .then<void>((_) {}, onError: (_) {}),
            );
          }
        }
        _encryptedMessageCache[message.id] = (
          rawBody: encrypted,
          senderId: currentUserId,
          context: 'chat/$threadId/${message.id}',
        );
        _setStatus(threadId, message.id, MessageStatus.sent);
        _schedulePersistCache();
      } catch (e) {
        // If this message carries an attachment, never fall back to the legacy
        // text-only `messages` table or leave a broken attachment message.
        if (attachment != null) {
          _messages[threadId]?.removeWhere((m) => m.id == message.id);
          try {
            await client.from('chat_messages').delete().eq('id', message.id);
          } catch (_) {}
          if (resolvedStoragePath != null) {
            try {
              await client.storage.from(chatAttachmentsBucket).remove(<String>[
                resolvedStoragePath,
              ]);
            } catch (_) {}
          }
          notifyListeners();
          rethrow;
        }
        _setStatus(threadId, message.id, MessageStatus.failed);
        // Never downgrade to the legacy plaintext transport on any failure.
        rethrow;
      }
    } else {
      // Simulated transport: sending → sent → delivered, then a peer reply.
      _after(const Duration(milliseconds: 350), () {
        _setStatus(threadId, message.id, MessageStatus.sent);
      });
      _after(const Duration(milliseconds: 900), () {
        _setStatus(threadId, message.id, MessageStatus.delivered);
      });

      final MessageThread? thread = threadById(threadId);
      if (thread != null && !thread.isGroup && !thread.isRequest) {
        _simulatePeerReply(threadId);
      }
    }

    final Set<String> linkedTickers = <String>{
      if (sharedRef != null && sharedRef.kind == AppLinkKind.ticker)
        sharedRef.id,
      ...EntityTickerLinksRepository.extractTickers(body),
    };
    if (!_canUseSupabase && linkedTickers.isNotEmpty) {
      unawaited(
        EntityTickerLinksRepository.instance.recordLinks(
          entityType: 'message',
          entityId: message.id,
          tickers: linkedTickers,
          contextSource: sharedRef?.kind == AppLinkKind.ticker
              ? 'shared_ref'
              : 'inline',
        ),
      );
    }
    return message;
  }

  /// Sends a message. Optimistically appended as [MessageStatus.sending], then
  /// advanced to delivered/read; a peer auto-reply follows on direct threads.
  ///
  /// @backend POST /threads/{id}/messages then stream status + inbound replies.
  void sendMessage(
    String threadId, {
    String body = '',
    MessageAttachment? attachment,
    AppLinkRef? sharedRef,
    String? replyToId,
  }) {
    if (!_accessEnabled) return;
    if (body.trim().isEmpty && attachment == null && sharedRef == null) return;
    unawaited(
      sendMessageAsync(
        threadId,
        body: body,
        attachment: attachment,
        sharedRef: sharedRef,
        replyToId: replyToId,
      ).catchError((Object e) {
        debugPrint('[MessagesRepository] sendMessage error: $e');
        return ChatMessage(
          id: 'err',
          threadId: threadId,
          body: body,
          fromMe: true,
          sentAt: DateTime.now(),
          status: MessageStatus.failed,
        );
      }),
    );
  }

  /// Convenience wrapper used by the share-to-conversation flow.
  ///
  /// @backend POST /threads/{id}/messages with an entity reference payload.
  void sendSharedRef(String threadId, AppLinkRef ref, {String note = ''}) =>
      sendMessage(threadId, body: note, sharedRef: ref);

  /// Marks every message in a thread read and clears its unread badge.
  ///
  /// @backend POST /threads/{id}/read { upTo: `messageId` }.
  void markThreadRead(String threadId) {
    final int idx = _threads.indexWhere((MessageThread t) => t.id == threadId);
    final int reqIdx = idx == -1
        ? _requests.indexWhere((MessageThread t) => t.id == threadId)
        : -1;
    if (idx != -1) {
      if (_threads[idx].unread == 0) return;
      _threads[idx] = _threads[idx].copyWith(unread: 0);
    } else if (reqIdx != -1) {
      if (_requests[reqIdx].unread == 0) return;
      _requests[reqIdx] = _requests[reqIdx].copyWith(unread: 0);
    } else {
      return;
    }
    _schedulePersistCache();
    notifyListeners();
    if (!PrivacyRepositoryImpl.instance.cachedSettings.showReadReceipts) {
      return;
    }
    final client = SupabaseConfig.client;
    final currentUserId = _resolveUserId();
    if (_canUseSupabase &&
        client != null &&
        currentUserId.isNotEmpty &&
        _isUuid(threadId) &&
        _isUuid(currentUserId)) {
      unawaited(
        client
            .from('chat_participants')
            .update({'last_read_at': DateTime.now().toUtc().toIso8601String()})
            .eq('thread_id', threadId)
            .eq('user_id', currentUserId)
            .then<void>((_) {}, onError: (Object _) {}),
      );
    }
  }

  /// Uploads a chat attachment to the private `chat-attachments` bucket under
  /// `<thread_id>/<uploader_id>/<generated_filename>` with `upsert: false`,
  /// returning the short-lived signed URL, stable `storagePath`, and expiry.
  Future<({String url, String storagePath, DateTime expiresAt})>
  uploadChatAttachment({
    required String threadId,
    required Uint8List bytes,
    required String filename,
    String? uploaderId,
  }) async {
    final cleanThreadId = threadId.trim();
    if (cleanThreadId.isEmpty || cleanThreadId.contains('/')) {
      throw ArgumentError(
        'Valid threadId is required to upload an attachment.',
      );
    }

    if (_canUseSupabase || storageUploadOverride != null) {
      final String? detectedRawMime =
          AttachmentCompressionService.detectImageMime(bytes);
      final String? hintedMime =
          filename.startsWith('voice_') && filename.endsWith('.webm')
          ? 'audio/webm'
          : detectedRawMime;
      CompressedAttachment compressed;
      try {
        compressed = await AttachmentCompressionService.compressAttachment(
          bytes: bytes,
          filename: filename,
          mimeType: hintedMime,
        );
      } catch (compressError) {
        debugPrint(
          '[MessagesRepository] Compression fallback to original: $compressError',
        );
        if (bytes.length > 10 * 1024 * 1024) rethrow;
        compressed = CompressedAttachment(
          bytes: bytes,
          filename: filename,
          mimeType: hintedMime ?? 'application/octet-stream',
          isImage: detectedRawMime != null,
          originalByteSize: bytes.length,
          compressedByteSize: bytes.length,
        );
      }

      final ext = compressed.filename.contains('.')
          ? compressed.filename.split('.').last.toLowerCase().trim()
          : 'webp';
      final actor =
          (uploaderId ??
                  SupabaseConfig.client?.auth.currentUser?.id ??
                  _resolveUserId())
              .trim();
      if (actor.isEmpty) {
        throw StateError('Sign in required to upload an attachment.');
      }

      final storagePath =
          '$cleanThreadId/$actor/${const Uuid().v4()}.${storageUploadOverride == null ? 'enc' : ext}';
      if (!isValidChatStoragePath(
        storagePath,
        expectedThreadId: cleanThreadId,
        expectedUploaderId: actor,
      )) {
        throw StateError('Generated invalid chat attachment storage path.');
      }

      final pendingThread = _pendingThreadCreations[cleanThreadId];
      if (pendingThread != null) await pendingThread;
      if (storageUploadOverride != null) {
        await storageUploadOverride!(
          bucket: chatAttachmentsBucket,
          path: storagePath,
          bytes: compressed.bytes,
          contentType: compressed.mimeType,
          upsert: false,
        );
      } else {
        final client = SupabaseConfig.client!;
        await client.storage
            .from(chatAttachmentsBucket)
            .uploadBinary(
              storagePath,
              Uint8List.fromList(
                utf8.encode(
                  await PrivateMessageService.instance.encrypt(
                    jsonEncode({
                      'bytes': base64Encode(compressed.bytes),
                      'mime': compressed.mimeType,
                    }),
                    'file/$storagePath',
                    await PrivateMessageService.instance.participants(
                      cleanThreadId,
                    ),
                  ),
                ),
              ),
              fileOptions: FileOptions(
                contentType: 'application/octet-stream',
                cacheControl:
                    SupabaseStorageEgress.chatAttachments.uploadCacheControl,
                upsert: false,
              ),
            );
        if (_decryptedAttachmentDataByKey.length >= 64) {
          _decryptedAttachmentDataByKey.clear();
        }
        _decryptedAttachmentDataByKey['$actor:$storagePath'] =
            'data:${compressed.mimeType};base64,${base64Encode(compressed.bytes)}';
      }

      final signedUrl = await _createAttachmentSignedUrl(
        storagePath,
        expiresInSeconds: signedUrlTtlSeconds,
      );
      final expiresAt = DateTime.now().add(
        const Duration(seconds: signedUrlTtlSeconds),
      );
      _lastUploadedPathByUrl[signedUrl] = storagePath;
      return (url: signedUrl, storagePath: storagePath, expiresAt: expiresAt);
    }

    final ext = filename.contains('.')
        ? filename.split('.').last.toLowerCase().trim()
        : 'png';
    final mimeType = ext == 'png'
        ? 'image/png'
        : (ext == 'jpg' || ext == 'jpeg')
        ? 'image/jpeg'
        : ext == 'pdf'
        ? 'application/pdf'
        : ext == 'webm'
        ? 'audio/webm'
        : (ext == 'm4a' || ext == 'mp4')
        ? 'audio/mp4'
        : (ext == 'mp3' || ext == 'wav')
        ? 'audio/$ext'
        : 'application/octet-stream';
    final dataUrl = 'data:$mimeType;base64,${base64Encode(bytes)}';
    final actor = (uploaderId ?? _resolveUserId()).trim();
    final localPath =
        '$cleanThreadId/${actor.isNotEmpty ? actor : 'local_user'}/${const Uuid().v4()}.$ext';
    final expiresAt = DateTime.now().add(
      const Duration(seconds: signedUrlTtlSeconds),
    );
    _lastUploadedPathByUrl[dataUrl] = localPath;
    return (url: dataUrl, storagePath: localPath, expiresAt: expiresAt);
  }

  /// Uploads an attachment to the private `chat-attachments` bucket and returns
  /// a short-lived signed URL (or data URI when running offline in tests).
  Future<String> uploadAttachment({
    required String threadId,
    required Uint8List bytes,
    required String filename,
    String? uploaderId,
  }) async {
    final uploaded = await uploadChatAttachment(
      threadId: threadId,
      bytes: bytes,
      filename: filename,
      uploaderId: uploaderId,
    );
    return uploaded.url;
  }

  /// Toggles a per-message emoji reaction for the signed-in trader.
  ///
  /// @backend PUT/DELETE /messages/{id}/reactions/{emoji}.
  void toggleReaction(String threadId, String messageId, String emoji) {
    final List<ChatMessage>? list = _messages[threadId];
    if (list == null) return;
    final int i = list.indexWhere((ChatMessage m) => m.id == messageId);
    if (i == -1) return;
    final ChatMessage m = list[i];
    final Map<String, int> counts = Map<String, int>.of(m.reactions);
    final Set<String> mine = Set<String>.of(m.myReactions);
    final wasMine = mine.contains(emoji);
    if (wasMine) {
      mine.remove(emoji);
      final int next = (counts[emoji] ?? 1) - 1;
      if (next <= 0) {
        counts.remove(emoji);
      } else {
        counts[emoji] = next;
      }
    } else {
      mine.add(emoji);
      counts[emoji] = (counts[emoji] ?? 0) + 1;
    }
    list[i] = m.copyWith(reactions: counts, myReactions: mine);
    notifyListeners();

    if (_canUseSupabase && _isUuid(messageId)) {
      unawaited(() async {
        try {
          final client = SupabaseConfig.client!;
          final currentUserId = _resolveUserId();
          if (!wasMine) {
            await client.from('chat_reactions').insert({
              'message_id': messageId,
              'user_id': currentUserId,
              'emoji': emoji,
            });
          } else {
            await client
                .from('chat_reactions')
                .delete()
                .eq('message_id', messageId)
                .eq('user_id', currentUserId)
                .eq('emoji', emoji);
          }
        } catch (e) {
          debugPrint('[MessagesRepository] toggleReaction Supabase error: $e');
        }
      }());
    }
  }

  /// Edits the body of an existing message.
  ///
  /// @backend PATCH /messages/{id} { body }.
  void editMessage(String threadId, String messageId, String newBody) {
    final List<ChatMessage>? list = _messages[threadId];
    if (list == null) return;
    final int i = list.indexWhere((ChatMessage m) => m.id == messageId);
    if (i == -1) return;
    final ChatMessage m = list[i];
    final String clean = newBody.trim();
    if (clean.isEmpty || clean == m.body) return;
    list[i] = m.copyWith(body: clean, edited: true);
    if (i == list.length - 1) {
      _touchThread(
        threadId,
        preview: clean,
        fromMe: m.fromMe,
        status: m.status,
        at: m.sentAt,
      );
    }
    notifyListeners();

    if (_canUseSupabase && _isUuid(messageId)) {
      unawaited(() async {
        try {
          final client = SupabaseConfig.client!;
          await client
              .from('chat_messages')
              .update({
                'body': await PrivateMessageService.instance.encryptChat(
                  encodePrivateChat(m.copyWith(body: clean)),
                  threadId,
                  messageId,
                ),
                'updated_at': DateTime.now().toIso8601String(),
              })
              .eq('id', messageId);
        } catch (e) {
          final currentList = _messages[threadId];
          if (currentList != null) {
            final currentIndex = currentList.indexWhere(
              (ChatMessage msg) => msg.id == messageId,
            );
            if (currentIndex != -1) {
              currentList[currentIndex] = m;
              if (currentIndex == currentList.length - 1) {
                _touchThread(
                  threadId,
                  preview: m.body,
                  fromMe: m.fromMe,
                  status: m.status,
                  at: m.sentAt,
                );
              }
            }
          }
          notifyListeners();
        }
      }());
    }

    final Set<String> linkedTickers = <String>{
      if (m.sharedRef != null && m.sharedRef!.kind == AppLinkKind.ticker)
        m.sharedRef!.id,
      ...EntityTickerLinksRepository.extractTickers(clean),
    };
    if (!_canUseSupabase && linkedTickers.isNotEmpty) {
      unawaited(
        EntityTickerLinksRepository.instance.recordLinks(
          entityType: 'message',
          entityId: messageId,
          tickers: linkedTickers,
        ),
      );
    } else {
      unawaited(
        EntityTickerLinksRepository.instance.removeLinks(
          entityType: 'message',
          entityId: messageId,
        ),
      );
    }
  }

  /// Removes a message the trader sent.
  ///
  /// @backend DELETE /messages/{id}.
  void deleteMessage(String threadId, String messageId) {
    final List<ChatMessage>? list = _messages[threadId];
    if (list == null) return;
    list.removeWhere((ChatMessage m) => m.id == messageId);
    final ChatMessage? last = list.isEmpty ? null : list.last;
    if (last != null) {
      _touchThread(
        threadId,
        preview: _previewFor(last),
        fromMe: last.fromMe,
        status: last.status,
        at: last.sentAt,
      );
    }
    notifyListeners();

    if (_canUseSupabase && _isUuid(messageId)) {
      unawaited(() async {
        try {
          final client = SupabaseConfig.client!;
          await client.from('chat_messages').delete().eq('id', messageId);
        } catch (e) {
          debugPrint('[MessagesRepository] deleteMessage Supabase error: $e');
        }
      }());
    }

    unawaited(
      EntityTickerLinksRepository.instance.removeLinks(
        entityType: 'message',
        entityId: messageId,
      ),
    );
  }

  final Set<String> _restrictedTraders = <String>{};

  /// Returns whether [peer] only accepts messages from invited accounts.
  bool isMessagingRestricted(AppTrader peer) {
    if (_restrictedTraders.contains(peer.id.toLowerCase()) ||
        _restrictedTraders.contains(peer.handle.toLowerCase())) {
      return true;
    }
    if (peer.handle.toLowerCase().contains('private') ||
        peer.handle.toLowerCase().contains('invited_only')) {
      return true;
    }
    return false;
  }

  /// Sets whether direct messages to [traderIdOrHandle] are restricted to invited users only.
  void setTraderMessagingRestricted(String traderIdOrHandle, bool restricted) {
    if (restricted) {
      _restrictedTraders.add(traderIdOrHandle.toLowerCase());
    } else {
      _restrictedTraders.remove(traderIdOrHandle.toLowerCase());
    }
    notifyListeners();
  }

  /// Starts (or reopens) a direct thread with [peer] and returns its id.
  ///
  /// @backend POST /threads { participantId }.
  String startConversation(AppTrader peer, {bool isRequest = false}) {
    _requireAccess();
    final String normalizedHandle = peer.handle.toLowerCase().trim();
    bool matchesPeer(MessageThread t) =>
        !t.isGroup &&
        (t.peer.id == peer.id ||
            (normalizedHandle.isNotEmpty &&
                t.peer.handle.toLowerCase().trim() == normalizedHandle));

    final int existing = _threads.indexWhere(matchesPeer);
    if (existing != -1) {
      if (_threads[existing].archived) {
        _threads[existing] = _threads[existing].copyWith(archived: false);
        notifyListeners();
      }
      return _threads[existing].id;
    }

    final int existingReq = _requests.indexWhere(matchesPeer);
    if (existingReq != -1) {
      return _requests[existingReq].id;
    }

    final String id = _canUseSupabase
        ? const Uuid().v4()
        : 'thread_new_${DateTime.now().millisecondsSinceEpoch}';

    final thread = MessageThread(
      id: id,
      peer: peer,
      presence: MessagePresence.online,
      lastMessagePreview: isRequest
          ? '${peer.displayName ?? peer.handle} sent you a message request'
          : 'Say hi to ${peer.displayName ?? peer.handle} 👋',
      lastMessageAt: DateTime.now(),
      isRequest: isRequest,
    );

    if (isRequest) {
      _requests.insert(0, thread);
    } else {
      _threads.insert(0, thread);
    }
    _messages[id] = <ChatMessage>[];
    notifyListeners();

    if (_canUseSupabase) {
      final Future<void> createFuture = (() async {
        try {
          final client = SupabaseConfig.client!;
          final currentUserId = _resolveUserId();
          await client.from('chat_threads').insert({
            'id': id,
            'type': 'direct',
            'title': peer.displayName ?? peer.handle,
            'created_by': currentUserId,
            'last_message_preview': isRequest
                ? 'Message request'
                : 'Conversation started',
            'is_request': isRequest,
          });
          await client.from('chat_participants').insert([
            {'thread_id': id, 'user_id': currentUserId, 'role': 'admin'},
            if (_isUuid(peer.id))
              {'thread_id': id, 'user_id': peer.id, 'role': 'member'},
          ]);
        } catch (e) {
          debugPrint(
            '[MessagesRepository] startConversation Supabase error: $e',
          );
        }
      })();
      _pendingThreadCreations[id] = createFuture;
      unawaited(
        createFuture.whenComplete(() {
          _pendingThreadCreations.remove(id);
        }),
      );
    }

    return id;
  }

  /// Starts or opens a group conversation with multiple [participants].
  ///
  /// @backend POST /threads/group { title, participantIds }
  String startGroupConversation({
    required String title,
    required List<AppTrader> participants,
  }) {
    _requireAccess();
    final String id = _canUseSupabase
        ? const Uuid().v4()
        : 'thread_grp_${DateTime.now().millisecondsSinceEpoch}';
    final AppTrader dummyPeer = participants.isNotEmpty
        ? participants.first
        : const AppTrader(id: 'group', handle: 'group', displayName: 'Group');
    final MessageThread thread = MessageThread(
      id: id,
      peer: dummyPeer,
      groupTitle: title,
      isGroup: true,
      participants: participants,
      lastMessagePreview: 'Group created with ${participants.length} traders',
      lastMessageAt: DateTime.now(),
    );
    _threads.insert(0, thread);
    _messages[id] = <ChatMessage>[
      ChatMessage(
        id: 'msg_${DateTime.now().microsecondsSinceEpoch}',
        threadId: id,
        body: 'You created group "$title" with ${participants.length} members.',
        fromMe: true,
        sentAt: DateTime.now(),
        systemNotice: true,
      ),
    ];
    notifyListeners();

    if (_canUseSupabase) {
      final Future<void> createFuture = () async {
        try {
          final client = SupabaseConfig.client!;
          final currentUserId = _resolveUserId();
          await client.from('chat_threads').insert({
            'id': id,
            'type': 'group',
            'title': title,
            'created_by': currentUserId,
            'last_message_preview':
                'Group created with ${participants.length} traders',
          });
          final participantRows = [
            {'thread_id': id, 'user_id': currentUserId, 'role': 'admin'},
            for (final p in participants)
              if (_isUuid(p.id))
                {'thread_id': id, 'user_id': p.id, 'role': 'member'},
          ];
          await client.from('chat_participants').insert(participantRows);
          PrivateMessageService.instance.invalidateThreadParticipants(id);
        } catch (e) {
          debugPrint(
            '[MessagesRepository] startGroupConversation Supabase error: $e',
          );
        }
      }();
      _pendingThreadCreations[id] = createFuture;
      unawaited(
        createFuture.whenComplete(() {
          if (identical(_pendingThreadCreations[id], createFuture)) {
            _pendingThreadCreations.remove(id);
          }
        }),
      );
    }

    return id;
  }

  /// @backend PATCH /threads/{id} { pinned }.
  void togglePin(String threadId) {
    _mutateThread(threadId, (MessageThread t) => t.copyWith(pinned: !t.pinned));
    if (_canUseSupabase && _isUuid(threadId)) {
      final t = threadById(threadId);
      if (t != null) {
        unawaited(
          SupabaseConfig.client!
              .from('chat_threads')
              .update({'is_pinned': t.pinned})
              .eq('id', threadId)
              .catchError((e) {
                debugPrint('[MessagesRepository] togglePin error: $e');
              }),
        );
      }
    }
  }

  /// @backend PATCH /threads/{id} { muted }.
  void toggleMute(String threadId) {
    final current = threadById(threadId);
    final willMute = !(current?.muted ?? false);
    setMuteUntil(
      threadId,
      willMute
          ? DateTime.now().toUtc().add(const Duration(days: 3650))
          : null,
    );
  }

  /// Persists per-thread mute duration on `chat_participants.muted_until`
  /// (falling back cleanly to local thread state when offline or on legacy DB).
  void setMuteUntil(String threadId, DateTime? mutedUntilUtc) {
    final bool isMuted =
        mutedUntilUtc != null &&
        mutedUntilUtc.toUtc().isAfter(DateTime.now().toUtc());
    _mutateThread(threadId, (MessageThread t) => t.copyWith(muted: isMuted));
    if (_canUseSupabase && _isUuid(threadId)) {
      final client = SupabaseConfig.client!;
      final uid = client.auth.currentUser?.id;
      if (uid != null && uid.isNotEmpty) {
        unawaited(
          client
              .from('chat_participants')
              .update(<String, dynamic>{
                'muted_until': isMuted
                    ? mutedUntilUtc.toUtc().toIso8601String()
                    : null,
              })
              .eq('thread_id', threadId)
              .eq('user_id', uid)
              .catchError((Object e) {
                debugPrint('[MessagesRepository] setMuteUntil error: $e');
              }),
        );
      }
    }
  }

  /// @backend PATCH /threads/{id} { archived }.
  void toggleArchive(String threadId) {
    _mutateThread(
      threadId,
      (MessageThread t) => t.copyWith(archived: !t.archived),
    );
    if (_canUseSupabase && _isUuid(threadId)) {
      final t = threadById(threadId);
      if (t != null) {
        unawaited(
          SupabaseConfig.client!
              .from('chat_threads')
              .update({'is_archived': t.archived})
              .eq('id', threadId)
              .catchError((e) {
                debugPrint('[MessagesRepository] toggleArchive error: $e');
              }),
        );
      }
    }
  }

  /// Accepts a message request, promoting it into the main inbox.
  ///
  /// @backend POST /requests/{id}/accept.
  String acceptRequest(String requestId) {
    final int i = _requests.indexWhere((MessageThread t) => t.id == requestId);
    if (i == -1) return requestId;
    final MessageThread promoted = _requests
        .removeAt(i)
        .copyWith(isRequest: false, unread: 0);
    _threads.insert(0, promoted);
    // Fold in a system notice so the transition is visible in the thread.
    _messages
        .putIfAbsent(promoted.id, () => <ChatMessage>[])
        .add(
          ChatMessage(
            id: '${promoted.id}_sys',
            threadId: promoted.id,
            body: 'You accepted the message request.',
            fromMe: false,
            sentAt: DateTime.now(),
            systemNotice: true,
          ),
        );
    notifyListeners();

    if (_canUseSupabase && _isUuid(requestId)) {
      unawaited(
        SupabaseConfig.client!
            .from('chat_threads')
            .update({'is_request': false})
            .eq('id', requestId)
            .catchError((e) {
              debugPrint('[MessagesRepository] acceptRequest error: $e');
            }),
      );
    }

    return promoted.id;
  }

  /// @backend POST /requests/{id}/decline.
  void declineRequest(String requestId) {
    _requests.removeWhere((MessageThread t) => t.id == requestId);
    notifyListeners();

    if (_canUseSupabase && _isUuid(requestId)) {
      unawaited(
        SupabaseConfig.client!
            .from('chat_threads')
            .delete()
            .eq('id', requestId)
            .catchError((e) {
              debugPrint('[MessagesRepository] declineRequest error: $e');
            }),
      );
    }
  }

  /// @backend DELETE /requests.
  void declineAllRequests() {
    final List<String> requestIds = _requests
        .map((MessageThread t) => t.id)
        .where(_isUuid)
        .toList(growable: false);
    _requests.clear();
    _schedulePersistCache();
    notifyListeners();
    if (_canUseSupabase && requestIds.isNotEmpty) {
      unawaited(
        SupabaseConfig.client!
            .from('chat_threads')
            .delete()
            .inFilter('id', requestIds)
            .catchError((Object e) {
              debugPrint('[MessagesRepository] declineAllRequests error: $e');
            }),
      );
    }
  }

  /// Deletes a conversation thread completely.
  ///
  /// @backend DELETE /threads/{id}.
  void deleteThread(String threadId) {
    _threads.removeWhere((MessageThread t) => t.id == threadId);
    _requests.removeWhere((MessageThread t) => t.id == threadId);
    _messages.remove(threadId);
    notifyListeners();

    if (_canUseSupabase && _isUuid(threadId)) {
      unawaited(
        SupabaseConfig.client!
            .from('chat_threads')
            .delete()
            .eq('id', threadId)
            .catchError((e) {
              debugPrint('[MessagesRepository] deleteThread error: $e');
            }),
      );
    }
  }

  /// Clears all messages in a conversation without removing the thread.
  ///
  /// @backend DELETE /threads/{id}/messages.
  void clearThreadMessages(String threadId) {
    _messages[threadId]?.clear();
    _touchThread(
      threadId,
      preview: 'No messages',
      fromMe: false,
      status: MessageStatus.read,
      clearDraft: true,
    );
    notifyListeners();

    if (_canUseSupabase && _isUuid(threadId)) {
      unawaited(
        SupabaseConfig.client!
            .from('chat_messages')
            .delete()
            .eq('thread_id', threadId)
            .catchError((e) {
              debugPrint('[MessagesRepository] clearThreadMessages error: $e');
            }),
      );
    }
  }

  /// Renames a group conversation.
  ///
  /// @backend PATCH /threads/{id} { groupTitle }.
  void renameGroup(String threadId, String newTitle) {
    final String clean = newTitle.trim();
    if (clean.isEmpty) return;
    final String? previousTitle = threadById(threadId)?.groupTitle;
    _mutateThread(threadId, (MessageThread t) => t.copyWith(groupTitle: clean));
    _messages
        .putIfAbsent(threadId, () => <ChatMessage>[])
        .add(
          ChatMessage(
            id: 'msg_${DateTime.now().microsecondsSinceEpoch}',
            threadId: threadId,
            body: 'Group name changed to "$clean".',
            fromMe: true,
            sentAt: DateTime.now(),
            systemNotice: true,
          ),
        );
    _schedulePersistCache();
    notifyListeners();
    if (_canUseSupabase && _isUuid(threadId)) {
      unawaited(
        SupabaseConfig.client!
            .from('chat_threads')
            .update({'title': clean})
            .eq('id', threadId)
            .catchError((Object e) {
              debugPrint('[MessagesRepository] renameGroup error: $e');
              if (previousTitle != null) {
                _mutateThread(
                  threadId,
                  (MessageThread t) => t.copyWith(groupTitle: previousTitle),
                );
              }
            }),
      );
    }
  }

  /// Adds a participant to a group conversation.
  ///
  /// @backend POST /threads/{id}/participants { traderId }.
  void addParticipant(String threadId, AppTrader trader) {
    final int idx = _threads.indexWhere((MessageThread t) => t.id == threadId);
    if (idx == -1) return;
    final MessageThread thread = _threads[idx];
    if (thread.participants.any((AppTrader p) => p.id == trader.id)) return;
    final List<AppTrader> updated = <AppTrader>[...thread.participants, trader];
    _threads[idx] = MessageThread(
      id: thread.id,
      peer: thread.peer,
      participants: updated,
      isGroup: thread.isGroup,
      groupTitle: thread.groupTitle,
      groupAvatarUrl: thread.groupAvatarUrl,
      presence: thread.presence,
      lastMessagePreview:
          '${trader.displayName ?? trader.handle} joined the group',
      lastMessageAt: DateTime.now(),
      unread: thread.unread,
      pinned: thread.pinned,
      muted: thread.muted,
      archived: thread.archived,
      isRequest: thread.isRequest,
      draft: thread.draft,
      typing: thread.typing,
      lastFromMe: true,
      lastStatus: MessageStatus.sent,
    );
    _messages
        .putIfAbsent(threadId, () => <ChatMessage>[])
        .add(
          ChatMessage(
            id: 'msg_${DateTime.now().microsecondsSinceEpoch}',
            threadId: threadId,
            body: '${trader.displayName ?? trader.handle} joined the group.',
            fromMe: true,
            sentAt: DateTime.now(),
            systemNotice: true,
          ),
        );
    PrivateMessageService.instance.invalidateThreadParticipants(threadId);
    _schedulePersistCache();
    notifyListeners();

    if (_canUseSupabase && _isUuid(threadId) && _isUuid(trader.id)) {
      unawaited(() async {
        try {
          await _pendingThreadCreations[threadId];
          await SupabaseConfig.client!.from('chat_participants').upsert({
            'thread_id': threadId,
            'user_id': trader.id,
            'role': 'member',
          }, onConflict: 'thread_id,user_id');
          PrivateMessageService.instance.invalidateThreadParticipants(threadId);
        } catch (e) {
          debugPrint('[MessagesRepository] addParticipant error: $e');
          final curIdx = _threads.indexWhere((t) => t.id == threadId);
          if (curIdx != -1) {
            _threads[curIdx] = thread;
            _schedulePersistCache();
            notifyListeners();
          }
        }
      }());
    }
  }

  /// Removes a participant from a group conversation.
  ///
  /// @backend DELETE /threads/{id}/participants/{traderId}.
  void removeParticipant(String threadId, String traderId) {
    final int idx = _threads.indexWhere((MessageThread t) => t.id == threadId);
    if (idx == -1) return;
    final MessageThread thread = _threads[idx];
    AppTrader? removed;
    for (final AppTrader p in thread.participants) {
      if (p.id == traderId) {
        removed = p;
        break;
      }
    }
    final List<AppTrader> updated = thread.participants
        .where((AppTrader p) => p.id != traderId)
        .toList();
    _threads[idx] = MessageThread(
      id: thread.id,
      peer: thread.peer,
      participants: updated,
      isGroup: thread.isGroup,
      groupTitle: thread.groupTitle,
      groupAvatarUrl: thread.groupAvatarUrl,
      presence: thread.presence,
      lastMessagePreview: removed != null
          ? '${removed.displayName ?? removed.handle} left the group'
          : thread.lastMessagePreview,
      lastMessageAt: DateTime.now(),
      unread: thread.unread,
      pinned: thread.pinned,
      muted: thread.muted,
      archived: thread.archived,
      isRequest: thread.isRequest,
      draft: thread.draft,
      typing: thread.typing,
      lastFromMe: true,
      lastStatus: MessageStatus.sent,
    );
    if (removed != null) {
      _messages
          .putIfAbsent(threadId, () => <ChatMessage>[])
          .add(
            ChatMessage(
              id: 'msg_${DateTime.now().microsecondsSinceEpoch}',
              threadId: threadId,
              body: '${removed.displayName ?? removed.handle} left the group.',
              fromMe: false,
              sentAt: DateTime.now(),
              systemNotice: true,
            ),
          );
    }
    PrivateMessageService.instance.invalidateThreadParticipants(threadId);
    _schedulePersistCache();
    notifyListeners();

    if (_canUseSupabase && _isUuid(threadId) && _isUuid(traderId)) {
      unawaited(() async {
        try {
          await _pendingThreadCreations[threadId];
          await SupabaseConfig.client!
              .from('chat_participants')
              .delete()
              .eq('thread_id', threadId)
              .eq('user_id', traderId);
          PrivateMessageService.instance.invalidateThreadParticipants(threadId);
        } catch (e) {
          debugPrint('[MessagesRepository] removeParticipant error: $e');
          final curIdx = _threads.indexWhere((t) => t.id == threadId);
          if (curIdx != -1) {
            _threads[curIdx] = thread;
            _schedulePersistCache();
            notifyListeners();
          }
        }
      }());
    }
  }

  /// Blocks a trader: removes any incoming requests and hides active conversations.
  ///
  /// @backend POST /traders/{id}/block.
  void blockTrader(String traderId) {
    _requests.removeWhere((MessageThread t) => t.peer.id == traderId);
    for (int i = 0; i < _threads.length; i++) {
      if (_threads[i].peer.id == traderId) {
        _threads[i] = _threads[i].copyWith(archived: true);
      }
    }
    notifyListeners();
  }

  /// Persists the unsent composer text so it survives navigation.
  ///
  /// @backend local only (draft cache).
  void setDraft(String threadId, String draft) {
    final int idx = _threads.indexWhere((MessageThread t) => t.id == threadId);
    if (idx == -1) return;
    if (_threads[idx].draft == draft) return;
    _threads[idx] = _threads[idx].copyWith(draft: draft);
    // No notify: drafts must not rebuild the whole inbox on every keystroke.
  }

  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  /// Searches live traders from Supabase profiles table, excluding the current user.
  /// Supports auto-detection by user id (UUID), handle (@handle), display name, or email.
  Future<List<AppTrader>> searchLiveTraders(String query) async {
    if (!_accessEnabled) return const <AppTrader>[];
    final cleanQuery = query.trim().replaceAll('@', '');
    if (!_canUseSupabase) {
      if (CustomerDataPolicy.allowDemo) {
        return DemoDataSource.instance.traders().where((t) {
          if (cleanQuery.isEmpty) return true;
          return (t.displayName ?? '').toLowerCase().contains(
                cleanQuery.toLowerCase(),
              ) ||
              t.handle.toLowerCase().contains(cleanQuery.toLowerCase()) ||
              t.id.toLowerCase() == cleanQuery.toLowerCase();
        }).toList();
      }
      return const <AppTrader>[];
    }

    try {
      final client = SupabaseConfig.client!;
      final currentUserId =
          client.auth.currentUser?.id ?? client.auth.currentSession?.user.id;

      // Prefer the parameterized server-side RPC (escaped ILIKE, block filter,
      // zero cross-user email or raw notification_settings exposure). Fall back
      // to a strictly sanitized query only if the RPC migration isn't deployed yet.
      List<dynamic> res;
      try {
        final rpcRes = await client.rpc(
          'search_messageable_traders',
          params: <String, dynamic>{
            'p_query': cleanQuery,
            'p_limit': 40,
          },
        );
        res = rpcRes is List<dynamic> ? rpcRes : const <dynamic>[];
      } on PostgrestException catch (error) {
        if (error.code != 'PGRST202' && error.code != '42883') rethrow;
        final sanitizedQuery = cleanQuery
            .replaceAll(RegExp(r'[,().*\\"%_]'), '')
            .replaceAll("'", '')
            .trim();

        var builder = client
            .from('profiles')
            .select(
              'id, handle, display_name, avatar_url, bio, role, verified, notification_settings',
            );

        if (sanitizedQuery.isNotEmpty) {
          if (_uuidRegex.hasMatch(sanitizedQuery)) {
            builder = builder.or(
              'id.eq.$sanitizedQuery,display_name.ilike.%$sanitizedQuery%,handle.ilike.%$sanitizedQuery%',
            );
          } else {
            builder = builder.or(
              'display_name.ilike.%$sanitizedQuery%,handle.ilike.%$sanitizedQuery%',
            );
          }
        }
        res = await builder.limit(40);
      }

      final List<AppTrader> traders = [];
      for (final item in res) {
        if (item is! Map) continue;
        final row = Map<String, dynamic>.from(item);
        final id = row['id']?.toString() ?? '';
        if (id.isNotEmpty && id == currentUserId) continue;
        final rawHandle =
            (row['handle'] ?? row['username']) as String? ?? 'trader';
        final handle = rawHandle.startsWith('@')
            ? rawHandle.substring(1)
            : rawHandle;
        final displayName = row['display_name'] as String? ?? handle;
        bool restricted = row['is_restricted'] == true;
        if (!restricted) {
          final notif = row['notification_settings'];
          if (notif is Map) {
            final msgPriv = notif['message_privacy'];
            if (msgPriv is Map) {
              final permission = msgPriv['message_permission'] as String?;
              final allowReqs = msgPriv['allow_message_requests'] as bool?;
              if (permission == 'invited' || allowReqs == false) {
                restricted = true;
              }
            }
          }
        }
        if (restricted) {
          if (id.isNotEmpty) _restrictedTraders.add(id.toLowerCase());
          if (handle.isNotEmpty) {
            _restrictedTraders.add(handle.toLowerCase());
          }
        }
        traders.add(
          AppTrader(
            id: id,
            handle: handle,
            displayName: displayName,
            avatarUrl: row['avatar_url'] as String?,
            bio: row['bio'] as String?,
            verified: row['verified'] as bool? ?? false,
          ),
        );
      }
      return traders;
    } catch (e) {
      debugPrint('[MessagesRepository] searchLiveTraders error: $e');
      return const <AppTrader>[];
    }
  }

  // ---------------------------------------------------------------------------
  // Internal helpers
  // ---------------------------------------------------------------------------

  void _simulatePeerReply(String threadId) {
    _after(const Duration(milliseconds: 1100), () {
      _typing.add(threadId);
      notifyListeners();
    });
    _after(Duration(milliseconds: 2200 + _rng.nextInt(1200)), () {
      _typing.remove(threadId);
      final MessageThread? thread = threadById(threadId);
      if (thread == null) return;
      final ChatMessage reply = ChatMessage(
        id: 'msg_${DateTime.now().microsecondsSinceEpoch}',
        threadId: threadId,
        body: _autoReplies[_rng.nextInt(_autoReplies.length)],
        fromMe: false,
        sentAt: DateTime.now(),
      );
      _messages.putIfAbsent(threadId, () => <ChatMessage>[]).add(reply);
      // An open thread is being read, so do not inflate its unread counter.
      _touchThread(
        threadId,
        preview: reply.body,
        fromMe: false,
        status: MessageStatus.read,
      );
      notifyListeners();
    });
  }

  void _setStatus(String threadId, String messageId, MessageStatus status) {
    final List<ChatMessage>? list = _messages[threadId];
    if (list == null) return;
    final int i = list.indexWhere((ChatMessage m) => m.id == messageId);
    if (i == -1) return;
    list[i] = list[i].copyWith(status: status);
    final int t = _threads.indexWhere((MessageThread th) => th.id == threadId);
    if (t != -1 && _threads[t].lastFromMe) {
      _threads[t] = _threads[t].copyWith(lastStatus: status);
    }
    notifyListeners();
  }

  void _touchThread(
    String threadId, {
    required String preview,
    required bool fromMe,
    MessageStatus status = MessageStatus.read,
    DateTime? at,
    bool clearDraft = false,
    bool incrementUnread = false,
  }) {
    final int idx = _threads.indexWhere((MessageThread t) => t.id == threadId);
    if (idx != -1) {
      _threads[idx] = _threads[idx].copyWith(
        lastMessagePreview: preview,
        lastMessageAt: at ?? DateTime.now(),
        lastFromMe: fromMe,
        lastStatus: status,
        unread: incrementUnread ? _threads[idx].unread + 1 : null,
        draft: clearDraft ? '' : null,
      );
      return;
    }
    final int rIdx = _requests.indexWhere(
      (MessageThread t) => t.id == threadId,
    );
    if (rIdx != -1) {
      _requests[rIdx] = _requests[rIdx].copyWith(
        lastMessagePreview: preview,
        lastMessageAt: at ?? DateTime.now(),
        lastFromMe: fromMe,
        lastStatus: status,
        unread: incrementUnread ? _requests[rIdx].unread + 1 : null,
        draft: clearDraft ? '' : null,
      );
    }
  }

  void _mutateThread(
    String threadId,
    MessageThread Function(MessageThread) update,
  ) {
    final int idx = _threads.indexWhere((MessageThread t) => t.id == threadId);
    if (idx == -1) return;
    _threads[idx] = update(_threads[idx]);
    notifyListeners();
  }

  String _previewFor(ChatMessage m) {
    if (m.body.trim().isNotEmpty) return m.body.trim();
    if (m.sharedRef != null) {
      return 'Shared ${m.sharedRef!.kind.label.toLowerCase()}';
    }
    if (m.attachment != null) return m.attachment!.kind.label;
    return 'Message';
  }

  void _after(Duration d, VoidCallback fn) {
    late Timer timer;
    timer = Timer(d, () {
      _pending.remove(timer);
      fn();
    });
    _pending.add(timer);
  }

  @override
  void dispose() {
    _disposed = true;
    _accessEnabled = false;
    if (MessagesRepositoryScope._instance == this) {
      MessagesRepositoryScope._instance = null;
    }
    if (_visibilityListener != null) {
      AppVisibility.instance.removeListener(_visibilityListener!);
      _visibilityListener = null;
    }
    _authSubscription?.cancel();
    if (_unlockListener != null) {
      PrivateMessageService.instance.unlockRevision.removeListener(
        _unlockListener!,
      );
      _unlockListener = null;
    }
    if (_privacyListener != null) {
      PrivacyRepositoryImpl.instance.settingsNotifier.removeListener(
        _privacyListener!,
      );
      _privacyListener = null;
    }
    _realtimeRetryTimer?.cancel();
    _realtimeRetryTimer = null;
    _persistCacheScheduled = false;
    for (final Timer t in _pending) {
      t.cancel();
    }
    _pending.clear();
    _tearDownRealtimeChannels();
    super.dispose();
  }
}

/// Static accessor so overlays and cross-feature callers can reach the shared
/// repository without threading it through constructors.
class MessagesRepositoryScope {
  MessagesRepositoryScope._();

  static MessagesRepository? _instance;

  static MessagesRepository get repository =>
      _instance ??= MessagesRepository(autoConnect: false);

  static set repository(MessagesRepository repo) => _instance = repo;
}
