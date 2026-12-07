import 'dart:async';

import 'package:alphajournal/core/app-ui/app_ui.dart';
import 'package:alphajournal/core/linking/discussion_embed_registry.dart';
import 'package:alphajournal/core/linking/link_graph.dart';
import 'package:alphajournal/features/community/data/community_discussions_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/journal/data/journal_repository.dart';
import 'package:alphajournal/features/linking/entity_ticker_links_repository.dart';
import 'package:alphajournal/features/market_data/data/asset_market_repository.dart';
import 'package:alphajournal/features/notes/data/notes_repository.dart';
import 'package:alphajournal/features/strategies/data/strategies_repository.dart';

/// Turns the three feature repositories into one [AppLinkGraph].
///
/// Lives in `features/` rather than `core/` on purpose: `core/linking` is a pure
/// function of three lists and must not know that repositories exist. This file
/// is the only place that knows all three, which is also why it is the only
/// place that can answer "what is linked to this" without a screen having to
/// listen to three streams and join them itself.
///
/// No rx: the service holds the latest snapshot of each list and re-emits a
/// rebuilt graph whenever any of them changes. Rebuilding is cheap — it is three
/// map constructions over a few hundred records — and it keeps the invariant
/// that a graph is always internally consistent. A graph assembled from a stale
/// note list and a fresh journal would render edges pointing at records the user
/// just deleted.
class AppLinkGraphService {
  AppLinkGraphService({
    NotesRepository? notes,
    JournalRepository? journal,
    StrategiesRepository? strategies,
    List<AppTicker>? tickers,
  }) : _notes = notes ?? NotesRepositoryScope.repository,
       _journal = journal ?? JournalRepositoryScope.repository,
       _strategies = strategies ?? StrategiesRepositoryScope.repository,
       // Tickers are reference data, not user records: the watchlist is a market
       // feed, so the graph takes a snapshot rather than subscribing.
       _tickers = tickers ?? [],
       _loadCatalogue = tickers == null;

  /// The app-wide instance. Screens read [current] for a synchronous answer and
  /// [watch] when they need to rebuild on change.
  static final AppLinkGraphService instance = AppLinkGraphService();

  final NotesRepository _notes;
  final JournalRepository _journal;
  final StrategiesRepository _strategies;
  List<AppTicker> _tickers;
  final bool _loadCatalogue;

  final StreamController<AppLinkGraph> _out =
      StreamController<AppLinkGraph>.broadcast();

  List<AppNote> _noteList = const <AppNote>[];
  List<AppTrade> _journalList = const <AppTrade>[];
  List<AppStrategy> _strategyList = const <AppStrategy>[];
  List<AppDiscussionLinkSummary> _discussionList =
      const <AppDiscussionLinkSummary>[];

  StreamSubscription<List<AppNote>>? _noteSub;
  StreamSubscription<List<AppTrade>>? _journalSub;
  StreamSubscription<List<AppStrategy>>? _strategySub;
  CommunityDiscussionsRepository? _boundDiscussionsRepo;

  AppLinkGraph _graph = AppLinkGraph.empty;
  bool _listening = false;
  bool _discussionsRequested = false;

  /// The latest graph. Safe to read during `build`.
  AppLinkGraph get current {
    _listen();
    return _graph;
  }

  /// Emits the current graph immediately, then again on every change to any of
  /// the three sources.
  Stream<AppLinkGraph> watch() {
    _listen();
    return Stream<AppLinkGraph>.multi((
      MultiStreamController<AppLinkGraph> controller,
    ) {
      controller.add(_graph);
      final StreamSubscription<AppLinkGraph> sub = _out.stream.listen(
        controller.add,
        onError: controller.addError,
      );
      controller.onCancel = sub.cancel;
    });
  }

  /// Unsubscribes repository streams (releasing pinned Realtime channels) and
  /// drops all cached user records on sign-out / account switch.
  void resetForSignOut() {
    _noteSub?.cancel();
    _journalSub?.cancel();
    _strategySub?.cancel();
    _unbindDiscussionsRepo();
    CommunityDiscussionsRepositoryScope.listenable.removeListener(
      _syncBoundDiscussionsRepo,
    );
    _noteSub = null;
    _journalSub = null;
    _strategySub = null;
    _listening = false;
    _discussionsRequested = false;
    _noteList = const <AppNote>[];
    _journalList = const <AppTrade>[];
    _strategyList = const <AppStrategy>[];
    _discussionList = const <AppDiscussionLinkSummary>[];
    if (_loadCatalogue) {
      _tickers = <AppTicker>[];
    }
    _graph = AppLinkGraph.empty;
    AppDiscussionEmbedRegistry.notifyChanged();
    if (!_out.isClosed) {
      _out.add(_graph);
    }
  }

  void _listen() {
    if (_listening) return;
    _listening = true;
    if (_loadCatalogue) unawaited(_refreshTickers());
    _registerDiscussionEmbedBridge();
    CommunityDiscussionsRepositoryScope.listenable.addListener(
      _syncBoundDiscussionsRepo,
    );
    _syncBoundDiscussionsRepo();
    // Subscribed once for the life of the process. Each repository's stream
    // replays its current value to a new listener, so the first three events
    // arrive synchronously enough that the graph is populated before the first
    // frame that reads it.
    _noteSub = _notes.watchAll().listen((List<AppNote> items) {
      _noteList = items;
      _rebuild();
    });
    _journalSub = _journal.watchAll().listen((List<AppTrade> items) {
      _journalList = items;
      _rebuild();
    });
    _strategySub = _strategies.watchAll().listen((List<AppStrategy> items) {
      _strategyList = items;
      _rebuild();
    });
  }

  void _registerDiscussionEmbedBridge() {
    AppDiscussionEmbedRegistry.register(
      lookup: _lookupDiscussionSummary,
      fetch: _fetchDiscussionSummary,
    );
  }

  AppDiscussionLinkSummary? _lookupDiscussionSummary(String id) {
    final repo = CommunityDiscussionsRepositoryScope.active;
    final CommunityDiscussion? disc = repo?.findById(id);
    if (disc != null) {
      return _toLinkSummary(repo!, disc);
    }
    return _graph.discussion(id);
  }

  Future<AppDiscussionLinkSummary?> _fetchDiscussionSummary(String id) async {
    final repo = CommunityDiscussionsRepositoryScope.ensureActive(
      autoFetch: false,
    );
    _syncBoundDiscussionsRepo();
    final CommunityDiscussion? disc = await repo.fetchDiscussionById(id);
    if (disc == null) return null;
    _refreshDiscussionsFromRepo(repo);
    return _toLinkSummary(repo, disc);
  }

  /// Lazily loads Community Topic Discussions into the shared link graph when
  /// a trader opens a picker or links discussions from Notes / Journal /
  /// Strategies / Copilot without adding eager startup egress.
  Future<void> ensureDiscussionsLoaded({String? search}) async {
    _listen();
    final repo = CommunityDiscussionsRepositoryScope.ensureActive(
      autoFetch: false,
    );
    _syncBoundDiscussionsRepo();
    final bool hasQuery = search != null && search.trim().isNotEmpty;
    if (!_discussionsRequested || repo.allDiscussions.isEmpty || hasQuery) {
      _discussionsRequested = true;
      try {
        await repo.loadDiscussions(query: search);
      } catch (_) {
        // Keep any cached discussions usable when offline.
      }
      _refreshDiscussionsFromRepo(repo);
    }
  }

  void _syncBoundDiscussionsRepo() {
    final repo = CommunityDiscussionsRepositoryScope.active;
    if (identical(repo, _boundDiscussionsRepo)) return;
    _unbindDiscussionsRepo();
    _boundDiscussionsRepo = repo;
    if (repo != null) {
      repo.addListener(_onDiscussionsRepoChanged);
      _refreshDiscussionsFromRepo(repo);
    }
  }

  void _unbindDiscussionsRepo() {
    final bound = _boundDiscussionsRepo;
    if (bound != null && !bound.isDisposed) {
      bound.removeListener(_onDiscussionsRepoChanged);
    }
    _boundDiscussionsRepo = null;
  }

  void _onDiscussionsRepoChanged() {
    final repo = _boundDiscussionsRepo;
    if (repo == null) return;
    _refreshDiscussionsFromRepo(repo);
  }

  AppDiscussionLinkSummary _toLinkSummary(
    CommunityDiscussionsRepository repo,
    CommunityDiscussion disc,
  ) {
    CommunityDiscussionReply? accepted;
    if (disc.acceptedReplyId != null) {
      for (final r in repo.repliesFor(disc.id)) {
        if (r.id == disc.acceptedReplyId) {
          accepted = r;
          break;
        }
      }
    }
    return disc.toLinkSummary(acceptedReply: accepted);
  }

  void _refreshDiscussionsFromRepo(CommunityDiscussionsRepository repo) {
    _discussionList = <AppDiscussionLinkSummary>[
      for (final CommunityDiscussion d in repo.allDiscussions)
        if (!d.isHiddenByModeration) _toLinkSummary(repo, d),
    ];
    _rebuild();
    AppDiscussionEmbedRegistry.notifyChanged();
  }

  Future<void> _refreshTickers() async {
    try {
      final snapshot = await AssetMarketRepository.shared.snapshotForCurrentTier();
      if (_out.isClosed) return;
      _tickers = [
        for (final quote in snapshot.instruments)
          AppTicker(
            symbol: quote.symbol,
            name: quote.name,
            price: quote.price,
            changePercent: quote.changePercent,
          ),
      ];
      _rebuild();
    } catch (_) {
      /* Existing record links remain usable when market assets fail. */
    }
  }

  void _rebuild() {
    _graph = AppLinkGraph(
      notes: _noteList,
      journal: _journalList,
      strategies: _strategyList,
      tickers: _tickers,
      discussions: _discussionList,
    );
    if (!_out.isClosed) _out.add(_graph);
  }

  /// Writes an edge from both ends, so the link survives either side failing to
  /// save. See the note at the top of `core/linking/link_graph.dart`: the
  /// redundancy is the design, not an oversight.
  Future<void> link({
    required AppLinkKind fromKind,
    required String fromId,
    required AppLinkKind toKind,
    required String toId,
  }) => _edge(fromKind, fromId, toKind, toId, attach: true);

  /// Removes an edge from both ends.
  Future<void> unlink({
    required AppLinkKind fromKind,
    required String fromId,
    required AppLinkKind toKind,
    required String toId,
  }) => _edge(fromKind, fromId, toKind, toId, attach: false);

  Future<void> _edge(
    AppLinkKind fromKind,
    String fromId,
    AppLinkKind toKind,
    String toId, {
    required bool attach,
  }) async {
    // Normalised so `link(note→journal)` and `link(journal→note)` are one
    // operation. Twelve directional cases collapse to four pairs.
    final Set<AppLinkKind> pair = <AppLinkKind>{fromKind, toKind};

    if (pair.contains(AppLinkKind.communityDiscussion)) {
      final AppLinkKind ownerKind =
          fromKind == AppLinkKind.communityDiscussion ? toKind : fromKind;
      final String ownerId =
          fromKind == AppLinkKind.communityDiscussion ? toId : fromId;
      final String discussionId =
          fromKind == AppLinkKind.communityDiscussion ? fromId : toId;
      await _discussionLink(ownerKind, ownerId, discussionId, attach: attach);
      return;
    }

    if (pair.containsAll(<AppLinkKind>{
      AppLinkKind.note,
      AppLinkKind.journal,
    })) {
      final String noteId = fromKind == AppLinkKind.note ? fromId : toId;
      final String entryId = fromKind == AppLinkKind.journal ? fromId : toId;
      await _noteJournal(noteId, entryId, attach: attach);
      return;
    }
    if (pair.containsAll(<AppLinkKind>{
      AppLinkKind.note,
      AppLinkKind.strategy,
    })) {
      final String noteId = fromKind == AppLinkKind.note ? fromId : toId;
      final String strategyId = fromKind == AppLinkKind.strategy
          ? fromId
          : toId;
      await _noteStrategy(noteId, strategyId, attach: attach);
      return;
    }
    if (pair.containsAll(<AppLinkKind>{
      AppLinkKind.journal,
      AppLinkKind.strategy,
    })) {
      final String entryId = fromKind == AppLinkKind.journal ? fromId : toId;
      final String strategyId = fromKind == AppLinkKind.strategy
          ? fromId
          : toId;
      await _journalStrategy(entryId, strategyId, attach: attach);
      return;
    }
    if (pair.contains(AppLinkKind.ticker)) {
      final String symbol = (fromKind == AppLinkKind.ticker ? fromId : toId)
          .toUpperCase();
      final AppLinkKind ownerKind = fromKind == AppLinkKind.ticker
          ? toKind
          : fromKind;
      final String ownerId = fromKind == AppLinkKind.ticker ? toId : fromId;
      await _ticker(ownerKind, ownerId, symbol, attach: attach);
      return;
    }
    // note↔note and the other same-kind pairs are not edges alphajournal stores;
    // related notes are derived from shared tags instead.
  }

  Future<void> _noteJournal(
    String noteId,
    String entryId, {
    required bool attach,
  }) async {
    final AppNote? note = await _notes.getById(noteId);
    if (note != null) {
      final List<String> ids = attach
          ? <String>{...note.linkedJournalIds, entryId}.toList(growable: false)
          : note.linkedJournalIds
                .where((String id) => id != entryId)
                .toList(growable: false);
      await _notes.update(note.copyWith(linkedJournalIds: ids));
    }
    if (attach) {
      await _journal.linkNote(entryId, noteId);
    } else {
      await _journal.unlinkNote(entryId, noteId);
    }
  }

  Future<void> _noteStrategy(
    String noteId,
    String strategyId, {
    required bool attach,
  }) async {
    final AppStrategy? strategy = await _strategies.getById(strategyId);
    final AppNote? note = await _notes.getById(noteId);
    if (note != null) {
      await _notes.update(
        attach
            ? note.copyWith(
                strategyId: strategyId,
                strategyName: strategy?.name,
              )
            : note.copyWith(clearStrategy: true),
      );
    }
    if (attach) {
      await _strategies.linkNote(strategyId, noteId);
    } else {
      await _strategies.unlinkNote(strategyId, noteId);
    }
  }

  Future<void> _journalStrategy(
    String entryId,
    String strategyId, {
    required bool attach,
  }) async {
    final AppStrategy? strategy = await _strategies.getById(strategyId);
    await _journal.attachStrategy(
      entryId,
      attach ? strategyId : null,
      strategyName: attach ? strategy?.name : null,
    );
    if (attach) {
      await _strategies.linkJournal(strategyId, entryId);
    } else {
      await _strategies.unlinkJournal(strategyId, entryId);
    }
  }

  Future<void> _ticker(
    AppLinkKind ownerKind,
    String ownerId,
    String symbol, {
    required bool attach,
  }) async {
    switch (ownerKind) {
      case AppLinkKind.note:
        final AppNote? note = await _notes.getById(ownerId);
        if (note == null) return;
        await _notes.update(
          note.copyWith(
            linkedTickers: _withSymbol(note.linkedTickers, symbol, attach),
          ),
        );
      case AppLinkKind.strategy:
        final AppStrategy? s = await _strategies.getById(ownerId);
        if (s == null) return;
        await _strategies.update(
          s.copyWith(
            linkedTickers: _withSymbol(s.linkedTickers, symbol, attach),
          ),
        );
      case AppLinkKind.journal:
      // A journal entry's instrument is the trade's own ticker, not a link the
      // trader adds or removes. Changing it means editing the trade.
      case AppLinkKind.ticker:
      case AppLinkKind.aiCopilot:
        return;
      case AppLinkKind.communityDiscussion:
        if (attach) {
          await EntityTickerLinksRepository.instance.recordLinks(
            entityType: 'community_discussion',
            entityId: ownerId,
            tickers: <String>[symbol],
            contextSource: 'manual',
          );
        } else {
          await EntityTickerLinksRepository.instance.removeLinks(
            entityType: 'community_discussion',
            entityId: ownerId,
            ticker: symbol,
          );
        }
      case AppLinkKind.communityPost:
        if (attach) {
          await EntityTickerLinksRepository.instance.recordLinks(
            entityType: 'community_post',
            entityId: ownerId,
            tickers: <String>[symbol],
            contextSource: 'manual',
          );
        } else {
          await EntityTickerLinksRepository.instance.removeLinks(
            entityType: 'community_post',
            entityId: ownerId,
            ticker: symbol,
          );
        }
      case AppLinkKind.messageThread:
        if (attach) {
          await EntityTickerLinksRepository.instance.recordLinks(
            entityType: 'message',
            entityId: ownerId,
            tickers: <String>[symbol],
            contextSource: 'manual',
          );
        } else {
          await EntityTickerLinksRepository.instance.removeLinks(
            entityType: 'message',
            entityId: ownerId,
            ticker: symbol,
          );
        }
    }
  }

  static List<String> _withSymbol(
    List<String> current,
    String symbol,
    bool attach,
  ) => attach
      ? <String>{
          ...current.map((String s) => s.toUpperCase()),
          symbol,
        }.toList(growable: false)
      : current
            .where((String s) => s.toUpperCase() != symbol)
            .toList(growable: false);

  Future<void> _discussionLink(
    AppLinkKind ownerKind,
    String ownerId,
    String discussionId, {
    required bool attach,
  }) async {
    final AppDiscussionLinkSummary? summary = _lookupDiscussionSummary(
      discussionId,
    );
    final String embedBlock = AppDeepLink.discussionEmbedMarkdown(
      id: discussionId,
      title: summary?.title ?? 'Topic Discussion #$discussionId',
      discussionNumber: summary?.discussionNumber,
    );

    String updateContent(String current) {
      if (attach) {
        if (current.contains('alphajournal://discussion/$discussionId') ||
            current.contains('/community/discussion/$discussionId')) {
          return current;
        }
        final String trimmed = current.trimRight();
        if (trimmed.isEmpty) return embedBlock.trimLeft();
        return '$trimmed\n$embedBlock';
      }
      final RegExp linkLineRe = RegExp(
        r'^\s*\[[^\]]*\]\((?:alphajournal://discussion/|https?://[^)\s]*alphajournal\.in/community/discussion/)'
        '${RegExp.escape(discussionId)}'
        r'(?:\?[^)\s]*)?\)\s*$',
        multiLine: true,
        caseSensitive: false,
      );
      return current
          .replaceAll(linkLineRe, '')
          .replaceAll(RegExp(r'\n{3,}'), '\n\n')
          .trim();
    }

    switch (ownerKind) {
      case AppLinkKind.note:
        final AppNote? note = await _notes.getById(ownerId);
        if (note == null) return;
        await _notes.update(note.copyWith(content: updateContent(note.content)));
      case AppLinkKind.journal:
        final AppTrade? trade = await _journal.getById(ownerId);
        if (trade == null) return;
        await _journal.update(
          trade.copyWith(content: updateContent(trade.content)),
        );
      case AppLinkKind.strategy:
        final AppStrategy? strategy = await _strategies.getById(ownerId);
        if (strategy == null) return;
        await _strategies.update(
          strategy.copyWith(content: updateContent(strategy.content)),
        );
      default:
        return;
    }
  }

  /// Only used by tests; the app-wide instance lives for the whole process.
  Future<void> dispose() async {
    await _noteSub?.cancel();
    await _journalSub?.cancel();
    await _strategySub?.cancel();
    _unbindDiscussionsRepo();
    CommunityDiscussionsRepositoryScope.listenable.removeListener(
      _syncBoundDiscussionsRepo,
    );
    _listening = false;
    await _out.close();
  }
}

/// The single place a screen reaches the link graph.
class AppLinkGraphScope {
  const AppLinkGraphScope._();

  static AppLinkGraphService? _override;

  static AppLinkGraphService get service =>
      _override ?? AppLinkGraphService.instance;

  static void override(AppLinkGraphService? replacement) =>
      _override = replacement;
}
