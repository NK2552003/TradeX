import 'package:shared_preferences/shared_preferences.dart';
import 'package:alphajournal/core/cache/stale_cache_store.dart';
import 'package:alphajournal/core/config/record_access.dart';
import 'package:alphajournal/core/utils/app_visibility.dart';
import 'package:alphajournal/core/utils/attachment_compression_service.dart';
import 'package:alphajournal/core/data/owned_record_writer.dart';
import 'package:alphajournal/features/auth/data/services/auth_backend_service.dart';
import 'package:alphajournal/features/auth/data/services/supabase_auth_backend_service.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/config/supabase_config.dart';
import 'package:alphajournal/core/config/supabase_storage_egress.dart';
import 'package:alphajournal/features/linking/entity_ticker_links_repository.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'note_attachments.dart';

/// Everything the notes feature needs from storage.
///
/// Backend hand-off: implement this interface against Supabase (`trader_notes`
/// + the `note-attachments` bucket) and swap the one line in
/// [NotesRepositoryScope.repository]. No widget constructs an implementation
/// itself, so nothing above this file changes.
abstract class NotesRepository {
  /// Emits the full note list, newest edit first, and re-emits after every
  /// mutation. The list screen listens rather than polling so an edit made in
  /// the editor is reflected the moment the reader navigates back.
  Stream<List<AppNote>> watchAll();

  /// Emits one note immediately and whenever its aggregate engagement row
  /// changes, including while a public reader is viewing another user's note.
  Stream<AppNote> watchById(String id);

  Stream<List<AppNote>> watchPublic();

  Future<List<AppNote>> fetchAll();

  Future<List<AppNote>> fetchPublicNotes();

  Future<AppNote?> getById(String id);

  Future<AppNote> create(AppNote draft);

  Future<AppNote> update(AppNote note);

  Future<void> delete(String id);

  Future<AppNote> recordView(String id);

  Future<AppNote> toggleLike(String id);

  Future<AppNote> toggleFavorite(String id);

  Future<AppNote> setVisibility(String id, bool isPublic);

  Future<AppNote> addComment(String id, String body);

  /// Stores an attachment and returns the storage reference to embed in the
  /// markdown body (`![alt](ref)`).
  Future<String> uploadAttachment(
    String noteId,
    File? file, {
    Uint8List? bytes,
    String? filename,
  });

  /// Deletes an attachment from private storage and purges its tracking record.
  Future<void> deleteAttachment(String storagePath);

  /// Turns a stored reference back into something the preview can load. Local
  /// file paths come back unchanged; a Supabase implementation returns a signed
  /// URL here.
  Future<String> resolveAttachmentUrl(String ref);
}

/// Live Supabase-backed implementation with real-time sync and offline resilience.
class NotesRepositoryImpl implements NotesRepository {
  NotesRepositoryImpl._();

  /// Shared so the list, the editor and the preview all observe the same notes.
  static final NotesRepositoryImpl instance = NotesRepositoryImpl._();

  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  final List<AppNote> _notes = <AppNote>[];
  final Set<String> _likedNoteIds = <String>{};
  final Set<String> _favoriteNoteIds = <String>{};
  final Map<String, List<AppNoteComment>> _commentsByNoteId =
      <String, List<AppNoteComment>>{};
  final StreamController<List<AppNote>> _changes =
      StreamController<List<AppNote>>.broadcast();

  static const String _cacheNamespace = 'trader_notes_v1';
  static const Duration _freshTtl = Duration(minutes: 5);
  static const Duration _maxStaleAge = Duration(days: 14);

  bool _initialized = false;
  String? _cacheActor;
  DateTime? _lastSyncedAt;
  DateTime? _watermarkUpdatedAt;
  bool _subscribedToRealtime = false;
  int _activeWatchers = 0;
  int _noteWatchSerial = 0;
  RealtimeChannel? _realtimeChannel;
  bool _persistScheduled = false;
  final Set<String> _loadedCommentNoteIds = <String>{};
  final Set<String> _recordedViewNoteIds = <String>{};

  RealtimeChannel? get realtimeChannel => _realtimeChannel;

  /// Number of active screen watchers currently subscribed via [watchAll].
  @visibleForTesting
  int get activeWatchers => _activeWatchers;

  /// Whether Realtime is currently attached (only true while a screen watches).
  @visibleForTesting
  bool get isRealtimeSubscribed => _subscribedToRealtime;

  String _resolveUserId() {
    if (SupabaseConfig.isConfigured) {
      final user = SupabaseConfig.client?.auth.currentUser;
      if (user != null && user.id.isNotEmpty) {
        return user.id;
      }
    }
    final stored =
        SupabaseAuthBackendService.instance.currentUserProfile?.id ??
        AuthBackendService.instance.currentUserProfile?.id;
    if (stored != null && stored.isNotEmpty) {
      return stored;
    }
    return '';
  }

  bool _isUuid(String? id) => id != null && _uuidRegex.hasMatch(id);

  Future<void>? _initFuture;
  bool _visibilityAttached = false;

  /// Clears in-memory notes and Realtime channel on sign-out / account switch.
  void resetForSignOut() {
    _teardownRealtime();
    _detachVisibility();
    _notes.clear();
    _likedNoteIds.clear();
    _favoriteNoteIds.clear();
    _commentsByNoteId.clear();
    _loadedCommentNoteIds.clear();
    _recordedViewNoteIds.clear();
    _initialized = false;
    _initFuture = null;
    _lastSyncedAt = null;
    _watermarkUpdatedAt = null;
    _cacheActor = null;
    NoteAttachments.clearCache();
    if (!_changes.isClosed) _changes.add(const <AppNote>[]);
  }

  Future<void> _init() {
    final actor = _resolveUserId();
    if (_cacheActor != actor) {
      _teardownRealtime();
      _notes.clear();
      _likedNoteIds.clear();
      _favoriteNoteIds.clear();
      _commentsByNoteId.clear();
      _loadedCommentNoteIds.clear();
      _initialized = false;
      _initFuture = null;
      _lastSyncedAt = null;
      _watermarkUpdatedAt = null;
      NoteAttachments.clearCache();
      _cacheActor = actor;
    }
    if (_initialized) return Future<void>.value();
    final existing = _initFuture;
    if (existing != null) return existing;
    final future = _runInit(actor);
    _initFuture = future;
    return future.whenComplete(() {
      if (identical(_initFuture, future)) {
        _initFuture = null;
      }
    });
  }

  Future<void> _runInit(String actor) async {
    final preferences = await SharedPreferences.getInstance();
    if (actor.isNotEmpty) {
      _favoriteNoteIds.addAll(
        preferences.getStringList('note_favorites:$actor') ?? const <String>[],
      );
    }

    final bool hydrated = await _hydrateFromCache(actor);
    _initialized = true;
    if (hydrated) {
      _publish();
    }

    if (SupabaseConfig.isConfigured) {
      if (_activeWatchers > 0) {
        _initRealtime();
      }
      final bool invalidatedByFreshLaunch =
          StaleCacheStore.isInvalidatedByFreshLaunch(_lastSyncedAt);
      final bool isFresh =
          hydrated &&
          !invalidatedByFreshLaunch &&
          _lastSyncedAt != null &&
          DateTime.now().toUtc().difference(_lastSyncedAt!) <= _freshTtl;
      if (!isFresh) {
        if (!invalidatedByFreshLaunch &&
            hydrated &&
            _notes.isNotEmpty &&
            _watermarkUpdatedAt != null) {
          await _syncDeltaFromSupabase();
        } else {
          await _fetchFromSupabase();
        }
      }
    } else if (!hydrated) {
      _publish();
    }
  }

  Map<String, dynamic> _encodeNoteForCache(AppNote n) => <String, dynamic>{
    'id': n.id,
    'user_id': n.userId,
    'title': n.title,
    'content': n.content,
    'created_at': n.createdAt.toUtc().toIso8601String(),
    'updated_at': n.updatedAt.toUtc().toIso8601String(),
    'note_type': n.noteType.wireId,
    'tags': n.tags,
    'linked_tickers': n.linkedTickers,
    if (n.strategyId != null) 'strategy_id': n.strategyId,
    if (n.strategyName != null)
      'strategies': <String, dynamic>{
        if (n.strategyId != null) 'id': n.strategyId,
        'title': n.strategyName,
      },
    'linked_journal_ids': n.linkedJournalIds,
    'is_public': n.isPublic,
    'word_count': n.wordCount,
    'checklist_done': n.checklistDone,
    'checklist_total': n.checklistTotal,
    'has_images': n.hasImages,
    'has_code': n.hasCode,
    'view_count': n.viewCount,
    'like_count': n.likeCount,
  };

  DateTime? _computeWatermark() {
    DateTime? newest;
    for (final n in _notes) {
      final ts = n.updatedAt.toUtc();
      if (newest == null || ts.isAfter(newest)) newest = ts;
    }
    return newest;
  }

  Future<bool> _hydrateFromCache(String actor) async {
    try {
      final envelope = await StaleCacheStore.read<Map<String, dynamic>>(
        _cacheNamespace,
        actor: actor,
        decode: (raw) => raw is Map
            ? Map<String, dynamic>.from(raw)
            : const <String, dynamic>{},
        maxAge: _maxStaleAge,
      );
      if (envelope == null) return false;
      final liked = envelope.data['liked_ids'] as List<dynamic>?;
      if (liked != null) {
        _likedNoteIds.addAll(liked.map((e) => e.toString()));
      }
      final rows = envelope.data['notes'] as List<dynamic>? ?? const [];
      for (final item in rows) {
        if (item is! Map) continue;
        final note = _mapRowToNote(Map<String, dynamic>.from(item));
        if (note.id.isNotEmpty && !_notes.any((n) => n.id == note.id)) {
          _notes.add(note);
        }
      }
      _lastSyncedAt = envelope.cachedAt;
      _watermarkUpdatedAt = envelope.watermark ?? _computeWatermark();
      return _notes.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  void _scheduleSaveCache() {
    if (_persistScheduled) return;
    _persistScheduled = true;
    scheduleMicrotask(() {
      _persistScheduled = false;
      unawaited(_saveCache());
    });
  }

  Future<void> _saveCache() async {
    try {
      final actor = _resolveUserId();
      _watermarkUpdatedAt = _computeWatermark();
      await StaleCacheStore.write(
        _cacheNamespace,
        actor: actor,
        data: <String, dynamic>{
          'liked_ids': _likedNoteIds.take(200).toList(growable: false),
          'notes': _notes
              .take(120)
              .map(_encodeNoteForCache)
              .toList(growable: false),
        },
        watermark: _watermarkUpdatedAt,
      );
    } catch (_) {}
  }

  Future<void> _syncDeltaFromSupabase() async {
    if (!SupabaseConfig.isConfigured) return;
    final watermark = _watermarkUpdatedAt ?? _computeWatermark();
    if (watermark == null || _notes.isEmpty) {
      await _fetchFromSupabase();
      return;
    }
    try {
      final client = SupabaseConfig.client!;
      final targetUserId = _resolveUserId();
      if (targetUserId.isEmpty) return;

      final sinceIso = watermark
          .subtract(const Duration(seconds: 5))
          .toUtc()
          .toIso8601String();
      final res = await client
          .from('trader_notes')
          .select(_selectColumns)
          .eq('user_id', targetUserId)
          .gt('updated_at', sinceIso)
          .order('updated_at', ascending: false)
          .limit(100);

      final delta = (res as List)
          .map((row) => _mapRowToNote(row as Map<String, dynamic>))
          .toList();
      bool changed = false;
      if (delta.isNotEmpty) {
        for (final note in delta) {
          final at = _notes.indexWhere((n) => n.id == note.id);
          if (at != -1) {
            _notes[at] = note;
          } else {
            _notes.insert(0, note);
          }
          _recordTickerLinks(note, syncRemote: false);
        }
        changed = true;
      }
      // Lightweight ID reconciliation so remote hard deletes never linger as zombies.
      try {
        final idRows = await client
            .from('trader_notes')
            .select('id')
            .eq('user_id', targetUserId)
            .limit(500);
        final rows = idRows as List;
        if (rows.length < 500) {
          final liveIds = <String>{
            for (final r in rows)
              if (r is Map && r['id'] != null) r['id'].toString(),
          };
          final before = _notes.length;
          _notes.removeWhere((n) => _isUuid(n.id) && !liveIds.contains(n.id));
          if (_notes.length != before) changed = true;
        }
      } catch (_) {}
      _lastSyncedAt = DateTime.now().toUtc();
      if (changed) {
        _publish();
      } else {
        unawaited(_saveCache());
      }
    } catch (e) {
      debugPrint('[NotesRepository] _syncDeltaFromSupabase error: $e');
    }
  }

  static const String _selectColumns =
      'id, user_id, title, content, created_at, updated_at, note_type, tags, '
      'linked_tickers, strategy_id, linked_journal_ids, is_public, word_count, '
      'checklist_done, checklist_total, has_images, has_code, view_count, '
      'like_count, strategies(id, title)';

  void _initRealtime() {
    if (_subscribedToRealtime || !SupabaseConfig.isConfigured) return;
    final targetUserId = _resolveUserId();
    if (!_isUuid(targetUserId)) return;
    _subscribedToRealtime = true;

    try {
      final client = SupabaseConfig.client!;
      _realtimeChannel =
          client
              .channel('public:trader_notes_channel')
              .onPostgresChanges(
                event: PostgresChangeEvent.all,
                schema: 'public',
                table: 'trader_notes',
                filter: PostgresChangeFilter(
                  type: PostgresChangeFilterType.eq,
                  column: 'user_id',
                  value: targetUserId,
                ),
                callback: (PostgresChangePayload payload) {
                  _handlePostgresChange(payload);
                },
              )
            ..subscribe();
    } catch (e) {
      _subscribedToRealtime = false;
      debugPrint('[NotesRepository] Realtime subscription error: $e');
    }
  }

  void _teardownRealtime() {
    final RealtimeChannel? channel = _realtimeChannel;
    _realtimeChannel = null;
    _subscribedToRealtime = false;
    if (channel != null && SupabaseConfig.isConfigured) {
      try {
        SupabaseConfig.client?.removeChannel(channel);
      } catch (_) {}
    }
  }

  void _onVisibilityChanged(bool isVisible) {
    if (!isVisible || _activeWatchers <= 0 || !SupabaseConfig.isConfigured) {
      return;
    }
    if (_realtimeChannel == null || !_subscribedToRealtime) {
      _initRealtime();
    }
    if (_initialized &&
        (_lastSyncedAt == null ||
            DateTime.now().toUtc().difference(_lastSyncedAt!) > _freshTtl)) {
      unawaited(_syncDeltaFromSupabase());
    }
  }

  void _attachVisibility() {
    if (_visibilityAttached) return;
    _visibilityAttached = true;
    AppVisibility.instance.addListener(_onVisibilityChanged);
  }

  void _detachVisibility() {
    if (!_visibilityAttached) return;
    _visibilityAttached = false;
    AppVisibility.instance.removeListener(_onVisibilityChanged);
  }

  void _attachWatcher() {
    _activeWatchers += 1;
    if (_activeWatchers == 1) {
      _attachVisibility();
      _initRealtime();
      if (_initialized &&
          SupabaseConfig.isConfigured &&
          _notes.isNotEmpty &&
          _watermarkUpdatedAt != null &&
          (_lastSyncedAt == null ||
              DateTime.now().toUtc().difference(_lastSyncedAt!) > _freshTtl)) {
        unawaited(_syncDeltaFromSupabase());
      }
    }
  }

  void _detachWatcher() {
    if (_activeWatchers > 0) {
      _activeWatchers -= 1;
    }
    if (_activeWatchers == 0) {
      _detachVisibility();
      _teardownRealtime();
    }
  }

  /// Releases the Realtime channel subscription when disposing this repository.
  void dispose() {
    _persistScheduled = false;
    _activeWatchers = 0;
    _detachVisibility();
    _teardownRealtime();
    if (!_changes.isClosed) {
      _changes.close();
    }
  }

  void _handlePostgresChange(PostgresChangePayload payload) {
    try {
      final currentUserId = _resolveUserId();
      final eventType = payload.eventType;

      if (eventType == PostgresChangeEvent.insert) {
        final newRecord = payload.newRecord;
        if (newRecord.isNotEmpty) {
          final recordUserId = newRecord['user_id']?.toString();
          if (recordUserId == currentUserId) {
            final note = _mapRowToNote(newRecord);
            _notes.removeWhere((n) => n.id == note.id);
            _notes.insert(0, note);
            _recordTickerLinks(note, syncRemote: false);
            _publish();
          }
        }
      } else if (eventType == PostgresChangeEvent.update) {
        final newRecord = payload.newRecord;
        if (newRecord.isNotEmpty) {
          final note = _mapRowToNote(newRecord);
          final recordUserId = newRecord['user_id']?.toString();
          if (recordUserId == currentUserId) {
            final at = _notes.indexWhere((n) => n.id == note.id);
            if (at != -1) {
              final existing = _notes[at];
              final preserveStrategyName =
                  note.strategyName == null &&
                  existing.strategyName != null &&
                  note.strategyId == existing.strategyId;
              _notes[at] = preserveStrategyName
                  ? note.copyWith(strategyName: existing.strategyName)
                  : note;
            } else {
              _notes.insert(0, note);
            }
            _recordTickerLinks(note, syncRemote: false);
            _publish();
          } else {
            _notes.removeWhere((n) => n.id == note.id);
            _publish();
          }
        }
      } else if (eventType == PostgresChangeEvent.delete) {
        final oldRecord = payload.oldRecord;
        final deletedId = oldRecord['id']?.toString();
        if (deletedId != null) {
          _notes.removeWhere((n) => n.id == deletedId);
          _commentsByNoteId.remove(deletedId);
          _likedNoteIds.remove(deletedId);
          _favoriteNoteIds.remove(deletedId);
          NoteAttachments.invalidateForNote(deletedId);
          unawaited(
            EntityTickerLinksRepository.instance.removeLinks(
              entityType: 'note',
              entityId: deletedId,
              syncRemote: false,
            ),
          );
          _publish();
        }
      }
    } catch (e) {
      debugPrint('[NotesRepository] Error handling postgres change: $e');
    }
  }

  Future<void> _fetchFromSupabase() async {
    if (!SupabaseConfig.isConfigured) return;
    try {
      final client = SupabaseConfig.client!;
      final targetUserId = _resolveUserId();
      if (targetUserId.isEmpty) {
        _notes.clear();
        _publish();
        return;
      }

      // Fetch user likes
      try {
        final likesRes = await client
            .from('trader_note_likes')
            .select('note_id')
            .eq('user_id', targetUserId)
            .limit(500);
        _likedNoteIds
          ..clear()
          ..addAll(
            (likesRes as List)
                .map((e) => e['note_id']?.toString() ?? '')
                .where((s) => s.isNotEmpty),
          );
      } catch (e) {
        debugPrint('[NotesRepository] Error fetching note likes: $e');
      }

      // Fetch personal notes belonging to current user
      final res = await client
          .from('trader_notes')
          .select(_selectColumns)
          .eq('user_id', targetUserId)
          .order('updated_at', ascending: false)
          .limit(200);

      final List<AppNote> list = (res as List)
          .map((row) => _mapRowToNote(row as Map<String, dynamic>))
          .toList();

      _notes
        ..clear()
        ..addAll(list);
      _lastSyncedAt = DateTime.now().toUtc();
      _syncAllTickerLinks();
      _publish();
      // Comments are loaded lazily per note when opened in getById/watchById
      // rather than downloading up to 300 comments for all notes on startup.
    } catch (e) {
      debugPrint('[NotesRepository] _fetchFromSupabase error: $e');
    }
  }

  Future<void> _ensureCommentsForNote(String noteId) async {
    if (!SupabaseConfig.isConfigured ||
        !_isUuid(noteId) ||
        _loadedCommentNoteIds.contains(noteId)) {
      return;
    }
    _loadedCommentNoteIds.add(noteId);
    try {
      final client = SupabaseConfig.client!;
      final commentsRes = await client
          .from('trader_note_comments')
          .select(
            'id, note_id, user_id, content, created_at, profiles(display_name, handle)',
          )
          .eq('note_id', noteId)
          .order('created_at', ascending: true)
          .limit(80);

      final loaded = <AppNoteComment>[];
      for (final item in commentsRes as List) {
        final row = item as Map<String, dynamic>;
        final profiles = row['profiles'] as Map<String, dynamic>?;
        final author =
            profiles?['display_name'] as String? ??
            profiles?['handle'] as String? ??
            profiles?['username'] as String? ??
            'Trader';
        loaded.add(
          AppNoteComment(
            id: row['id']?.toString() ?? '',
            userId: row['user_id']?.toString() ?? '',
            authorName: author,
            body: row['content']?.toString() ?? '',
            createdAt:
                DateTime.tryParse(row['created_at']?.toString() ?? '') ??
                DateTime.now(),
          ),
        );
      }
      _commentsByNoteId[noteId] = loaded;
      final idx = _notes.indexWhere((n) => n.id == noteId);
      if (idx != -1) {
        _notes[idx] = _notes[idx].copyWith(comments: loaded);
        _publish();
      }
    } catch (e) {
      _loadedCommentNoteIds.remove(noteId);
      debugPrint('[NotesRepository] _ensureCommentsForNote error: $e');
    }
  }

  void _syncAllTickerLinks() {
    for (final AppNote n in _notes) {
      _recordTickerLinks(n, syncRemote: false);
    }
  }

  void _recordTickerLinks(AppNote note, {bool syncRemote = true}) {
    final Set<String> tickers = <String>{
      ...note.linkedTickers,
      ...EntityTickerLinksRepository.extractTickers(note.content),
    };
    if (tickers.isNotEmpty) {
      EntityTickerLinksRepository.instance.recordLinks(
        entityType: 'note',
        entityId: note.id,
        tickers: tickers,
        contextSource: note.linkedTickers.isNotEmpty ? 'manual' : 'inline',
        syncRemote: syncRemote,
      );
    }
  }

  AppNote _mapRowToNote(Map<String, dynamic> row) {
    final id = row['id']?.toString() ?? '';
    final strategyMap = row['strategies'] as Map<String, dynamic>?;
    final strategyName = strategyMap?['title'] as String?;

    final tags = row['tags'] != null
        ? List<String>.from((row['tags'] as List).map((e) => e.toString()))
        : const <String>[];
    final linkedTickers = row['linked_tickers'] != null
        ? List<String>.from(
            (row['linked_tickers'] as List).map((e) => e.toString()),
          )
        : const <String>[];
    final linkedJournalIds = row['linked_journal_ids'] != null
        ? List<String>.from(
            (row['linked_journal_ids'] as List).map((e) => e.toString()),
          )
        : const <String>[];

    final isLiked = _likedNoteIds.contains(id);
    final isFavorite = _favoriteNoteIds.contains(id);
    final comments = _commentsByNoteId[id] ?? const <AppNoteComment>[];

    return AppNote(
      id: id,
      userId: row['user_id']?.toString() ?? '',
      title: row['title'] as String? ?? '',
      content: row['content'] as String? ?? '',
      createdAt:
          DateTime.tryParse(row['created_at']?.toString() ?? '') ??
          DateTime.now(),
      updatedAt:
          DateTime.tryParse(row['updated_at']?.toString() ?? '') ??
          DateTime.now(),
      noteType: AppNoteType.fromId(row['note_type'] as String?),
      tags: tags,
      linkedTickers: linkedTickers,
      strategyId: row['strategy_id']?.toString(),
      strategyName: strategyName,
      linkedJournalIds: linkedJournalIds,
      isPublic: row['is_public'] as bool? ?? false,
      wordCount: (row['word_count'] as num?)?.toInt() ?? 0,
      checklistDone: (row['checklist_done'] as num?)?.toInt() ?? 0,
      checklistTotal: (row['checklist_total'] as num?)?.toInt() ?? 0,
      hasImages: row['has_images'] as bool? ?? false,
      hasCode: row['has_code'] as bool? ?? false,
      viewCount: (row['view_count'] as num?)?.toInt() ?? 0,
      likeCount: (row['like_count'] as num?)?.toInt() ?? 0,
      liked: isLiked,
      isFavorite: isFavorite,
      comments: comments,
    ).withDerivedCounts();
  }

  List<AppNote> _snapshot() {
    final List<AppNote> copy = List<AppNote>.of(_notes)
      ..sort((AppNote a, AppNote b) => b.updatedAt.compareTo(a.updatedAt));
    return List<AppNote>.unmodifiable(copy);
  }

  void _publish() {
    if (!_changes.isClosed) _changes.add(_snapshot());
    if (_initialized) {
      _scheduleSaveCache();
    }
  }

  void _replaceCachedNote(AppNote note) {
    final int index = _notes.indexWhere((AppNote item) => item.id == note.id);
    if (index < 0) return;
    _notes[index] = note;
    _publish();
  }

  Future<AppNote?> _fetchRemoteNote(String id) async {
    if (!SupabaseConfig.isConfigured || !_isUuid(id)) return null;
    try {
      final Map<String, dynamic>? row = await SupabaseConfig.client!
          .from('trader_notes')
          .select(_selectColumns)
          .eq('id', id)
          .maybeSingle();
      if (row == null) return null;
      final AppNote note = _mapRowToNote(row);
      if (!RecordAccess.canRead(note.userId, note.isPublic)) return null;
      return note;
    } catch (error) {
      debugPrint('[NotesRepository] remote note fetch error: $error');
      return null;
    }
  }

  @override
  Stream<List<AppNote>> watchAll() {
    return Stream<List<AppNote>>.multi((
      MultiStreamController<List<AppNote>> controller,
    ) {
      _attachWatcher();
      unawaited(_init());
      controller.add(_snapshot());
      final StreamSubscription<List<AppNote>> sub = _changes.stream.listen(
        controller.add,
        onError: controller.addError,
      );
      controller.onCancel = () async {
        await sub.cancel();
        _detachWatcher();
      };
    });
  }

  @override
  Stream<AppNote> watchById(String id) async* {
    await _init();
    final AppNote? initial = await getById(id);
    if (initial != null) yield initial;

    if (!SupabaseConfig.isConfigured || !_isUuid(id)) {
      await for (final List<AppNote> notes in _changes.stream) {
        final AppNote? match = notes
            .where((AppNote note) => note.id == id)
            .firstOrNull;
        if (match != null) yield match;
      }
      return;
    }

    final SupabaseClient client = SupabaseConfig.client!;
    final StreamController<AppNote> controller = StreamController<AppNote>();
    final StreamSubscription<List<AppNote>> localSubscription = _changes.stream
        .listen((List<AppNote> notes) {
          final AppNote? match = notes
              .where((AppNote note) => note.id == id)
              .firstOrNull;
          if (match != null && !controller.isClosed) controller.add(match);
        });
    final RealtimeChannel channel =
        client
            .channel('public:trader_note:$id:${_noteWatchSerial++}')
            .onPostgresChanges(
              event: PostgresChangeEvent.update,
              schema: 'public',
              table: 'trader_notes',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'id',
                value: id,
              ),
              callback: (PostgresChangePayload payload) {
                final Map<String, dynamic> row = payload.newRecord;
                if (row.isEmpty) return;
                final AppNote mapped = _mapRowToNote(row);
                final AppNote? existing = _notes
                    .where((AppNote n) => n.id == id)
                    .firstOrNull;
                final AppNote note = existing != null
                    ? mapped.copyWith(
                        strategyName: mapped.strategyName ?? existing.strategyName,
                        comments: existing.comments,
                      )
                    : mapped;
                if (!RecordAccess.canRead(note.userId, note.isPublic)) return;
                _replaceCachedNote(note);
                if (!controller.isClosed) controller.add(note);
              },
            )
          ..subscribe();

    try {
      yield* controller.stream;
    } finally {
      await localSubscription.cancel();
      await client.removeChannel(channel);
      await controller.close();
    }
  }

  @override
  Stream<List<AppNote>> watchPublic() => watchAll().map(
    (List<AppNote> notes) =>
        notes.where((AppNote note) => note.isPublic).toList(growable: false),
  );

  @override
  Future<List<AppNote>> fetchAll() async {
    await _init();
    if (SupabaseConfig.isConfigured) {
      final bool invalidatedByFreshLaunch =
          StaleCacheStore.isInvalidatedByFreshLaunch(_lastSyncedAt);
      final bool isFresh =
          !invalidatedByFreshLaunch &&
          _lastSyncedAt != null &&
          DateTime.now().toUtc().difference(_lastSyncedAt!) <= _freshTtl;
      if (!isFresh) {
        if (!invalidatedByFreshLaunch &&
            _notes.isNotEmpty &&
            _watermarkUpdatedAt != null) {
          await _syncDeltaFromSupabase();
        } else {
          await _fetchFromSupabase();
        }
      }
    }
    return _snapshot();
  }

  @override
  Future<List<AppNote>> fetchPublicNotes() async {
    if (!SupabaseConfig.isConfigured) {
      return _notes.where((n) => n.isPublic).toList();
    }
    try {
      final client = SupabaseConfig.client!;
      final res = await client
          .from('trader_notes')
          .select(_selectColumns)
          .eq('is_public', true)
          .order('updated_at', ascending: false)
          .limit(50);
      return (res as List)
          .map((row) => _mapRowToNote(row as Map<String, dynamic>))
          .toList();
    } catch (e) {
      debugPrint('[NotesRepository] fetchPublicNotes error: $e');
      return _notes.where((n) => n.isPublic).toList();
    }
  }

  @override
  Future<AppNote?> getById(String id) async {
    await _init();
    for (final AppNote note in _notes) {
      if (note.id == id) {
        unawaited(_ensureCommentsForNote(id));
        return note;
      }
    }
    if (SupabaseConfig.isConfigured && _isUuid(id)) {
      final AppNote? note = await _fetchRemoteNote(id);
      if (note != null) {
        final String currentUserId = _resolveUserId();
        if (note.userId == currentUserId) {
          final int at = _notes.indexWhere((AppNote n) => n.id == note.id);
          if (at != -1) {
            _notes[at] = note;
          } else {
            _notes.insert(0, note);
          }
          _recordTickerLinks(note, syncRemote: false);
          _publish();
        }
        return note;
      }
    }
    return null;
  }

  @override
  Future<AppNote> create(AppNote draft) async {
    RecordAccess.requireService();
    await _init();
    final DateTime now = DateTime.now();
    final String assignedId =
        draft.id.isEmpty || (SupabaseConfig.isConfigured && !_isUuid(draft.id))
        ? const Uuid().v4()
        : draft.id;
    final String currentUserId = _resolveUserId();

    final AppNote saved = draft
        .copyWith(
          id: assignedId,
          userId: currentUserId,
          createdAt: now,
          updatedAt: now,
        )
        .withDerivedCounts();

    if (SupabaseConfig.isConfigured) {
      try {
        final client = SupabaseConfig.client!;
        final String supabaseId = _isUuid(assignedId)
            ? assignedId
            : const Uuid().v4();
        final Map<String, dynamic> row = <String, dynamic>{
          'id': supabaseId,
          'user_id': saved.userId,
          'title': saved.title,
          'content': saved.content,
          'note_type': saved.noteType.wireId,
          'tags': saved.tags,
          'linked_tickers': saved.linkedTickers,
          if (_isUuid(saved.strategyId)) 'strategy_id': saved.strategyId,
          'linked_journal_ids': saved.linkedJournalIds.where(_isUuid).toList(),
          'is_public': saved.isPublic,
          'word_count': saved.wordCount,
          'checklist_done': saved.checklistDone,
          'checklist_total': saved.checklistTotal,
          'has_images': saved.hasImages,
          'has_code': saved.hasCode,
          'view_count': saved.viewCount,
          'like_count': saved.likeCount,
          'created_at': now.toIso8601String(),
          'updated_at': now.toIso8601String(),
        };
        await client.from('trader_notes').insert(row).select('id').single();
      } catch (e) {
        debugPrint('[NotesRepository] create error (cloud sync fallback): $e');
      }
    }

    _notes.removeWhere((n) => n.id == saved.id);
    _notes.insert(0, saved);
    _publish();
    _recordTickerLinks(saved);
    return saved;
  }

  @override
  Future<AppNote> update(AppNote note) async {
    RecordAccess.requireService();
    final owned = await getById(note.id);
    if (owned == null) throw StateError('This record is no longer available.');
    RecordAccess.requireOwner(owned.userId);
    await _init();
    final DateTime now = DateTime.now();
    final AppNote saved = note
        .copyWith(userId: owned.userId, updatedAt: now)
        .withDerivedCounts();

    bool remoteUpdateSucceeded = !(SupabaseConfig.isConfigured && _isUuid(saved.id));
    if (SupabaseConfig.isConfigured && _isUuid(saved.id)) {
      try {
        final Map<String, dynamic> row = <String, dynamic>{
          'title': saved.title,
          'content': saved.content,
          'note_type': saved.noteType.wireId,
          'tags': saved.tags,
          'linked_tickers': saved.linkedTickers,
          'strategy_id': _isUuid(saved.strategyId) ? saved.strategyId : null,
          'linked_journal_ids': saved.linkedJournalIds.where(_isUuid).toList(),
          'is_public': saved.isPublic,
          'word_count': saved.wordCount,
          'checklist_done': saved.checklistDone,
          'checklist_total': saved.checklistTotal,
          'has_images': saved.hasImages,
          'has_code': saved.hasCode,
          'updated_at': now.toIso8601String(),
        };
        await OwnedRecordWriter().update('trader_notes', saved.id, row);
        remoteUpdateSucceeded = true;
      } catch (e) {
        debugPrint('[NotesRepository] update error (cloud sync fallback): $e');
      }
    }

    final int at = _notes.indexWhere((AppNote n) => n.id == note.id);
    if (at == -1) {
      _notes.insert(0, saved);
    } else {
      _notes[at] = saved;
    }
    final removedRefs = NoteAttachments.extractRefs(
      owned.content,
    ).difference(NoteAttachments.extractRefs(saved.content));
    if (remoteUpdateSucceeded && removedRefs.isNotEmpty) {
      try {
        await _deleteAttachmentsBatch(removedRefs);
      } catch (e) {
        debugPrint('[NotesRepository] update attachment cleanup warning: $e');
      }
    }
    _publish();
    _recordTickerLinks(saved);
    return saved;
  }

  @override
  Future<void> delete(String id) async {
    RecordAccess.requireService();
    final owned = await getById(id);
    if (owned == null) throw StateError('This record is no longer available.');
    RecordAccess.requireOwner(owned.userId);
    await _init();
    if (SupabaseConfig.isConfigured && _isUuid(id)) {
      try {
        final client = SupabaseConfig.client!;
        final folder = '${owned.userId}/$id';
        final files = await client.storage
            .from('note-attachments')
            .list(path: folder);
        if (files.isNotEmpty) {
          final filePaths = files.map((f) => '$folder/${f.name}').toList();
          await client.storage.from('note-attachments').remove(filePaths);
        }
        await OwnedRecordWriter().delete('trader_notes', id);
      } catch (e) {
        debugPrint('[NotesRepository] delete error: $e');
        rethrow;
      }
    } else {
      final refs = NoteAttachments.extractRefs(owned.content);
      if (refs.isNotEmpty) {
        try {
          await _deleteAttachmentsBatch(refs);
        } catch (_) {}
      }
    }

    _notes.removeWhere((AppNote n) => n.id == id);
    _commentsByNoteId.remove(id);
    _likedNoteIds.remove(id);
    _favoriteNoteIds.remove(id);
    NoteAttachments.invalidateForNote(id);
    _publish();
    unawaited(
      EntityTickerLinksRepository.instance.removeLinks(
        entityType: 'note',
        entityId: id,
      ),
    );
  }

  AppNote _mutate(String id, AppNote Function(AppNote note) change) {
    final int index = _notes.indexWhere((AppNote note) => note.id == id);
    if (index < 0) throw StateError('Note not found: $id');
    final AppNote updated = change(_notes[index]);
    _notes[index] = updated;
    _publish();
    return updated;
  }

  @override
  Future<AppNote> recordView(String id) async {
    final current = await getById(id);
    if (current == null) throw StateError('This note is no longer available.');
    if (!current.isPublic) return current;
    if (SupabaseConfig.isConfigured) {
      final actor = SupabaseConfig.client?.auth.currentUser?.id;
      if (actor == null) return current;
      final viewKey = '$actor:$id';
      if (!_recordedViewNoteIds.add(viewKey)) {
        return current;
      }
      try {
        await SupabaseConfig.client!
            .from('trader_note_views')
            .upsert(
              {
                'note_id': id,
                'user_id': actor,
                'viewed_at': DateTime.now().toUtc().toIso8601String(),
              },
              onConflict: 'note_id,user_id',
              ignoreDuplicates: true,
            );
        return await getById(id) ?? current;
      } catch (error) {
        _recordedViewNoteIds.remove(viewKey);
        debugPrint('[NotesRepository] view could not be recorded: $error');
        return current;
      }
    }
    return _mutate(id, (note) => note.copyWith(viewCount: note.viewCount + 1));
  }

  @override
  Future<AppNote> toggleLike(String id) async {
    RecordAccess.requireService();
    final current = await getById(id);
    if (current == null || !current.isPublic) {
      throw StateError('Only a public note can be liked.');
    }
    final isLikedNow = !_likedNoteIds.contains(id);
    final AppNote optimistic = current.copyWith(
      liked: isLikedNow,
      likeCount: (current.likeCount + (isLikedNow ? 1 : -1)).clamp(0, 1 << 30),
    );
    if (isLikedNow) {
      _likedNoteIds.add(id);
    } else {
      _likedNoteIds.remove(id);
    }
    _replaceCachedNote(optimistic);

    if (!SupabaseConfig.isConfigured) {
      return _mutate(id, (AppNote note) => optimistic);
    }

    final String? actor = SupabaseConfig.client?.auth.currentUser?.id;
    if (actor == null) {
      isLikedNow ? _likedNoteIds.remove(id) : _likedNoteIds.add(id);
      _replaceCachedNote(current);
      throw StateError('Sign in to like a note.');
    }

    try {
      final query = SupabaseConfig.client!.from('trader_note_likes');
      if (isLikedNow) {
        await query
            .insert(<String, dynamic>{'note_id': id, 'user_id': actor})
            .select('note_id')
            .single();
      } else {
        await query
            .delete()
            .eq('note_id', id)
            .eq('user_id', actor)
            .select('note_id')
            .single();
      }
      // The database trigger owns the aggregate count. Query the row directly
      // instead of getById(), which may legitimately return an older cache.
      final AppNote authoritative = await _fetchRemoteNote(id) ?? optimistic;
      _replaceCachedNote(authoritative);
      return authoritative;
    } catch (error, stackTrace) {
      isLikedNow ? _likedNoteIds.remove(id) : _likedNoteIds.add(id);
      _replaceCachedNote(current);
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  @override
  Future<AppNote> toggleFavorite(String id) async {
    await _init();
    if (await getById(id) == null) {
      throw StateError('This note is no longer available.');
    }
    final isFav = !_favoriteNoteIds.contains(id);
    if (isFav) {
      _favoriteNoteIds.add(id);
    } else {
      _favoriteNoteIds.remove(id);
    }

    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(
      'note_favorites:${_resolveUserId()}',
      _favoriteNoteIds.toList(),
    );

    return _mutate(id, (AppNote note) => note.copyWith(isFavorite: isFav));
  }

  @override
  Future<AppNote> setVisibility(String id, bool isPublic) async {
    RecordAccess.requireService();
    final owned = await getById(id);
    if (owned == null) throw StateError('This record is no longer available.');
    RecordAccess.requireOwner(owned.userId);
    await _init();
    if (SupabaseConfig.isConfigured) {
      await OwnedRecordWriter().update('trader_notes', id, {
        'is_public': isPublic,
      });
    }

    NoteAttachments.invalidateForNote(id);
    return _mutate(id, (AppNote note) => note.copyWith(isPublic: isPublic));
  }

  @override
  Future<AppNote> addComment(String id, String body) async {
    await _init();
    final String content = body.trim();
    if (content.isEmpty) {
      final cur = await getById(id);
      if (cur == null) throw StateError('Note not found: $id');
      return cur;
    }

    final commentId = const Uuid().v4();
    final currentUserId = _resolveUserId();
    final now = DateTime.now();

    final comment = AppNoteComment(
      id: commentId,
      userId: currentUserId,
      authorName: 'You',
      body: content,
      createdAt: now,
    );

    (_commentsByNoteId[id] ??= <AppNoteComment>[]).add(comment);

    if (SupabaseConfig.isConfigured && _isUuid(id)) {
      try {
        final client = SupabaseConfig.client!;
        await client.from('trader_note_comments').insert({
          'id': commentId,
          'note_id': id,
          'user_id': currentUserId,
          'content': content,
          'created_at': now.toIso8601String(),
          'updated_at': now.toIso8601String(),
        });
      } catch (e) {
        debugPrint('[NotesRepository] addComment error: $e');
      }
    }

    return _mutate(id, (AppNote note) {
      return note.copyWith(
        comments: <AppNoteComment>[...note.comments, comment],
      );
    });
  }

  /// Sanitizes file extension using package:path, stripping leading dot,
  /// restricting to `[a-z0-9]`, and defaulting to 'bin' if empty or invalid.
  static String sanitizeExtension(String filePath) {
    final extWithoutDot = p
        .extension(filePath)
        .replaceFirst(RegExp(r'^\.'), '')
        .toLowerCase();
    final sanitizedExt = extWithoutDot.replaceAll(RegExp(r'[^a-z0-9]'), '');
    return sanitizedExt.isNotEmpty ? sanitizedExt : 'bin';
  }

  @override
  Future<String> uploadAttachment(
    String noteId,
    File? file, {
    Uint8List? bytes,
    String? filename,
  }) async {
    RecordAccess.requireService();
    final currentUserId = _resolveUserId();
    if (currentUserId.isEmpty) {
      throw StateError(
        'Unauthorized: user must be authenticated to upload attachments.',
      );
    }
    if (SupabaseConfig.isConfigured) {
      final owner = await getById(noteId);
      if (owner == null) {
        throw StateError('Save this record before adding attachments.');
      }
      RecordAccess.requireOwner(owner.userId);
    }

    final String rawFileName =
        filename ?? (file != null ? p.basename(file.path) : 'attachment.png');
    final Uint8List rawBytes =
        bytes ?? (file != null ? await file.readAsBytes() : Uint8List(0));
    final String rawExt = sanitizeExtension(rawFileName);
    final String rawMime =
        AttachmentCompressionService.detectImageMime(rawBytes) ??
        _resolveMimeType(rawExt);

    String effectiveFileName;
    Uint8List fileBytes;
    try {
      final compressed = await AttachmentCompressionService.compressAttachment(
        bytes: rawBytes,
        filename: rawFileName,
        mimeType: rawMime,
      );
      effectiveFileName = compressed.filename;
      fileBytes = compressed.bytes;
    } catch (compressError) {
      debugPrint(
        '[NotesRepository] Compression fallback to original: $compressError',
      );
      if (rawBytes.length > 10485760) rethrow;
      effectiveFileName = rawFileName;
      fileBytes = rawBytes;
    }
    String ext = sanitizeExtension(effectiveFileName);
    int length = fileBytes.length;

    if (length > 10485760) {
      throw ArgumentError('Attachment file size exceeds the 10 MB limit.');
    }

    if (SupabaseConfig.isConfigured && _isUuid(noteId)) {
      try {
        final client = SupabaseConfig.client!;
        String storagePath = '$currentUserId/$noteId/${const Uuid().v4()}.$ext';

        String mimeType = _resolveMimeType(ext);
        final isImage =
            NoteAttachments.isImageFile(rawFileName) ||
            AttachmentCompressionService.detectImageMime(rawBytes) != null;

        try {
          await client.storage
              .from('note-attachments')
              .uploadBinary(
                storagePath,
                fileBytes,
                fileOptions: FileOptions(
                  contentType: mimeType,
                  cacheControl:
                      SupabaseStorageEgress.noteAttachments.uploadCacheControl,
                  upsert: true,
                ),
              );
        } on StorageException catch (storageErr) {
          final String msg = storageErr.message.toLowerCase();
          final bool mimeRejected =
              mimeType == 'image/webp' &&
              rawMime != 'image/webp' &&
              rawBytes.length <= 10485760 &&
              (msg.contains('mime') ||
                  msg.contains('type') ||
                  storageErr.statusCode == '415');
          if (!mimeRejected) rethrow;
          ext = rawExt;
          mimeType = rawMime;
          fileBytes = rawBytes;
          length = rawBytes.length;
          storagePath = '$currentUserId/$noteId/${const Uuid().v4()}.$ext';
          await client.storage
              .from('note-attachments')
              .uploadBinary(
                storagePath,
                fileBytes,
                fileOptions: FileOptions(
                  contentType: mimeType,
                  cacheControl:
                      SupabaseStorageEgress.noteAttachments.uploadCacheControl,
                  upsert: true,
                ),
              );
        }

        try {
          await client.from('trader_note_attachments').insert({
            'id': const Uuid().v4(),
            'note_id': noteId,
            'user_id': currentUserId,
            'storage_path': storagePath,
            'filename': rawFileName,
            'mime_type': mimeType,
            'byte_size': length,
            'is_image': isImage,
          });
        } catch (metaError) {
          final isMissingTable =
              metaError is PostgrestException &&
              (metaError.code == '42P01' || metaError.code == 'PGRST205');
          if (!isMissingTable) {
            try {
              await client.storage.from('note-attachments').remove(<String>[
                storagePath,
              ]);
            } catch (_) {}
            rethrow;
          }
          debugPrint(
            '[NotesRepository] trader_note_attachments insert warning: $metaError',
          );
        }

        return storagePath;
      } catch (e) {
        debugPrint('[NotesRepository] uploadAttachment cloud error: $e');
        rethrow;
      }
    }
    return file?.path ?? rawFileName;
  }

  @override
  Future<void> deleteAttachment(String storagePath) async {
    await _deleteAttachmentsBatch(<String>[storagePath]);
  }

  Future<void> _deleteAttachmentsBatch(Iterable<String> storagePaths) async {
    RecordAccess.requireService();
    final currentUserId = _resolveUserId();
    if (currentUserId.isEmpty) {
      throw StateError('Unauthorized: user must be authenticated.');
    }

    final List<String> cleanPaths = <String>[];
    for (final storagePath in storagePaths) {
      String cleanPath = storagePath.trim();
      if (cleanPath.startsWith('note-attachments/')) {
        cleanPath = cleanPath.substring('note-attachments/'.length);
      }
      while (cleanPath.startsWith('/')) {
        cleanPath = cleanPath.substring(1);
      }
      if (cleanPath.contains('?')) {
        cleanPath = cleanPath.split('?').first;
      }
      if (cleanPath.isEmpty) continue;

      final segments = cleanPath.split('/');
      if (segments.isNotEmpty && _isUuid(segments.first)) {
        if (segments.first != currentUserId) {
          throw StateError(
            'Unauthorized: cannot delete attachments belonging to another user.',
          );
        }
      }
      NoteAttachments.invalidate(cleanPath);
      cleanPaths.add(cleanPath);
    }

    if (cleanPaths.isEmpty) return;

    if (SupabaseConfig.isConfigured) {
      final client = SupabaseConfig.client!;
      await client.storage.from('note-attachments').remove(cleanPaths);
      await client
          .from('trader_note_attachments')
          .delete()
          .inFilter('storage_path', cleanPaths)
          .eq('user_id', currentUserId)
          .catchError((_) => null);
    }
  }

  @override
  Future<String> resolveAttachmentUrl(String ref) async {
    // 1. Pass through local files or raw data URIs
    if (ref.startsWith('/') ||
        ref.contains(':\\') ||
        ref.startsWith('file:') ||
        ref.startsWith('data:')) {
      return ref;
    }

    // 2. Extract relative storage path inside note-attachments bucket
    String storagePath = ref.trim();

    if (storagePath.startsWith('https://') ||
        storagePath.startsWith('http://')) {
      final uri = Uri.tryParse(storagePath);
      if (uri != null) {
        final pathSegments = uri.pathSegments;
        final bucketIdx = pathSegments.indexOf('note-attachments');
        if (bucketIdx != -1 && bucketIdx < pathSegments.length - 1) {
          storagePath = pathSegments.sublist(bucketIdx + 1).join('/');
        } else {
          // 3rd party external URL, e.g. unsplash or external CDN
          return ref;
        }
      }
    }

    // Strip leading bucket name or slashes
    if (storagePath.startsWith('note-attachments/')) {
      storagePath = storagePath.substring('note-attachments/'.length);
    }
    while (storagePath.startsWith('/')) {
      storagePath = storagePath.substring(1);
    }

    // Strip query string if any was appended
    if (storagePath.contains('?')) {
      storagePath = storagePath.split('?').first;
    }

    // 3. Authorization check: Private note attachments belong strictly to owner folder
    final currentUserId = _resolveUserId();
    final pathSegments = storagePath.split('/');
    if (pathSegments.length >= 2) {
      final ownerId = pathSegments[0];
      final noteId = pathSegments[1];

      // If owner does not match current user, check if note is public
      if (ownerId != currentUserId) {
        final note = await getById(noteId);
        final isPublic = note?.isPublic ?? false;
        if (!isPublic) {
          throw StateError(
            'Unauthorized: access denied to private attachment belonging to another user.',
          );
        }
      }
    } else if (pathSegments.length == 1 && _isUuid(pathSegments.first)) {
      if (pathSegments.first != currentUserId) {
        throw StateError(
          'Unauthorized: access denied to private attachment belonging to another user.',
        );
      }
    }

    if (!SupabaseConfig.isConfigured) {
      return ref;
    }

    // 4. Generate 1-hour (3600s) expiring signed Direct Egress access URL
    try {
      return await SupabaseConfig.client!.storage
          .from(SupabaseStorageEgress.noteAttachments.bucketId)
          .createSignedUrl(
            storagePath,
            SupabaseStorageEgress.noteAttachments.signedUrlTtlSeconds!,
          );
    } catch (e) {
      debugPrint(
        '[NotesRepository] resolveAttachmentUrl createSignedUrl error: $e',
      );
      rethrow;
    }
  }

  static String _resolveMimeType(String ext) {
    switch (ext.toLowerCase().trim()) {
      case 'png':
        return 'image/png';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      case 'pdf':
        return 'application/pdf';
      case 'md':
      case 'markdown':
        return 'text/markdown';
      case 'txt':
        return 'text/plain';
      case 'csv':
        return 'text/csv';
      default:
        return 'application/octet-stream';
    }
  }
}

/// The single place a screen reaches the repository.
///
/// Deliberately not a provider framework — alphajournal has no Riverpod and no
/// router, so features resolve their dependencies through a static accessor and
/// hold state in `StatefulWidget`s. Tests (and, later, the Supabase wiring)
/// replace the instance through [override].
class NotesRepositoryScope {
  const NotesRepositoryScope._();

  static NotesRepository? _override;

  static NotesRepository get repository =>
      _override ?? NotesRepositoryImpl.instance;

  /// Swap the implementation. Pass `null` to restore the demo repository.
  static void override(NotesRepository? replacement) => _override = replacement;
}

/// Pure functions the list screen uses to turn the full note set into what is
/// on screen. Kept out of the widget so the filtering rules can be unit-tested
/// without pumping a frame.
class NotesQuery {
  const NotesQuery._();

  static List<AppNote> apply(
    List<AppNote> notes, {
    String query = '',
    AppNoteType? type,
    String? tag,
    AppNoteSort sort = AppNoteSort.recentlyUpdated,
  }) {
    final String needle = query.trim().toLowerCase();
    final List<AppNote> out = notes.where((AppNote note) {
      if (type != null && note.noteType != type) return false;
      if (tag != null && !note.tags.contains(tag)) return false;
      if (needle.isEmpty) return true;
      // Body included on purpose: notes are long, and the thing a reader
      // remembers is usually a phrase from inside one, not its title.
      return note.title.toLowerCase().contains(needle) ||
          note.content.toLowerCase().contains(needle) ||
          note.tags.any((String t) => t.toLowerCase().contains(needle)) ||
          note.linkedTickers.any(
            (String t) => t.toLowerCase().contains(needle),
          ) ||
          (note.strategyName ?? '').toLowerCase().contains(needle);
    }).toList();

    out.sort(switch (sort) {
      AppNoteSort.recentlyUpdated =>
        (AppNote a, AppNote b) => b.updatedAt.compareTo(a.updatedAt),
      AppNoteSort.recentlyCreated =>
        (AppNote a, AppNote b) => b.createdAt.compareTo(a.createdAt),
      AppNoteSort.titleAscending =>
        (AppNote a, AppNote b) =>
            a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      AppNoteSort.longestFirst =>
        (AppNote a, AppNote b) => b.wordCount.compareTo(a.wordCount),
    });
    return out;
  }

  /// Every tag in use, most frequent first, for the filter chips.
  static List<String> tagsOf(List<AppNote> notes) {
    final Map<String, int> counts = <String, int>{};
    for (final AppNote note in notes) {
      for (final String tag in note.tags) {
        counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }
    final List<String> tags = counts.keys.toList()
      ..sort((String a, String b) {
        final int byCount = counts[b]!.compareTo(counts[a]!);
        return byCount != 0 ? byCount : a.compareTo(b);
      });
    return tags;
  }
}
