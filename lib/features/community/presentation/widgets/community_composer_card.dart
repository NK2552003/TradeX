import 'package:alphajournal/core/config/supabase_config.dart';
import '../../data/community_chart_detector.dart';
import 'community_chart_review.dart';
import 'package:alphajournal/core/config/customer_data_policy.dart';
import 'package:alphajournal/core/config/customer_limitations.dart';
import 'package:alphajournal/features/community/data/workspace_attachment_service.dart';
import 'dart:convert';
import 'dart:async';
import 'package:alphajournal/core/utils/attachment_compression_service.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart' hide CommunityPostCard;
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import '../../data/community_writing_assistant.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_attachment_picker.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_attachment_tile.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_audio_attachment_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_composer_pickers.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_mention_autocomplete.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_post_card.dart';
import 'package:image_picker/image_picker.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_quote_card.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_schedule_dialog.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_video_player_card.dart';
import 'package:alphajournal/features/journal/data/journal_repository.dart';
import 'package:alphajournal/features/notes/data/notes_repository.dart';
import 'package:alphajournal/features/strategies/data/strategies_repository.dart';
import 'package:uuid/uuid.dart';

// ---------------------------------------------------------------------------
// Composer Creation Mode
// ---------------------------------------------------------------------------

enum ComposerMode { post, tradeSetup, chart, poll, attachment }

// ---------------------------------------------------------------------------
// CommunityComposerCard
// ---------------------------------------------------------------------------

/// A responsive, multi-step Bloomberg/Twitter Pro-grade composer card for alphajournal.
///
/// Features:
/// - Multiple creation modes: Quick Post, Structured Trade Setup, Chart & Vision, Poll, Workspace Attachment.
/// - Live "Preview Mode" toggle: Preview how the post card renders in the feed before publishing.
/// - Live Risk:Reward computation badge and visual proportional category bar.
/// - Instrument selector: Cash Equity, Index Futures, Options Buying, Options Selling, Crypto Perp.
/// - Market Bias, Horizon / Timeframe, and Conviction level selectors.
/// - Integrated `@mentions`, `#hashtags`, and `$cashtags` autocomplete overlay.
/// - Trending tickers and hashtags intelligence bar with instant click-to-append.
/// - Screenshot & chart upload dropzone with technical pattern presets.
/// - Ready-made trader templates (Morning Outlook, Breakout Thesis, Trade Review, Educational).
/// - Interactive poll setup with 2-5 choices, duration, and multi-select toggle.
/// - Character progress ring meter and reply audience management.
class CommunityComposerCard extends StatefulWidget {
  const CommunityComposerCard({
    super.key,
    required this.author,
    required this.repository,
    this.initialMode = ComposerMode.post,
    this.hintText =
        "What's happening? Share a setup, thesis, or trading lesson…",
    this.onPostCreated,
    this.quotedPost,
    this.postToEdit,
    this.initialTopic,
    this.onClose,
    this.compact = false,
    this.isDrawerTile = false,
    this.writingAssistant,
    this.chartDetector,
  });

  final CommunityChartDetector? chartDetector;
  final ComposerMode initialMode;
  final CommunityWritingAssistant? writingAssistant;
  final CommunityAuthor author;
  final CommunityRepository repository;
  final String hintText;
  final VoidCallback? onPostCreated;
  final CommunityPost? quotedPost;
  final CommunityPost? postToEdit;
  final String? initialTopic;
  final VoidCallback? onClose;

  /// When true the textarea starts at 1 row.
  final bool compact;

  /// When true (or on mobile screens), renders as a bottom drawer tile card
  /// with rounded top corners, sharp bottom corners, and a top drag handle.
  final bool isDrawerTile;

  @override
  State<CommunityComposerCard> createState() => _CommunityComposerCardState();
}

class _CommunityComposerCardState extends State<CommunityComposerCard> {
  // ---- Active Mode & Live Preview -------------------------------------------
  ComposerMode _activeMode = ComposerMode.post;
  bool _isPreviewMode = false;

  // ---- Core body -----------------------------------------------------------
  final TextEditingController _bodyCtrl = TextEditingController();
  String _body = '';

  // ---- Attached tickers & tags ---------------------------------------------
  final List<String> _tickers = <String>[];
  final List<String> _tags = <String>[];

  // ---- Attached images & screenshots ---------------------------------------
  final List<String> _imageUrls = <String>[];
  final Map<String, CompressedAttachment> _preparedImages = {};
  final Map<String, String> _uploadedImages = {};
  String _uploadBatchId = const Uuid().v4();
  String? _attachmentError;
  String _preparingLabel = 'Preparing images...';
  final TextEditingController _chartUrlCtrl = TextEditingController();

  // ---- Attached record (note, journal, strategy) ---------------------------
  AppWritingPostAttachment? _attachment;

  // ---- Linked / Quoted community post --------------------------------------
  CommunityPost? _linkedQuotedPost;

  // ---- Attached Video (YouTube, Vimeo, Dailymotion, Twitch, MP4/WebM) ------
  String? _videoUrl;

  // ---- Community Topic / Sub-community tag ---------------------------------
  String? _selectedTopic;

  // ---- Attached Audio Clip (MP3, M4A, WAV, AAC, OGG, WebM, FLAC) -----------
  CommunityAudioAttachment? _audioAttachment;
  Uint8List? _pendingAudioBytes;
  String? _pendingAudioFilename;
  String? _uploadedAudioUrl;
  Uint8List? _pendingAudioCoverBytes;
  String? _pendingAudioCoverFilename;
  String? _uploadedAudioCoverUrl;

  CommunityPost? get _effectiveQuotedPost =>
      _linkedQuotedPost ?? widget.quotedPost;

  // ---- Advanced Composer Additions -----------------------------------------
  CommunitySentiment? _sentiment;
  String? _timeframe;
  String? _conviction;
  DateTime? _scheduledFor;
  CommunityReplyAudience _replyAudience = CommunityReplyAudience.everyone;

  static const Map<String, String> _timeframeToTag = <String, String>{
    '15m Scalp': '15mScalp',
    'Intraday': 'Intraday',
    'Daily Swing': 'DailySwing',
    'Weekly Macro': 'WeeklyMacro',
  };

  static const Map<String, String> _convictionToTag = <String, String>{
    'Speculative': 'Speculative',
    'Standard': 'StandardConviction',
    'High Conviction 🔥': 'HighConviction',
  };

  // ---- Trade setup form ----------------------------------------------------
  String _instrumentType = 'Cash Equity';
  final TextEditingController _setupTickerCtrl = TextEditingController();
  String _tradeSetupSide = 'LONG';
  final TextEditingController _setupEntryCtrl = TextEditingController();
  final TextEditingController _setupExitCtrl = TextEditingController();
  final TextEditingController _setupSlCtrl = TextEditingController();
  final TextEditingController _setupTargetCtrl = TextEditingController();
  final TextEditingController _setupCandlesCtrl = TextEditingController();
  String? _candleError;
  final TextEditingController _setupCatalystCtrl = TextEditingController();

  // ---- Dynamic Poll form (2 to 5 options) -----------------------------------
  final TextEditingController _pollQuestionCtrl = TextEditingController();
  final List<TextEditingController> _pollOptionControllers =
      <TextEditingController>[TextEditingController(), TextEditingController()];
  Duration _pollDuration = const Duration(hours: 24);
  bool _pollAllowMultiple = false;

  // ---- Ticker dialog input -------------------------------------------------
  final TextEditingController _tickerInputCtrl = TextEditingController();

  // ---- Submission state ----------------------------------------------------
  bool _submitting = false;

  // ---- Static Presets & Templates ------------------------------------------
  static const List<String> _trendingCashtags = <String>[
    'NIFTY',
    'BANKNIFTY',
    'RELIANCE',
    'HDFCBANK',
    'BTC',
    'TSLA',
    'GOLD',
  ];

  static const List<String> _trendingHashtags = <String>[
    'Breakout',
    'PriceAction',
    'OptionsSelling',
    'EarningsPlay',
    'RiskManagement',
    'Scalping',
  ];

  static const List<({String title, IconData icon, String text})> _templates = [
    (
      title: 'Daily Market Outlook',
      icon: Icons.wb_sunny_outlined,
      text:
          "📊 **Daily Market Outlook**\n\n• Key Support & Resistance: \n• Macro Trigger / FII Flow: \n• Sector in Focus: \n• Trading Bias for Today: ",
    ),
    (
      title: 'Breakout Trade Thesis',
      icon: Icons.trending_up_rounded,
      text:
          "🚀 **Breakout Setup Thesis**\n\n• Technical Catalyst: \n• Volume Confirmation: \n• Invalidation Level: \n• Primary Target: ",
    ),
    (
      title: 'Trade Journal Post-Mortem',
      icon: Icons.menu_book_rounded,
      text:
          "📝 **Trade Execution Review**\n\n• Setup Executed: \n• What Went Well: \n• Slippage / Mistake: \n• Key Lesson for Next Session: ",
    ),
    (
      title: 'Educational Playbook',
      icon: Icons.school_outlined,
      text:
          "💡 **Trader Education Playbook**\n\n• Concept: \n• Common Retail Trap: \n• High-Probability Entry Trigger: \n• Capital Preservation Rule: ",
    ),
  ];

  static const List<({String name, String url})> _sampleChartPresets = [
    (
      name: 'Bull Flag Breakout',
      url:
          'https://images.unsplash.com/photo-1611974789855-9c2a0a7236a3?w=800&auto=format&fit=crop&q=80',
    ),
    (
      name: 'Order Block Sweep',
      url:
          'https://images.unsplash.com/photo-1642543492481-44e81e3914a7?w=800&auto=format&fit=crop&q=80',
    ),
    (
      name: 'Volume Weighted Reversal',
      url:
          'https://images.unsplash.com/photo-1590283603385-17ffb3a7f29f?w=800&auto=format&fit=crop&q=80',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _activeMode = widget.initialMode;
    if (widget.initialTopic != null && widget.initialTopic!.trim().isNotEmpty) {
      _selectedTopic = widget.initialTopic!.trim();
    }
    _initFromPostToEdit();
    _bodyCtrl.addListener(_onBodyChanged);
    _setupEntryCtrl.addListener(_onSetupPricesChanged);
    _setupSlCtrl.addListener(_onSetupPricesChanged);
    _setupTargetCtrl.addListener(_onSetupPricesChanged);
  }

  void _initFromPostToEdit() {
    final p = widget.postToEdit;
    if (p == null) return;

    _bodyCtrl.text = p.body;
    _body = p.body;
    _tickers.addAll(p.tickers);
    for (final String tag in p.tags) {
      final String? matchedTf = _timeframeToTag.entries
          .where((e) => e.value.toLowerCase() == tag.toLowerCase())
          .map((e) => e.key)
          .firstOrNull;
      if (matchedTf != null) {
        _timeframe = matchedTf;
        continue;
      }
      final String? matchedConv = _convictionToTag.entries
          .where((e) => e.value.toLowerCase() == tag.toLowerCase())
          .map((e) => e.key)
          .firstOrNull;
      if (matchedConv != null) {
        _conviction = matchedConv;
        continue;
      }
      _tags.add(tag);
    }
    _imageUrls.addAll(p.effectiveImageUrls);
    _attachment = p.attachment;
    _linkedQuotedPost = p.quoted;
    _videoUrl = p.videoUrl;
    _selectedTopic = p.topic ?? _selectedTopic;
    _audioAttachment = p.audioAttachment;
    _sentiment = p.sentiment;
    _replyAudience = p.replyAudience;
    _scheduledFor = p.scheduledFor;

    if (p.tradeSetup != null) {
      _activeMode = ComposerMode.tradeSetup;
      final ts = p.tradeSetup!;
      _candlesFromImage = ts.candlesFromImage;
      if (ts.candles.isNotEmpty) {
        _setupCandlesCtrl.text = const JsonEncoder.withIndent('  ').convert([
          for (final c in ts.candles)
            {
              'time': c.time.toIso8601String(),
              'open': c.open,
              'high': c.high,
              'low': c.low,
              'close': c.close,
              'volume': c.volume,
            },
        ]);
      }
      _setupTickerCtrl.text = ts.ticker;
      _tradeSetupSide = ts.side;
      _setupEntryCtrl.text = ts.entry;
      if (ts.exit != null) _setupExitCtrl.text = ts.exit!;
      if (ts.stopLoss != null) _setupSlCtrl.text = ts.stopLoss!;
      if (ts.target != null) _setupTargetCtrl.text = ts.target!;
    } else if (p.poll != null) {
      _activeMode = ComposerMode.poll;
      final poll = p.poll!;
      _pollQuestionCtrl.text = poll.question;
      _pollAllowMultiple = poll.allowMultiple;
      _pollOptionControllers.clear();
      for (final opt in poll.options) {
        _pollOptionControllers.add(TextEditingController(text: opt.text));
      }
    } else if (p.attachment != null) {
      _activeMode = ComposerMode.attachment;
    } else if (_imageUrls.isNotEmpty) {
      _activeMode = ComposerMode.chart;
    } else {
      _activeMode = ComposerMode.post;
    }
  }

  void _onBodyChanged() {
    if (_body != _bodyCtrl.text) {
      setState(() => _body = _bodyCtrl.text);
    }
  }

  void _onSetupPricesChanged() {
    if (_activeMode == ComposerMode.tradeSetup) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    if (!_submitting) {
      unawaited(
        widget.repository.discardUnusedAttachments(
          _uploadedImages.values.toList(),
        ),
      );
    }
    _bodyCtrl.removeListener(_onBodyChanged);
    _setupEntryCtrl.removeListener(_onSetupPricesChanged);
    _setupSlCtrl.removeListener(_onSetupPricesChanged);
    _setupTargetCtrl.removeListener(_onSetupPricesChanged);

    _bodyCtrl.dispose();
    _chartUrlCtrl.dispose();
    _setupTickerCtrl.dispose();
    _setupEntryCtrl.dispose();
    _setupExitCtrl.dispose();
    _setupSlCtrl.dispose();
    _setupTargetCtrl.dispose();
    _setupCatalystCtrl.dispose();
    _setupCandlesCtrl.dispose();
    _tickerInputCtrl.dispose();
    _pollQuestionCtrl.dispose();
    for (final ctrl in _pollOptionControllers) {
      ctrl.dispose();
    }
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Mentions / Cashtags Autocomplete
  // ---------------------------------------------------------------------------

  String _extractActiveToken() {
    if (_body.isEmpty) return '';
    final selectionEnd = _bodyCtrl.selection.end;
    final textToCursor = selectionEnd >= 0 && selectionEnd <= _body.length
        ? _body.substring(0, selectionEnd)
        : _body;
    final lastSpace = textToCursor.lastIndexOf(RegExp(r'[\s\n]'));
    final token = lastSpace == -1
        ? textToCursor
        : textToCursor.substring(lastSpace + 1);
    if (token.startsWith('@') ||
        token.startsWith('\$') ||
        token.startsWith('#')) {
      return token;
    }
    return '';
  }

  void _replaceActiveToken(String replacement) {
    final selectionEnd = _bodyCtrl.selection.end;
    final textToCursor =
        selectionEnd >= 0 && selectionEnd <= _bodyCtrl.text.length
        ? _bodyCtrl.text.substring(0, selectionEnd)
        : _bodyCtrl.text;
    final lastSpace = textToCursor.lastIndexOf(RegExp(r'[\s\n]'));
    final prefix = lastSpace == -1
        ? ''
        : textToCursor.substring(0, lastSpace + 1);
    final remaining = selectionEnd >= 0 && selectionEnd <= _bodyCtrl.text.length
        ? _bodyCtrl.text.substring(selectionEnd)
        : '';
    final newText = '$prefix$replacement $remaining';
    _bodyCtrl.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(
        offset: prefix.length + replacement.length + 1,
      ),
    );
    setState(() => _body = newText);
  }

  // ---------------------------------------------------------------------------
  // Tickers & Tags Quick Add Helpers
  // ---------------------------------------------------------------------------

  void _removeTicker(String ticker) {
    setState(() => _tickers.remove(ticker));
  }

  void _addTicker(String raw) {
    final String t = raw.trim().toUpperCase().replaceAll(
      RegExp(r'[^A-Z0-9&]'),
      '',
    );
    if (t.isEmpty || _tickers.contains(t)) return;
    setState(() {
      _tickers.add(t);
    });
  }

  void _removeTag(String tag) {
    setState(() => _tags.remove(tag));
  }

  void _addTag(String raw) {
    final String t = raw.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '');
    if (t.isEmpty || _tags.contains(t)) return;
    setState(() {
      _tags.add(t);
    });
  }

  void _formatMarkdown(UiEditorAction action) {
    final selection = _bodyCtrl.selection;
    final start = selection.isValid ? selection.start : _bodyCtrl.text.length;
    final end = selection.isValid ? selection.end : start;
    final selected = _bodyCtrl.text.substring(start, end);
    final (before, after, placeholder) = switch (action) {
      UiEditorAction.bold => ('**', '**', 'bold text'),
      UiEditorAction.italic => ('*', '*', 'italic text'),
      UiEditorAction.heading => ('## ', '', 'Heading'),
      UiEditorAction.bulletList => ('- ', '', 'List item'),
      UiEditorAction.quote => ('> ', '', 'Quote'),
      UiEditorAction.link => ('[', '](https://)', 'link text'),
      _ => ('', '', ''),
    };
    final block = [
      UiEditorAction.heading,
      UiEditorAction.bulletList,
      UiEditorAction.quote,
    ].contains(action);
    final prefix = block && start > 0 && _bodyCtrl.text[start - 1] != '\n'
        ? '\n$before'
        : before;
    final content = selected.isEmpty ? placeholder : selected;
    _bodyCtrl.value = TextEditingValue(
      text: _bodyCtrl.text.replaceRange(start, end, '$prefix$content$after'),
      selection: TextSelection(
        baseOffset: start + prefix.length,
        extentOffset: start + prefix.length + content.length,
      ),
    );
  }

  void _applyTemplate(String templateText) {
    _bodyCtrl.text = templateText;
    _bodyCtrl.selection = TextSelection.collapsed(offset: templateText.length);
    setState(() => _body = templateText);
    UiToast.show(
      context,
      title: 'Template Applied',
      message: 'Fill in your trading thesis.',
      intent: UiIntent.info,
    );
  }

  // ---------------------------------------------------------------------------
  // Inline AI-Assist Actions
  // ---------------------------------------------------------------------------

  bool _aiBusy = false;

  void _aiPolishThesis() => _runWritingAssistant(CommunityWritingAction.polish);
  void _aiAutoTagTickers() =>
      _runWritingAssistant(CommunityWritingAction.tickers);
  void _aiFormatSetup() => _runWritingAssistant(CommunityWritingAction.setup);
  void _aiAddBullBearCatalysts() =>
      _runWritingAssistant(CommunityWritingAction.catalysts);

  Future<void> _runWritingAssistant(CommunityWritingAction action) async {
    if (_aiBusy || _submitting) return;
    final aiAllowed = await CustomerLimitations.checkCanUseAi(
      context,
      featureLabel: 'Community Writing Assistant',
    );
    if (!aiAllowed || !mounted) return;
    final original = _bodyCtrl.text;
    final originalSetup = <String, String>{
      'ticker': _setupTickerCtrl.text,
      'entry': _setupEntryCtrl.text,
      'stopLoss': _setupSlCtrl.text,
      'target': _setupTargetCtrl.text,
      'invalidation': _setupCatalystCtrl.text,
    };
    setState(() => _aiBusy = true);
    try {
      final suggestion =
          await (widget.writingAssistant ?? CommunityWritingAssistant())
              .suggest(action: action, draft: original, setup: originalSetup);
      if (!mounted) return;
      final apply = await UiDialog.show<bool>(
        context,
        maxWidth: 640,
        child: UiDialog(
          title: 'Review AI suggestion',
          description: 'Check the wording and supplied levels before applying.',
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              SelectableText(suggestion.body, style: context.uiText.body),
              if (suggestion.tickers.isNotEmpty) ...[
                UiGap.v(context.ui.spacing.sm),
                Wrap(
                  spacing: context.sp(context.ui.spacing.xs),
                  children: [
                    for (final ticker in suggestion.tickers)
                      UiBadge(label: ticker),
                  ],
                ),
              ],
              if (action == CommunityWritingAction.setup) ...[
                UiGap.v(context.ui.spacing.sm),
                for (final entry in suggestion.setup.entries)
                  Text(
                    '${entry.key}: ${entry.value}',
                    style: context.uiText.body,
                  ),
              ],
            ],
          ),
          actions: [
            UiButton(
              label: 'Discard',
              variant: UiVariant.ghost,
              onPressed: () => Navigator.of(context).pop(false),
            ),
            UiButton(
              label: 'Apply suggestion',
              onPressed: () => Navigator.of(context).pop(true),
            ),
          ],
        ),
      );
      if (!mounted || apply != true) return;
      if (_bodyCtrl.text != original ||
          _setupTickerCtrl.text != originalSetup['ticker'] ||
          _setupEntryCtrl.text != originalSetup['entry'] ||
          _setupSlCtrl.text != originalSetup['stopLoss'] ||
          _setupTargetCtrl.text != originalSetup['target'] ||
          _setupCatalystCtrl.text != originalSetup['invalidation']) {
        UiToast.show(
          context,
          title: 'Draft changed',
          message: 'Run the assistant again to include your latest edits.',
          intent: UiIntent.warning,
        );
        return;
      }
      setState(() {
        _bodyCtrl.text = suggestion.body;
        _bodyCtrl.selection = TextSelection.collapsed(
          offset: suggestion.body.length,
        );
        _body = suggestion.body;
        for (final ticker in suggestion.tickers) {
          if (!_tickers.contains(ticker)) _tickers.add(ticker);
        }
        if (action == CommunityWritingAction.setup) {
          _activeMode = ComposerMode.tradeSetup;
          final fields = <String, TextEditingController>{
            'ticker': _setupTickerCtrl,
            'entry': _setupEntryCtrl,
            'stopLoss': _setupSlCtrl,
            'target': _setupTargetCtrl,
            'invalidation': _setupCatalystCtrl,
          };
          for (final entry in suggestion.setup.entries) {
            fields[entry.key]?.text = entry.value;
          }
        }
      });
    } catch (error) {
      if (mounted) {
        UiToast.show(
          context,
          title: 'AI assistant unavailable',
          message: error is StateError
              ? error.message
              : 'Could not prepare a suggestion. Your draft is unchanged; please try again.',
          intent: UiIntent.warning,
        );
      }
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  final Map<String, CommunityChartDetection> _chartSuggestions = {};
  bool _candlesFromImage = false;
  String? _chartDetectionError;

  Future<void> _inspectChartImage(String image) async {
    if (widget.chartDetector == null && !SupabaseConfig.isConfigured) return;
    setState(() {
      _preparingLabel = 'Reading chart details…';
      _chartDetectionError = null;
    });
    try {
      final detection = await (widget.chartDetector ?? CommunityChartDetector())
          .detect(image);
      if (!mounted || !_imageUrls.contains(image)) return;
      if (detection.isChart) {
        setState(() => _chartSuggestions[image] = detection);
      }
    } catch (_) {
      if (mounted && _imageUrls.contains(image)) {
        setState(
          () => _chartDetectionError =
              'Chart detection is unavailable. Your image is attached; you can enter the setup manually.',
        );
      }
    }
  }

  void _applyDetectedChart(String image, CommunityChartDetection detection) {
    setState(() {
      final fields = <String, TextEditingController>{
        'ticker': _setupTickerCtrl,
        'entry': _setupEntryCtrl,
        'stopLoss': _setupSlCtrl,
        'target': _setupTargetCtrl,
      };
      final currentTicker = _setupTickerCtrl.text.trim().toUpperCase();
      final detectedTicker = detection.setup['ticker'];
      if (currentTicker.isNotEmpty &&
          detectedTicker != null &&
          currentTicker != detectedTicker) {
        _chartDetectionError =
            'This chart is for $detectedTicker. Clear the existing setup before importing a different symbol.';
        return;
      }
      final emptyExecution =
          _setupEntryCtrl.text.trim().isEmpty &&
          _setupSlCtrl.text.trim().isEmpty &&
          _setupTargetCtrl.text.trim().isEmpty;
      for (final field in fields.entries) {
        if (field.value.text.trim().isEmpty &&
            detection.setup[field.key] != null) {
          field.value.text = detection.setup[field.key]!;
        }
      }
      if (emptyExecution && detection.setup['side'] != null) {
        _tradeSetupSide = detection.setup['side']!;
      }
      if (_setupCandlesCtrl.text.trim().isEmpty &&
          detection.candles.isNotEmpty) {
        _setupCandlesCtrl.text = detection.candleJson;
        _candlesFromImage = true;
      }
      if (detectedTicker != null && !_tickers.contains(detectedTicker)) {
        _tickers.add(detectedTicker);
      }
      _activeMode = ComposerMode.tradeSetup;
      _chartSuggestions.remove(image);
      _chartDetectionError = null;
    });
  }

  bool _isUploadingChart = false;

  Future<void> _pickAndUploadChart() async {
    if (_isUploadingChart || _submitting) return;
    setState(() {
      _isUploadingChart = true;
      _attachmentError = null;
    });
    try {
      final picked = await ImagePicker().pickMultiImage(
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 88,
        limit: 4,
      );
      const int maxRawImageBytes = 15 * 1024 * 1024;
      for (var index = 0; index < picked.length; index++) {
        if (!mounted) return;
        setState(
          () => _preparingLabel =
              'Preparing image ${index + 1} of ${picked.length}...',
        );
        // Yield a frame so the loading label paints smoothly before decoding.
        await Future<void>.delayed(Duration.zero);
        final file = picked[index];
        try {
          if (await file.length() > maxRawImageBytes) {
            throw const FormatException('Each image must be 15 MB or smaller.');
          }
          final image = await AttachmentCompressionService.compressAttachment(
            bytes: await file.readAsBytes(),
            filename: file.name,
            mimeType: file.mimeType,
          );
          if (!image.isImage) {
            throw const FormatException('Select an image file.');
          }
          if (!mounted) return;
          final preview =
              'data:${image.mimeType};base64,${base64Encode(image.bytes)}';
          if (_imageUrls.contains(preview)) continue;
          setState(() {
            _preparedImages[preview] = image;
            _imageUrls.add(preview);
          });
          // Run optional AI chart detection in the background so attaching
          // images never blocks or hangs the composer UI.
          unawaited(_inspectChartImage(preview));
        } catch (error) {
          if (!mounted) return;
          setState(() {
            _attachmentError =
                '${_attachmentError == null ? '' : '$_attachmentError\n'}${file.name}: $error';
          });
        }
      }
    } catch (error) {
      if (mounted) setState(() => _attachmentError = '$error');
    } finally {
      if (mounted) setState(() => _isUploadingChart = false);
    }
  }

  Future<List<String>> _uploadPreparedImages() async {
    final result = <String>[];
    for (final url in List<String>.of(_imageUrls)) {
      final image = _preparedImages[url];
      if (image == null) {
        result.add(url);
        continue;
      }
      final digestHex = await AttachmentCompressionService.computeSha256Hex(
        image.bytes,
      );
      final uploaded =
          _uploadedImages[url] ??
          await widget.repository.uploadAttachment(
            postId: _uploadBatchId,
            bytes: image.bytes,
            filename: '$digestHex.webp',
            alreadyCompressed: true,
            contentType: image.mimeType,
          );
      _uploadedImages[url] = uploaded;
      result.add(uploaded);
    }
    return result;
  }

  void _addImageUrl(String url) {
    if (_submitting || _isUploadingChart) return;
    final clean = url.trim();
    if (clean.isEmpty || _imageUrls.contains(clean)) return;
    final uri = Uri.tryParse(clean);
    if (uri == null ||
        !['https', 'http'].contains(uri.scheme) ||
        uri.host.isEmpty) {
      setState(
        () => _attachmentError =
            'Enter a valid image URL beginning with https://.',
      );
      return;
    }
    setState(() {
      _imageUrls.add(clean);
      _chartUrlCtrl.clear();
      _attachmentError = null;
    });
  }

  void _removeImageUrl(String url) {
    if (_submitting) return;
    final uploaded = _uploadedImages.remove(url);
    if (uploaded != null) {
      unawaited(widget.repository.discardUnusedAttachments(<String>[uploaded]));
    }
    setState(() {
      _imageUrls.remove(url);
      _preparedImages.remove(url);
      _chartSuggestions.remove(url);
    });
  }

  // ---------------------------------------------------------------------------
  // Trade Setup & Poll Builders
  // ---------------------------------------------------------------------------

  bool get _setupFormFilled =>
      _setupTickerCtrl.text.trim().isNotEmpty &&
      _setupEntryCtrl.text.trim().isNotEmpty;

  CommunityTradeSetup? get _buildTradeSetup {
    if (_activeMode != ComposerMode.tradeSetup || !_setupFormFilled) {
      return null;
    }
    final previous = widget.postToEdit?.tradeSetup;
    final sameExecution =
        previous != null &&
        previous.ticker == _setupTickerCtrl.text.trim().toUpperCase() &&
        previous.side == _tradeSetupSide &&
        previous.entry == _setupEntryCtrl.text.trim() &&
        (previous.exit ?? '') == _setupExitCtrl.text.trim() &&
        (previous.stopLoss ?? '') == _setupSlCtrl.text.trim() &&
        (previous.target ?? '') == _setupTargetCtrl.text.trim();
    return CommunityTradeSetup(
      ticker: _setupTickerCtrl.text.trim().toUpperCase(),
      side: _tradeSetupSide,
      entry: _setupEntryCtrl.text.trim(),
      exit: _setupExitCtrl.text.trim().isEmpty
          ? null
          : _setupExitCtrl.text.trim(),
      stopLoss: _setupSlCtrl.text.trim().isEmpty
          ? null
          : _setupSlCtrl.text.trim(),
      target: _setupTargetCtrl.text.trim().isEmpty
          ? null
          : _setupTargetCtrl.text.trim(),
      candles: _previewCandles,
      candlesFromImage: _candlesFromImage,
      rMultiple: sameExecution ? previous.rMultiple : null,
      pnl: sameExecution ? previous.pnl : null,
      isWin: sameExecution ? previous.isWin : null,
    );
  }

  List<UiCandle> get _previewCandles {
    try {
      return _parseSetupCandles();
    } on FormatException {
      return const <UiCandle>[];
    }
  }

  List<UiCandle> _parseSetupCandles() {
    final text = _setupCandlesCtrl.text.trim();
    if (text.isEmpty) return const <UiCandle>[];
    final decoded = jsonDecode(text);
    if (decoded is! List) {
      throw const FormatException('Enter an array of OHLC candles.');
    }
    final candles = <UiCandle>[];
    for (final row in decoded) {
      if (row is! Map) {
        throw const FormatException('Each candle must be an object.');
      }
      double number(String key, {double? fallback}) {
        final value = row[key];
        final parsed = value is num
            ? value.toDouble()
            : double.tryParse('$value');
        if (value == null && fallback != null) return fallback;
        if (parsed == null || !parsed.isFinite) {
          throw FormatException('Invalid $key value.');
        }
        return parsed;
      }

      final time = DateTime.tryParse('${row['time']}');
      if (time == null) {
        throw const FormatException('Each candle needs a valid time.');
      }
      final open = number('open'),
          high = number('high'),
          low = number('low'),
          close = number('close');
      final volume = number('volume', fallback: 0);
      if (low > high ||
          open < low ||
          open > high ||
          close < low ||
          close > high ||
          volume < 0) {
        throw const FormatException(
          'High and low must contain open and close; volume cannot be negative.',
        );
      }
      candles.add(
        UiCandle(
          time: time,
          open: open,
          high: high,
          low: low,
          close: close,
          volume: volume,
        ),
      );
    }
    candles.sort((a, b) => a.time.compareTo(b.time));
    return candles;
  }

  CommunityPoll? get _buildPoll {
    if (_activeMode != ComposerMode.poll ||
        _pollQuestionCtrl.text.trim().isEmpty) {
      return null;
    }
    final validOptions = _pollOptionControllers
        .map((c) => c.text.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    if (validOptions.length < 2) return null;

    final uuid = const Uuid();
    return CommunityPoll(
      id: uuid.v4(),
      question: _pollQuestionCtrl.text.trim(),
      options: [
        for (int i = 0; i < validOptions.length; i++)
          CommunityPollOption(id: uuid.v4(), text: validOptions[i], votes: 0),
      ],
      expiresAt: DateTime.now().add(_pollDuration),
      allowMultiple: _pollAllowMultiple,
      authorId: widget.author.id,
      authorDisplayName: widget.author.displayName,
      authorAvatarUrl: widget.author.avatarUrl,
    );
  }

  CommunityPost _buildPreviewPost() {
    final original = widget.postToEdit;
    final Set<String> previewTickers = <String>{
      ..._tickers.map((t) => t.replaceAll(r'$', '').toUpperCase()),
    };
    if (_setupTickerCtrl.text.trim().isNotEmpty) {
      previewTickers.add(
        _setupTickerCtrl.text.trim().replaceAll(r'$', '').toUpperCase(),
      );
    }
    final tickerMatches = RegExp(
      r'(?<![\$\w])\$([A-Za-z\^][A-Za-z0-9\.\-\_\^\=]{0,9})\b(?!\$)',
    ).allMatches(_body);
    for (final m in tickerMatches) {
      final sym = m.group(1)?.toUpperCase();
      if (sym != null && sym.isNotEmpty) {
        previewTickers.add(sym);
      }
    }
    final Set<String> previewTags = <String>{
      ..._tags.map((t) => t.replaceAll('#', '')),
      if (_timeframe != null && _timeframeToTag.containsKey(_timeframe))
        _timeframeToTag[_timeframe!]!,
      if (_conviction != null && _convictionToTag.containsKey(_conviction))
        _convictionToTag[_conviction!]!,
    };
    final tagMatches = RegExp(
      r'(?<!\w)#([A-Za-z0-9_]{1,30})\b',
    ).allMatches(_body);
    for (final m in tagMatches) {
      final tag = m.group(1);
      if (tag != null && tag.isNotEmpty) {
        previewTags.add(tag);
      }
    }

    return CommunityPost(
      id: original?.id ?? 'preview_draft',
      author: widget.author,
      body: _body.isEmpty
          ? 'Your market thesis and analysis will appear here...'
          : _body,
      createdAt: original?.createdAt ?? (_scheduledFor ?? DateTime.now()),
      tickers: List<String>.unmodifiable(previewTickers),
      tags: List<String>.unmodifiable(previewTags),
      topic: _selectedTopic,
      tradeSetup: _buildTradeSetup,
      attachment: _attachment,
      poll: _buildPoll,
      quoted: _effectiveQuotedPost,
      sentiment: _sentiment,
      replyAudience: _replyAudience,
      imageUrls: List<String>.unmodifiable(_imageUrls),
      imageUrl: _imageUrls.isNotEmpty ? _imageUrls.first : null,
      videoUrl: _videoUrl,
      audioAttachment: _audioAttachment,
      scheduledFor: _scheduledFor,
      likes: original?.likes ?? 0,
      comments: original?.comments ?? 0,
      reposts: original?.reposts ?? 0,
      views: original?.views ?? 0,
      isEdited: widget.postToEdit != null,
      editedAt: widget.postToEdit != null ? DateTime.now() : null,
    );
  }

  // ---------------------------------------------------------------------------
  // Submission
  // ---------------------------------------------------------------------------

  Future<void> _submit() async {
    if (_submitting || _isUploadingChart) return;
    final String body = _body.trim();
    final bool hasSetup =
        _activeMode == ComposerMode.tradeSetup && _setupFormFilled;
    final bool hasPoll = _activeMode == ComposerMode.poll && _buildPoll != null;
    final bool hasImages = _imageUrls.isNotEmpty;
    final bool hasAttachment = _attachment != null;
    final bool hasQuotedPost = _effectiveQuotedPost != null;
    final bool hasVideo = _videoUrl != null && _videoUrl!.trim().isNotEmpty;
    final bool hasAudio = _audioAttachment != null;

    if (body.isEmpty &&
        !hasSetup &&
        !hasPoll &&
        !hasImages &&
        !hasAttachment &&
        !hasQuotedPost &&
        !hasVideo &&
        !hasAudio) {
      UiToast.show(
        context,
        title: 'Empty Post',
        message: 'Please write your thesis or fill out a trade setup.',
        intent: UiIntent.warning,
      );
      return;
    }

    if (_submitting) return;
    if (widget.postToEdit == null) {
      final postAllowed = await CustomerLimitations.checkCanCreateCommunityPost(
        context,
        todayPostCount: widget.repository.todayPostCountForAuthor(
          widget.author.id,
        ),
      );
      if (!postAllowed || !mounted) return;
    }
    if (hasSetup) {
      try {
        _parseSetupCandles();
      } on FormatException catch (error) {
        setState(() => _candleError = error.message);
        return;
      }
    }

    setState(() => _submitting = true);
    AppLinkRef? publishedHere;
    try {
      final finalBody = body.isEmpty
          ? (hasSetup
                ? 'Shared setup for \$${_setupTickerCtrl.text.trim().toUpperCase()}'
                : 'Shared market analysis')
          : body;

      final Set<String> allTickers = <String>{
        ..._tickers.map((t) => t.replaceAll(r'$', '').toUpperCase()),
      };
      if (hasSetup && _setupTickerCtrl.text.trim().isNotEmpty) {
        allTickers.add(
          _setupTickerCtrl.text.trim().replaceAll(r'$', '').toUpperCase(),
        );
      }
      final tickerMatches = RegExp(
        r'(?<![\$\w])\$([A-Za-z\^][A-Za-z0-9\.\-\_\^\=]{0,9})\b(?!\$)',
      ).allMatches(finalBody);
      for (final m in tickerMatches) {
        final sym = m.group(1)?.toUpperCase();
        if (sym != null && sym.isNotEmpty) {
          allTickers.add(sym);
        }
      }

      final Set<String> allTags = <String>{
        ..._tags.map((t) => t.replaceAll('#', '')),
        if (_timeframe != null && _timeframeToTag.containsKey(_timeframe))
          _timeframeToTag[_timeframe!]!,
        if (_conviction != null && _convictionToTag.containsKey(_conviction))
          _convictionToTag[_conviction!]!,
      };
      final tagMatches = RegExp(
        r'(?<!\w)#([A-Za-z0-9_]{1,30})\b',
      ).allMatches(finalBody);
      for (final m in tagMatches) {
        final tag = m.group(1);
        if (tag != null && tag.isNotEmpty) {
          allTags.add(tag);
        }
      }

      if (_effectiveQuotedPost != null && !_effectiveQuotedPost!.isPublic) {
        throw StateError('Publish the original post before quoting it.');
      }
      if (_attachment != null) {
        final fresh = await WorkspaceAttachmentService().resolve(
          _attachment!.source,
          requireOwner: true,
        );
        if (fresh == null) {
          throw StateError('The attached record no longer exists.');
        }
        _attachment = fresh;
      }
      if (!mounted) return;
      if (_attachment != null && _attachment!.requiresPublication) {
        final bool accepted = await UiDialog.confirm(
          context,
          title: 'Publish the attached record?',
          description:
              'Posting this attachment makes the complete attached record public. Review its content before sharing. Linked private records remain private.',
          confirmLabel: 'Publish and post',
        );
        if (!accepted || !mounted) {
          if (mounted) {
            setState(() => _submitting = false);
            UiToast.info(
              context,
              title: 'Attachment kept private',
              message:
                  'The post was not published and your private record remains protected.',
            );
          }
          return;
        }
        final AppLinkRef src = _attachment!.source;
        try {
          switch (src.kind) {
            case AppLinkKind.note:
              await NotesRepositoryScope.repository.setVisibility(src.id, true);
              publishedHere = src;
              break;
            case AppLinkKind.strategy:
              await StrategiesRepositoryScope.repository.setVisibility(
                src.id,
                true,
              );
              publishedHere = src;
              break;
            case AppLinkKind.journal:
              await JournalRepositoryScope.repository.setVisibility(
                src.id,
                true,
              );
              publishedHere = src;
              break;
            default:
              break;
          }
        } catch (_) {
          if (mounted) {
            UiToast.show(
              context,
              title: 'Attachment was not published',
              message: 'The post was not sent. Retry or remove the attachment.',
              intent: UiIntent.danger,
            );
          }
          return;
        }
      }

      if (_attachment != null) {
        _attachment = await WorkspaceAttachmentService().resolve(
          _attachment!.source,
          requireOwner: true,
        );
      }
      final imageUrls = await _uploadPreparedImages();
      CommunityAudioAttachment? finalAudio = _audioAttachment;
      if (finalAudio != null &&
          _pendingAudioBytes != null &&
          _pendingAudioBytes!.isNotEmpty) {
        final uploadedUrl =
            _uploadedAudioUrl ??
            await widget.repository.uploadAudioAttachment(
              postId: _uploadBatchId,
              bytes: _pendingAudioBytes!,
              filename: _pendingAudioFilename ?? 'audio_clip.mp3',
              alreadyCompressed: true,
            );
        _uploadedAudioUrl = uploadedUrl;
        finalAudio = finalAudio.copyWith(url: uploadedUrl);
      }
      if (finalAudio != null &&
          _pendingAudioCoverBytes != null &&
          _pendingAudioCoverBytes!.isNotEmpty) {
        try {
          final uploadedCoverUrl =
              _uploadedAudioCoverUrl ??
              await widget.repository.uploadAttachment(
                postId: _uploadBatchId,
                bytes: _pendingAudioCoverBytes!,
                filename: _pendingAudioCoverFilename ?? 'audio_cover.webp',
                alreadyCompressed: true,
                contentType: 'image/webp',
              );
          if (uploadedCoverUrl.trim().isNotEmpty) {
            _uploadedAudioCoverUrl = uploadedCoverUrl;
            finalAudio = finalAudio.copyWith(coverUrl: uploadedCoverUrl);
          }
        } catch (coverError) {
          if (kDebugMode) {
            debugPrint(
              '[CommunityComposerCard] audio cover upload skipped: $coverError',
            );
          }
        }
      }

      try {
        if (widget.postToEdit != null) {
          final p = widget.postToEdit!;
          await widget.repository.editPost(
            p.id,
            finalBody,
            tickers: List<String>.unmodifiable(allTickers),
            tags: List<String>.unmodifiable(allTags),
            topic: _selectedTopic,
            clearTopic: _selectedTopic == null && p.topic != null,
            tradeSetup: _buildTradeSetup,
            clearTradeSetup:
                _activeMode != ComposerMode.tradeSetup && p.tradeSetup != null,
            attachment: _attachment,
            clearAttachment: _attachment == null && p.attachment != null,
            poll: _buildPoll,
            clearPoll: _activeMode != ComposerMode.poll && p.poll != null,
            sentiment: _sentiment,
            clearSentiment: _sentiment == null && p.sentiment != null,
            quoted: _effectiveQuotedPost,
            clearQuoted: _effectiveQuotedPost == null && p.quoted != null,
            videoUrl: _videoUrl,
            clearVideoUrl: _videoUrl == null && p.videoUrl != null,
            audioAttachment: finalAudio,
            clearAudioAttachment:
                finalAudio == null && p.audioAttachment != null,
            replyAudience: _replyAudience,
            imageUrls: imageUrls,
          );

          unawaited(
            widget.repository.discardUnusedAttachments(
              _uploadedImages.values.toList(),
            ),
          );
          if (!mounted) return;
          UiToast.show(
            context,
            title: 'Post Updated',
            message: 'Your post edits have been saved.',
            intent: UiIntent.success,
          );

          widget.onPostCreated?.call();
          return;
        }

        await widget.repository.createPost(
          body: finalBody,
          tickers: List<String>.unmodifiable(allTickers),
          tags: List<String>.unmodifiable(allTags),
          topic: _selectedTopic,
          tradeSetup: _buildTradeSetup,
          attachment: _attachment,
          poll: _buildPoll,
          quoted: _effectiveQuotedPost,
          sentiment: _sentiment,
          replyAudience: _replyAudience,
          scheduledFor: _scheduledFor,
          imageUrl: imageUrls.isNotEmpty ? imageUrls.first : null,
          imageUrls: imageUrls,
          videoUrl: _videoUrl,
          audioAttachment: finalAudio,
          author: widget.author,
        );
      } catch (postSaveError) {
        if (_uploadedImages.isNotEmpty) {
          final stagedUrls = _uploadedImages.values.toList();
          _uploadedImages.clear();
          unawaited(widget.repository.discardUnusedAttachments(stagedUrls));
        }
        rethrow;
      }

      unawaited(
        widget.repository.discardUnusedAttachments(
          _uploadedImages.values.toList(),
        ),
      );
      if (!mounted) return;
      UiToast.show(
        context,
        title: _scheduledFor != null ? 'Scheduled!' : 'Submitted for Review',
        message: _scheduledFor != null
            ? 'Post scheduled for ${_scheduledFor!.hour.toString().padLeft(2, '0')}:${_scheduledFor!.minute.toString().padLeft(2, '0')}'
            : 'Your post has been submitted and is pending approval.',
        intent: UiIntent.success,
      );

      // Reset form state
      setState(() {
        _bodyCtrl.clear();
        _body = '';
        _tickers.clear();
        _tags.clear();
        _imageUrls.clear();
        _preparedImages.clear();
        _uploadedImages.clear();
        _uploadBatchId = const Uuid().v4();
        _chartUrlCtrl.clear();
        _attachment = null;
        _linkedQuotedPost = null;
        _videoUrl = null;
        _selectedTopic = widget.initialTopic;
        _audioAttachment = null;
        _pendingAudioBytes = null;
        _pendingAudioFilename = null;
        _uploadedAudioUrl = null;
        _pendingAudioCoverBytes = null;
        _pendingAudioCoverFilename = null;
        _uploadedAudioCoverUrl = null;
        _sentiment = null;
        _timeframe = null;
        _conviction = null;
        _scheduledFor = null;
        _activeMode = ComposerMode.post;
        _isPreviewMode = false;
        _pollQuestionCtrl.clear();
        for (final c in _pollOptionControllers) {
          c.clear();
        }
        _setupTickerCtrl.clear();
        _setupEntryCtrl.clear();
        _setupExitCtrl.clear();
        _setupSlCtrl.clear();
        _setupTargetCtrl.clear();
        _setupCatalystCtrl.clear();
        _setupCandlesCtrl.clear();
        _candlesFromImage = false;
        _chartSuggestions.clear();
        _chartDetectionError = null;
        _candleError = null;
        _tradeSetupSide = 'LONG';
        _replyAudience = CommunityReplyAudience.everyone;
      });

      widget.onPostCreated?.call();
    } catch (error) {
      if (publishedHere != null) {
        try {
          await WorkspaceAttachmentService().setVisibility(
            publishedHere,
            false,
          );
        } catch (_) {
          if (mounted) {
            UiToast.error(
              context,
              title: 'Review attachment visibility',
              message:
                  'The post failed and the attachment could not be made private again.',
            );
          }
        }
      }
      if (mounted) {
        UiToast.error(context, title: 'Post was not saved', message: '$error');
      }
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      } else {
        unawaited(
          widget.repository.discardUnusedAttachments(
            _uploadedImages.values.toList(),
          ),
        );
      }
    }
  }

  Future<void> _handlePickAttachment() async {
    final AppWritingPostAttachment? picked =
        await CommunityAttachmentPicker.show(
          context,
          repository: widget.repository,
        );
    if (picked != null) {
      setState(() {
        _attachment = picked;
        _activeMode = ComposerMode.attachment;
      });
    }
  }

  Future<void> _showTickerDialog() async {
    _tickerInputCtrl.clear();
    final String? result = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) {
        return UiDialog(
          title: 'Add Cashtag',
          content: UiInput(
            controller: _tickerInputCtrl,
            autofocus: true,
            leadingIcon: Icons.attach_money_rounded,
            hintText: 'e.g. RELIANCE, NIFTY, TSLA',
            onSubmitted: (String val) => Navigator.of(ctx).pop(val),
          ),
          actions: <Widget>[
            UiButton(
              label: 'Cancel',
              variant: UiVariant.ghost,
              onPressed: () => Navigator.of(ctx).pop(),
            ),
            UiButton(
              label: 'Add Cashtag',
              onPressed: () => Navigator.of(ctx).pop(_tickerInputCtrl.text),
            ),
          ],
        );
      },
    );
    if (result != null && result.trim().isNotEmpty) {
      _addTicker(result);
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final UiTheme theme = context.ui;
    final bool isMobile = context.uiRes.isMobile;
    final bool isDesktop = context.uiRes.isDesktop;
    final bool asDrawerTile = widget.isDrawerTile || isMobile;

    final double spacingSm = context.sp(theme.spacing.sm);
    final double spacingXs = context.sp(theme.spacing.xs);
    final double spacingMd = context.sp(theme.spacing.md);
    final double safeBottom = MediaQuery.paddingOf(context).bottom;

    final String activeToken = _extractActiveToken();

    final BorderRadius cardBorderRadius = asDrawerTile
        ? BorderRadius.vertical(
            top: Radius.circular(context.sz(20)),
            bottom: Radius.zero,
          )
        : BorderRadius.circular(context.sz(theme.radii.lg));

    return UiCard(
      variant: UiCardVariant.surface,
      borderless: true,
      borderRadius: cardBorderRadius,
      padding: EdgeInsets.fromLTRB(
        isMobile ? spacingSm : spacingMd,
        isMobile ? spacingSm : spacingMd,
        isMobile ? spacingSm : spacingMd,
        asDrawerTile ? (spacingSm + safeBottom) : spacingMd,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (widget.isDrawerTile) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.postToEdit == null ? 'Create post' : 'Edit post',
                    style: context.uiText.subheading,
                  ),
                ),
                UiIconButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Close composer',
                  onPressed:
                      widget.onClose ?? () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
            UiGap.v(spacingSm),
          ],

          // ---- Step 1: Clean Identity & Audience Header ----
          _buildIdentityHeader(theme, isMobile),

          SizedBox(height: spacingSm),

          // ---- Step 2: Segmented Mode Selector with Accent Theming ----
          _buildModeSelector(theme, isMobile),

          SizedBox(height: spacingSm),

          // ---- Step 3: Editor / Full-width Preview ----
          // The preview slides over the editor instead of squeezing both into
          // two narrow columns. The same composer powers published-post edits,
          // so Edit and Create share this interaction automatically.
          AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : theme.motion.normal,
            curve: theme.motion.curve,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : theme.motion.normal,
              reverseDuration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : theme.motion.fast,
              switchInCurve: theme.motion.curve,
              switchOutCurve: theme.motion.curve,
              transitionBuilder: (Widget child, Animation<double> animation) {
                final bool preview = child.key == const ValueKey('preview');
                final Animation<Offset> slide = Tween<Offset>(
                  begin: Offset(preview ? 0.08 : -0.05, 0),
                  end: Offset.zero,
                ).animate(animation);
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(position: slide, child: child),
                );
              },
              child: _isPreviewMode
                  ? KeyedSubtree(
                      key: const ValueKey('preview'),
                      child: _buildLivePreviewCard(theme, isMobile),
                    )
                  : KeyedSubtree(
                      key: const ValueKey('editor'),
                      child: _buildEditorContent(theme, isMobile, activeToken),
                    ),
            ),
          ),

          SizedBox(height: spacingSm),
          UiDivider(spacing: spacingXs),
          SizedBox(height: spacingXs),

          // ---- Bottom Action Toolbar ----
          _buildActionRow(theme, isMobile, isDesktop),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Step 1: Clean Identity & Audience Header
  // ---------------------------------------------------------------------------

  Widget _buildIdentityHeader(UiTheme theme, bool isMobile) {
    final resolvedTopic =
        _selectedTopic != null && _selectedTopic!.trim().isNotEmpty
            ? widget.repository.resolveTopic(_selectedTopic!)
            : null;
    final colors = theme.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        UiAvatar(
          imageUrl: widget.author.avatarUrl,
          name: widget.author.displayName,
          size: UiSize.sm,
        ),
        UiGap.h(context.sp(theme.spacing.sm)),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 4,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    widget.author.cleanHandle.isNotEmpty
                        ? widget.author.cleanHandle
                        : widget.author.displayName,
                    style: context.uiText.bodyStrong.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: context.sz(16),
                    color: colors.foregroundSubtle,
                  ),
                  Semantics(
                    button: true,
                    label: resolvedTopic != null
                        ? 'Selected topic ${resolvedTopic.name}. Tap to change topic.'
                        : 'Select community or topic',
                    child: InkWell(
                      key: const ValueKey<String>('composer-topic-picker-pill'),
                      borderRadius: context.radius(theme.radii.pill),
                      onTap: _submitting ? null : _showTopicPickerDialog,
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: context.sp(theme.spacing.xs) + 4,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: resolvedTopic != null
                              ? colors.primary.withValues(alpha: 0.14)
                              : colors.surfaceMuted,
                          borderRadius: context.radius(theme.radii.pill),
                          border: Border.all(
                            color: resolvedTopic != null
                                ? colors.primary.withValues(alpha: 0.4)
                                : colors.border.withValues(alpha: 0.7),
                            width: theme.borders.hairline,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            if (resolvedTopic == null) ...<Widget>[
                              Icon(
                                Icons.add_rounded,
                                size: context.sz(14),
                                color: colors.foregroundMuted,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  'Community or topic',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.uiText.caption.copyWith(
                                    color: colors.foregroundMuted,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ] else ...<Widget>[
                              Flexible(
                                child: Text(
                                  '${resolvedTopic.emoji} ${resolvedTopic.name}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: context.uiText.caption.copyWith(
                                    color: colors.primary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              GestureDetector(
                                onTap: () =>
                                    setState(() => _selectedTopic = null),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: context.sz(13),
                                  color: colors.primary,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: context.sp(theme.spacing.xxs)),
              Wrap(
                spacing: context.sp(theme.spacing.xs),
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  UiDropdownMenu(
                    items: [
                      for (final audience in CommunityReplyAudience.values)
                        UiMenuItem(
                          label: audience == CommunityReplyAudience.everyone
                              ? 'Everyone'
                              : audience == CommunityReplyAudience.following
                              ? 'Traders you follow'
                              : 'Mentioned traders only',
                          selected: _replyAudience == audience,
                          onTap: () =>
                              setState(() => _replyAudience = audience),
                        ),
                    ],
                    child: UiBadge(
                      label: _replyAudience == CommunityReplyAudience.everyone
                          ? 'Everyone can reply'
                          : _replyAudience == CommunityReplyAudience.following
                          ? 'Followed traders can reply'
                          : 'Mentioned traders can reply',
                      size: UiSize.xs,
                      variant: UiBadgeVariant.outline,
                    ),
                  ),
                  if (widget.postToEdit != null)
                    const UiBadge(label: 'Editing', size: UiSize.xs),
                ],
              ),
            ],
          ),
        ),
        UiButton(
          label: _isPreviewMode ? 'Write' : 'Preview',
          leadingIcon: _isPreviewMode
              ? Icons.edit_outlined
              : Icons.visibility_outlined,
          variant: UiVariant.ghost,
          size: UiSize.sm,
          onPressed: () => setState(() => _isPreviewMode = !_isPreviewMode),
        ),
        if (widget.onClose != null && !widget.isDrawerTile)
          UiIconButton(
            icon: Icons.close_rounded,
            tooltip: 'Close',
            onPressed: widget.onClose,
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Step 2: Segmented Mode Selector with Accent Theming
  // ---------------------------------------------------------------------------

  Widget _buildModeSelector(UiTheme theme, bool isMobile) {
    final double gapXs = context.sp(theme.spacing.xs);

    return Row(
      children: <Widget>[
        // Mode Selector Scroll
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                _ModePill(
                  icon: Icons.edit_note_rounded,
                  label: 'Thesis',
                  accentColor: theme.colors.primary,
                  selected: _activeMode == ComposerMode.post,
                  onTap: () => setState(() => _activeMode = ComposerMode.post),
                ),
                SizedBox(width: gapXs),
                _ModePill(
                  icon: Icons.candlestick_chart_rounded,
                  label: 'Trade Setup',
                  accentColor: theme.colors.success,
                  selected: _activeMode == ComposerMode.tradeSetup,
                  onTap: () =>
                      setState(() => _activeMode = ComposerMode.tradeSetup),
                ),
                SizedBox(width: gapXs),
                _ModePill(
                  icon: Icons.image_search_rounded,
                  label: _imageUrls.isNotEmpty
                      ? 'Chart (${_imageUrls.length})'
                      : 'Chart & Vision',
                  accentColor: theme.colors.info,
                  selected: _activeMode == ComposerMode.chart,
                  onTap: () => setState(() => _activeMode = ComposerMode.chart),
                ),
                SizedBox(width: gapXs),
                _ModePill(
                  icon: Icons.poll_outlined,
                  label: 'Poll',
                  accentColor: theme.colors.warning,
                  selected: _activeMode == ComposerMode.poll,
                  onTap: () => setState(() => _activeMode = ComposerMode.poll),
                ),
                SizedBox(width: gapXs),
                _ModePill(
                  icon: Icons.attach_file_rounded,
                  label: _attachment != null ? 'Record (1)' : 'Attach Record',
                  accentColor: const Color(0xFF8B5CF6),
                  selected: _activeMode == ComposerMode.attachment,
                  onTap: () =>
                      setState(() => _activeMode = ComposerMode.attachment),
                ),
              ],
            ),
          ),
        ),

        SizedBox(width: gapXs),

        // Quick Starter Templates Menu
        UiDropdownMenu(
          items: <UiMenuItem>[
            for (final t in _templates)
              UiMenuItem(
                label: t.title,
                icon: t.icon,
                onTap: () => _applyTemplate(t.text),
              ),
          ],
          child: UiButton(
            label: isMobile ? '' : 'Templates',
            leadingIcon: Icons.auto_awesome_rounded,
            size: UiSize.xs,
            variant: UiVariant.ghost,
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Inline AI-Assist Toolbar
  // ---------------------------------------------------------------------------

  // ---------------------------------------------------------------------------
  // Unified Smart Intelligence Bar (AI Copilot + Quick-Add Trending)
  // ---------------------------------------------------------------------------

  Widget _buildUnifiedIntelligenceBar(UiTheme theme, bool isMobile) => UiCard(
    variant: UiCardVariant.surface,
    padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: context.sp(theme.spacing.xs),
          runSpacing: context.sp(theme.spacing.xs),
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              _aiBusy ? 'AI Copilot · Preparing suggestion…' : 'AI Copilot',
              style: context.uiText.bodyStrong,
            ),
            _aiToolButton(
              context,
              theme,
              icon: Icons.auto_fix_high,
              label: 'Polish Thesis',
              onTap: _aiPolishThesis,
            ),
            _aiToolButton(
              context,
              theme,
              icon: Icons.tag,
              label: 'Auto-Tag Tickers',
              onTap: _aiAutoTagTickers,
            ),
            _aiToolButton(
              context,
              theme,
              icon: Icons.candlestick_chart_outlined,
              label: 'Format Setup',
              onTap: _aiFormatSetup,
            ),
            _aiToolButton(
              context,
              theme,
              icon: Icons.balance,
              label: 'Add Catalysts',
              onTap: _aiAddBullBearCatalysts,
            ),
          ],
        ),
        const UiDivider(),
        Wrap(
          spacing: context.sp(theme.spacing.xs),
          runSpacing: context.sp(theme.spacing.xs),
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Quick Add:', style: context.uiText.caption),
            for (final ticker in _trendingCashtags)
              UiButton(
                label: '+\$$ticker',
                size: UiSize.xs,
                variant: UiVariant.soft,
                onPressed: _submitting ? null : () => _addTicker(ticker),
              ),
            UiButton(
              label: 'Symbol',
              leadingIcon: Icons.add,
              size: UiSize.xs,
              variant: UiVariant.ghost,
              onPressed: _submitting ? null : _showTickerDialog,
            ),
            UiDropdownMenu(
              items: [
                for (final tag in _trendingHashtags)
                  UiMenuItem(label: '#$tag', onTap: () => _addTag(tag)),
              ],
              child: const UiButton(
                label: 'Tags',
                leadingIcon: Icons.tag,
                size: UiSize.xs,
                variant: UiVariant.ghost,
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _aiToolButton(
    BuildContext context,
    UiTheme theme, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) => UiButton(
    label: label,
    leadingIcon: icon,
    size: UiSize.xs,
    variant: UiVariant.outline,
    onPressed: _aiBusy || _submitting ? null : onTap,
  );

  Widget _buildEditorContent(UiTheme theme, bool isMobile, String activeToken) {
    final double spacingSm = context.sp(theme.spacing.sm);
    final double spacingXs = context.sp(theme.spacing.xs);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        UiEditorToolbar(
          actions: const [
            UiEditorAction.bold,
            UiEditorAction.italic,
            UiEditorAction.heading,
            UiEditorAction.bulletList,
            UiEditorAction.quote,
            UiEditorAction.link,
          ],
          onAction: _formatMarkdown,
        ),
        UiGap.v(spacingXs),
        UiTextarea(
          controller: _bodyCtrl,
          hintText: _getHintForMode(),
          rows: widget.compact ? 2 : (isMobile ? 5 : 6),
          maxRows: 7,
          showCounter: false,
        ),

        // Mention / Cashtag / Hashtag Autocomplete Dropdown
        if (activeToken.isNotEmpty) ...<Widget>[
          SizedBox(height: spacingXs),
          CommunityMentionAutocomplete(
            query: activeToken,
            traders: widget.repository.topTraders,
            onSelectTrader: (trader) =>
                _replaceActiveToken(trader.displayHandle),
            onSelectTicker: (ticker) {
              _replaceActiveToken('\$$ticker');
              _addTicker(ticker);
            },
            onSelectTag: (tag) {
              _replaceActiveToken('#$tag');
              _addTag(tag);
            },
          ),
        ],

        SizedBox(height: spacingXs),

        UiAccordion(
          variant: UiAccordionVariant.ghost,
          sections: [
            UiAccordionSection(
              title: 'Writing tools & tags',
              leadingIcon: Icons.tune_rounded,
              child: _buildUnifiedIntelligenceBar(theme, isMobile),
            ),
          ],
        ),

        if (_chartDetectionError != null) ...[
          UiGap.v(spacingSm),
          UiCallout(
            title: 'Chart import',
            message: _chartDetectionError!,
            intent: UiIntent.warning,
          ),
        ],
        for (final suggestion in _chartSuggestions.entries)
          if (_imageUrls.contains(suggestion.key)) ...[
            UiGap.v(spacingSm),
            CommunityChartReview(
              detection: suggestion.value,
              onApply: () =>
                  _applyDetectedChart(suggestion.key, suggestion.value),
              onDismiss: () =>
                  setState(() => _chartSuggestions.remove(suggestion.key)),
            ),
          ],

        // Active Badges Row: Sentiment, Conviction, Tickers, Tags
        _buildActiveBadgesRow(theme, spacingXs),

        // Attached audio clip preview (album-art sleeve + spinning vinyl disc)
        if (_audioAttachment != null) ...<Widget>[
          SizedBox(height: spacingSm),
          CommunityAudioAttachmentCard(
            audio: _audioAttachment!,
            compact: false,
            localBytes: _pendingAudioBytes,
            localCoverBytes: _pendingAudioCoverBytes,
            onEdit: _submitting ? null : _openAudioPicker,
            onRemove: _submitting ? null : _removeAudioAttachment,
          ),
        ],

        // Attached video preview (YouTube, Vimeo, Dailymotion, Twitch, MP4/WebM)
        if (_videoUrl != null && _videoUrl!.trim().isNotEmpty) ...<Widget>[
          SizedBox(height: spacingSm),
          CommunityVideoPlayerCard(
            url: _videoUrl!,
            onRemove: () => setState(() => _videoUrl = null),
          ),
        ],

        // Quoted / Linked post preview
        if (_effectiveQuotedPost != null) ...<Widget>[
          SizedBox(height: spacingSm),
          Stack(
            children: <Widget>[
              CommunityQuoteCard(post: _effectiveQuotedPost!),
              if (_linkedQuotedPost != null)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Material(
                    color: theme.colors.surface.withValues(alpha: 0.9),
                    shape: CircleBorder(
                      side: BorderSide(color: theme.colors.border),
                    ),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => setState(() => _linkedQuotedPost = null),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(
                          Icons.close_rounded,
                          size: 14,
                          color: theme.colors.foregroundMuted,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],

        // Mode 1: Structured Trade Setup Form
        if (_activeMode == ComposerMode.tradeSetup) ...<Widget>[
          SizedBox(height: spacingSm),
          _buildTradeSetupCard(theme, isMobile),
        ],

        // Mode 2: Chart & Vision Screenshot Studio
        if (_activeMode == ComposerMode.chart ||
            _imageUrls.isNotEmpty) ...<Widget>[
          SizedBox(height: spacingSm),
          _buildChartStudioCard(theme, isMobile),
        ],

        // Mode 3: Poll Form with dynamic choices & demographics
        if (_activeMode == ComposerMode.poll) ...<Widget>[
          SizedBox(height: spacingSm),
          _buildPollCard(theme, isMobile),
        ],

        // Mode 4: Attachment Form (Note, Journal, Strategy)
        if (_activeMode == ComposerMode.attachment ||
            _attachment != null) ...<Widget>[
          SizedBox(height: spacingSm),
          _buildAttachmentCard(theme, isMobile),
        ],
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Live Feed Preview View
  // ---------------------------------------------------------------------------

  Widget _buildLivePreviewCard(UiTheme theme, bool isMobile) {
    final previewPost = _buildPreviewPost();
    final double gapXs = context.sp(theme.spacing.xs);
    final double gapSm = context.sp(theme.spacing.sm);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              children: [
                Icon(
                  Icons.remove_red_eye_outlined,
                  size: context.sz(15),
                  color: theme.colors.primary,
                ),
                SizedBox(width: gapXs),
                Text(
                  'Post preview',
                  style: context.uiText.caption.copyWith(
                    fontWeight: FontWeight.w600,
                    color: theme.colors.foregroundMuted,
                  ),
                ),
              ],
            ),
            UiButton(
              label: 'Back to Edit',
              size: UiSize.xs,
              variant: UiVariant.ghost,
              onPressed: () => setState(() => _isPreviewMode = false),
            ),
          ],
        ),
        SizedBox(height: gapSm),
        CommunityPostCard(
          post: previewPost,
          variant: CommunityPostCardVariant.boxed,
          repository: widget.repository,
          localAudioBytes: _pendingAudioBytes,
          localAudioCoverBytes: _pendingAudioCoverBytes,
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Active Badges Row
  // ---------------------------------------------------------------------------

  Widget _buildActiveBadgesRow(UiTheme theme, double spacingXs) {
    final bool hasBadges =
        _sentiment != null ||
        _timeframe != null ||
        _conviction != null ||
        _scheduledFor != null ||
        _tickers.isNotEmpty ||
        _tags.isNotEmpty ||
        _imageUrls.isNotEmpty;

    if (!hasBadges) return const SizedBox.shrink();

    return Padding(
      padding: EdgeInsets.only(top: spacingXs),
      child: Wrap(
        spacing: spacingXs,
        runSpacing: spacingXs,
        children: <Widget>[
          if (_sentiment != null)
            UiBadge(
              label: _sentiment == CommunitySentiment.bullish
                  ? 'BULLISH'
                  : (_sentiment == CommunitySentiment.bearish
                        ? 'BEARISH'
                        : 'NEUTRAL'),
              intent: _sentiment == CommunitySentiment.bullish
                  ? UiIntent.success
                  : (_sentiment == CommunitySentiment.bearish
                        ? UiIntent.danger
                        : UiIntent.info),
              variant: UiBadgeVariant.solid,
              size: UiSize.xs,
              onRemove: () => setState(() => _sentiment = null),
            ),
          if (_timeframe != null)
            UiBadge(
              label: _timeframe!,
              intent: UiIntent.primary,
              variant: UiBadgeVariant.soft,
              size: UiSize.xs,
              onRemove: () => setState(() => _timeframe = null),
            ),
          if (_conviction != null)
            UiBadge(
              label: _conviction!,
              intent: _conviction!.contains('🔥')
                  ? UiIntent.warning
                  : UiIntent.primary,
              variant: UiBadgeVariant.soft,
              size: UiSize.xs,
              onRemove: () => setState(() => _conviction = null),
            ),
          if (_scheduledFor != null)
            UiBadge(
              label:
                  'Scheduled: ${_scheduledFor!.hour.toString().padLeft(2, '0')}:${_scheduledFor!.minute.toString().padLeft(2, '0')}',
              intent: UiIntent.primary,
              variant: UiBadgeVariant.soft,
              size: UiSize.xs,
              onRemove: () => setState(() => _scheduledFor = null),
            ),
          for (final String t in _tickers)
            UiBadge(
              label: '\$$t',
              intent: UiIntent.primary,
              variant: UiBadgeVariant.soft,
              size: UiSize.xs,
              onRemove: () => _removeTicker(t),
            ),
          for (final String tag in _tags)
            UiBadge(
              label: '#$tag',
              intent: UiIntent.warning,
              variant: UiBadgeVariant.soft,
              size: UiSize.xs,
              onRemove: () => _removeTag(tag),
            ),
          if (_imageUrls.isNotEmpty)
            UiBadge(
              label:
                  '${_imageUrls.length} Chart Image${_imageUrls.length > 1 ? "s" : ""}',
              intent: UiIntent.info,
              variant: UiBadgeVariant.soft,
              size: UiSize.xs,
            ),
        ],
      ),
    );
  }

  String _getHintForMode() {
    switch (_activeMode) {
      case ComposerMode.tradeSetup:
        return 'Outline your setup thesis, execution trigger, and risk plan...';
      case ComposerMode.chart:
        return 'Describe the key chart patterns, support/resistance, or volume indicators shown...';
      case ComposerMode.poll:
        return 'Provide context and key questions to accompany your community poll...';
      case ComposerMode.attachment:
        return 'Summarize the attached workspace record and key insights for other traders...';
      case ComposerMode.post:
        return widget.hintText;
    }
  }

  // ---------------------------------------------------------------------------
  // Mode: Structured Trade Setup Card
  // ---------------------------------------------------------------------------

  Widget _buildTradeSetupCard(UiTheme theme, bool isMobile) {
    final double gap = context.sp(theme.spacing.sm);
    final double gapXs = context.sp(theme.spacing.xs);

    final rrMetrics = _computeRiskReward();

    return UiCard(
      variant: UiCardVariant.surface,
      padding: EdgeInsets.all(gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          // Header with Side and R:R Badge
          Wrap(
            spacing: gapXs,
            runSpacing: gapXs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Icon(
                Icons.candlestick_chart_rounded,
                size: context.sz(16),
                color: theme.colors.primary,
              ),
              Text(
                'Professional Financial Setup',
                style: context.uiText.label.copyWith(
                  fontWeight: FontWeight.w700,
                  color: theme.colors.foreground,
                ),
              ),
              if (rrMetrics.badge != null) rrMetrics.badge!,
            ],
          ),

          SizedBox(height: gap),

          // Instrument Selector Segmented Control
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final inst in <String>[
                  'Cash Equity',
                  'Index Futures',
                  'Options Buying',
                  'Options Selling',
                  'Crypto Perp',
                ]) ...[
                  InkWell(
                    onTap: () => setState(() => _instrumentType = inst),
                    borderRadius: context.radius(theme.radii.pill),
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: context.sp(theme.spacing.sm),
                        vertical: context.sp(theme.spacing.xxs),
                      ),
                      margin: EdgeInsets.only(right: gapXs),
                      decoration: BoxDecoration(
                        color: _instrumentType == inst
                            ? theme.colors.primary.withValues(alpha: 0.15)
                            : theme.colors.surfaceMuted,
                        borderRadius: context.radius(theme.radii.pill),
                        border: Border.all(
                          color: _instrumentType == inst
                              ? theme.colors.primary
                              : theme.colors.border,
                        ),
                      ),
                      child: Text(
                        inst,
                        style: context.uiText.caption.copyWith(
                          fontSize: context.fs(11),
                          fontWeight: _instrumentType == inst
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: _instrumentType == inst
                              ? theme.colors.primary
                              : theme.colors.foregroundMuted,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          SizedBox(height: gap),

          // Row 1: Ticker + Long/Short Toggle
          if (isMobile)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                UiInput(
                  controller: _setupTickerCtrl,
                  hintText: 'Ticker (e.g. NIFTY, RELIANCE, TSLA)',
                  leadingIcon: Icons.attach_money_rounded,
                  size: UiSize.sm,
                ),
                SizedBox(height: gapXs),
                _SideToggle(
                  side: _tradeSetupSide,
                  onChanged: (s) => setState(() => _tradeSetupSide = s),
                ),
              ],
            )
          else
            Row(
              children: <Widget>[
                Expanded(
                  child: UiInput(
                    controller: _setupTickerCtrl,
                    hintText: 'Ticker (e.g. NIFTY, RELIANCE, TSLA)',
                    leadingIcon: Icons.attach_money_rounded,
                    size: UiSize.sm,
                  ),
                ),
                SizedBox(width: gapXs),
                _SideToggle(
                  side: _tradeSetupSide,
                  onChanged: (s) => setState(() => _tradeSetupSide = s),
                ),
              ],
            ),

          SizedBox(height: gapXs),

          // Row 2: Entry + Exit
          Row(
            children: <Widget>[
              Expanded(
                child: UiInput(
                  controller: _setupEntryCtrl,
                  hintText: 'Entry Price',
                  prefixText: '₹',
                  size: UiSize.sm,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
              ),
              SizedBox(width: gapXs),
              Expanded(
                child: UiInput(
                  controller: _setupExitCtrl,
                  hintText: 'Exit / Trailing (Optional)',
                  prefixText: '₹',
                  size: UiSize.sm,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
              ),
            ],
          ),

          SizedBox(height: gapXs),

          // Row 3: Stop Loss + Target
          Row(
            children: <Widget>[
              Expanded(
                child: UiInput(
                  controller: _setupSlCtrl,
                  hintText: 'Stop Loss (SL)',
                  prefixText: '₹',
                  size: UiSize.sm,
                  intent: UiIntent.bearish,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
              ),
              SizedBox(width: gapXs),
              Expanded(
                child: UiInput(
                  controller: _setupTargetCtrl,
                  hintText: 'Target / Take Profit',
                  prefixText: '₹',
                  size: UiSize.sm,
                  intent: UiIntent.bullish,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),
              ),
            ],
          ),

          // Live Risk:Reward Visual Proportion Bar
          if (rrMetrics.isValid) ...[
            SizedBox(height: gap),
            UiCard(
              variant: UiCardVariant.subtle,
              padding: EdgeInsets.all(gapXs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: gapXs,
                    runSpacing: gapXs,
                    children: [
                      Text(
                        'Risk: ${rrMetrics.riskPct.toStringAsFixed(2)}% (${rrMetrics.riskPoints.toStringAsFixed(2)} pts)',
                        style: context.uiText.caption.copyWith(
                          color: theme.colors.danger,
                          fontWeight: FontWeight.w600,
                          fontSize: context.fs(11),
                        ),
                      ),
                      Text(
                        'Reward: +${rrMetrics.rewardPct.toStringAsFixed(2)}% (${rrMetrics.rewardPoints.toStringAsFixed(2)} pts)',
                        style: context.uiText.caption.copyWith(
                          color: theme.colors.success,
                          fontWeight: FontWeight.w600,
                          fontSize: context.fs(11),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 4),
                  UiCategoryBar(
                    showLegend: false,
                    thickness: 6,
                    segments: [
                      UiCategorySegment(
                        value: rrMetrics.riskPoints,
                        label: 'Risk',
                        color: theme.colors.danger,
                      ),
                      UiCategorySegment(
                        value: rrMetrics.rewardPoints,
                        label: 'Reward',
                        color: theme.colors.success,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],

          SizedBox(height: gapXs),

          UiTextarea(
            key: const ValueKey<String>('setup-candles-input'),
            controller: _setupCandlesCtrl,
            label: 'Candlestick data (optional)',
            hintText:
                '[{"time":"2026-09-30T09:15:00+05:30","open":100,"high":105,"low":99,"close":103,"volume":1200}]',
            helper: _candlesFromImage
                ? 'Approximate candles from an image. Verify prices and times against the original chart.'
                : 'Paste OHLC data, or upload a chart under Chart & Vision.',
            rows: 3,
            maxRows: 6,
            showCounter: false,
            errorText: _candleError,
            onChanged: (_) => setState(() => _candleError = null),
          ),
          SizedBox(height: gapXs),

          // Setup Invalidation Trigger
          UiInput(
            controller: _setupCatalystCtrl,
            hintText:
                'Invalidation trigger (e.g. 15m candle close below support)...',
            leadingIcon: Icons.shield_outlined,
            size: UiSize.xs,
          ),
        ],
      ),
    );
  }

  ({
    bool isValid,
    double riskPoints,
    double rewardPoints,
    double riskPct,
    double rewardPct,
    Widget? badge,
  })
  _computeRiskReward() {
    final entry = double.tryParse(_setupEntryCtrl.text.trim());
    final sl = double.tryParse(_setupSlCtrl.text.trim());
    final target = double.tryParse(_setupTargetCtrl.text.trim());

    if (entry == null || sl == null || target == null || entry <= 0) {
      return (
        isValid: false,
        riskPoints: 0,
        rewardPoints: 0,
        riskPct: 0,
        rewardPct: 0,
        badge: null,
      );
    }

    double risk = 0;
    double reward = 0;
    if (_tradeSetupSide == 'LONG') {
      risk = entry - sl;
      reward = target - entry;
    } else {
      risk = sl - entry;
      reward = entry - target;
    }

    if (risk <= 0 || reward <= 0) {
      return (
        isValid: false,
        riskPoints: 0,
        rewardPoints: 0,
        riskPct: 0,
        rewardPct: 0,
        badge: const UiBadge(
          label: 'Invalid Setup R:R',
          intent: UiIntent.danger,
          variant: UiBadgeVariant.soft,
          size: UiSize.xs,
        ),
      );
    }

    final ratio = reward / risk;
    final riskPct = (risk / entry) * 100;
    final rewardPct = (reward / entry) * 100;

    final String label;
    final UiIntent intent;
    final UiBadgeVariant variant;

    if (ratio >= 2.5) {
      label = '🔥 High Edge 1 : ${ratio.toStringAsFixed(2)}';
      intent = UiIntent.success;
      variant = UiBadgeVariant.solid;
    } else if (ratio >= 1.5) {
      label = '✅ Favorable 1 : ${ratio.toStringAsFixed(2)}';
      intent = UiIntent.success;
      variant = UiBadgeVariant.soft;
    } else if (ratio >= 1.0) {
      label = 'R:R 1 : ${ratio.toStringAsFixed(2)}';
      intent = UiIntent.warning;
      variant = UiBadgeVariant.soft;
    } else {
      label = '⚠️ Sub-optimal 1 : ${ratio.toStringAsFixed(2)}';
      intent = UiIntent.danger;
      variant = UiBadgeVariant.soft;
    }

    return (
      isValid: true,
      riskPoints: risk,
      rewardPoints: reward,
      riskPct: riskPct,
      rewardPct: rewardPct,
      badge: UiBadge(
        label: label,
        intent: intent,
        variant: variant,
        size: UiSize.xs,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Mode: Chart & Vision Screenshot Studio
  // ---------------------------------------------------------------------------

  Widget _buildChartStudioCard(UiTheme theme, bool isMobile) {
    final double gap = context.sp(theme.spacing.sm);
    final double gapSm = context.sp(theme.spacing.sm);
    final double gapXs = context.sp(theme.spacing.xs);

    return UiCard(
      variant: UiCardVariant.surface,
      padding: EdgeInsets.all(gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.insert_photo_outlined,
                    size: context.sz(16),
                    color: theme.colors.primary,
                  ),
                  SizedBox(width: gapXs),
                  Text(
                    'Chart images',
                    style: context.uiText.label.copyWith(
                      fontWeight: FontWeight.w700,
                      color: theme.colors.foreground,
                    ),
                  ),
                ],
              ),
              UiIconButton(
                icon: Icons.close,
                size: UiSize.xs,
                variant: UiVariant.ghost,
                onPressed: () =>
                    setState(() => _activeMode = ComposerMode.post),
              ),
            ],
          ),

          SizedBox(height: gapXs),
          Text(
            'Upload a chart to detect its symbol, labeled trade levels and readable candles.',
            style: context.uiText.caption.copyWith(
              color: theme.colors.foregroundMuted,
            ),
          ),
          SizedBox(height: gap),

          // Dropzone for upload
          UiDropzone(
            title: _isUploadingChart ? _preparingLabel : 'Attach chart images',
            message:
                'Chart details are detected automatically. Review before adding to your setup.',
            error: _attachmentError,
            icon: Icons.add_photo_alternate_outlined,
            uploading: _isUploadingChart || _submitting,
            onPick: _pickAndUploadChart,
          ),

          SizedBox(height: gapSm),

          // Direct URL input
          Row(
            children: [
              Expanded(
                child: UiInput(
                  controller: _chartUrlCtrl,
                  hintText: 'Paste Image URL (TradingView snapshot link)...',
                  leadingIcon: Icons.link_rounded,
                  size: UiSize.sm,
                  onSubmitted: _addImageUrl,
                ),
              ),
              SizedBox(width: gapXs),
              UiButton(
                label: 'Attach',
                size: UiSize.sm,
                variant: UiVariant.soft,
                onPressed: () => _addImageUrl(_chartUrlCtrl.text),
              ),
            ],
          ),

          if (CustomerDataPolicy.allowDemo) ...[
            SizedBox(height: gapSm),

            // Sample Technical Chart Presets
            Text(
              'Or select sample technical setup:',
              style: context.uiText.caption.copyWith(
                fontSize: context.fs(11),
                color: theme.colors.foregroundMuted,
              ),
            ),
            SizedBox(height: gapXs),
            Wrap(
              spacing: gapXs,
              runSpacing: gapXs,
              children: [
                for (final preset in _sampleChartPresets)
                  UiButton(
                    label: preset.name,
                    size: UiSize.xs,
                    variant: UiVariant.outline,
                    onPressed: () => _addImageUrl(preset.url),
                  ),
              ],
            ),
          ],

          // Attached Images Gallery
          if (_imageUrls.isNotEmpty) ...[
            SizedBox(height: gap),
            UiDivider(spacing: gapXs),
            SizedBox(height: gapXs),
            Text(
              'Attached Images (${_imageUrls.length}):',
              style: context.uiText.label.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colors.foreground,
              ),
            ),
            SizedBox(height: gapXs),
            Wrap(
              spacing: gapXs,
              runSpacing: gapXs,
              children: [
                for (final url in _imageUrls)
                  Stack(
                    children: [
                      ClipRRect(
                        borderRadius: context.radius(theme.radii.sm),
                        child: Container(
                          width: context.sz(90),
                          height: context.sz(60),
                          decoration: BoxDecoration(
                            border: Border.all(color: theme.colors.border),
                          ),
                          child: UiRemoteImage(url: url),
                        ),
                      ),
                      Positioned(
                        top: 2,
                        right: 2,
                        child: InkWell(
                          onTap: () => _removeImageUrl(url),
                          child: Container(
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.7),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.close,
                              size: context.sz(12),
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Mode: Poll Card (2-5 options, duration, multi-select)
  // ---------------------------------------------------------------------------

  Widget _buildPollCard(UiTheme theme, bool isMobile) {
    final double gap = context.sp(theme.spacing.sm);
    final double gapXs = context.sp(theme.spacing.xs);

    return UiCard(
      variant: UiCardVariant.surface,
      padding: EdgeInsets.all(gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.poll_rounded,
                    size: context.sz(16),
                    color: theme.colors.primary,
                  ),
                  SizedBox(width: gapXs),
                  Text(
                    'Democratic Community Poll',
                    style: context.uiText.label.copyWith(
                      fontWeight: FontWeight.w700,
                      color: theme.colors.foreground,
                    ),
                  ),
                ],
              ),
              UiIconButton(
                icon: Icons.close,
                size: UiSize.xs,
                variant: UiVariant.ghost,
                onPressed: () =>
                    setState(() => _activeMode = ComposerMode.post),
              ),
            ],
          ),
          SizedBox(height: gapXs),
          UiInput(
            controller: _pollQuestionCtrl,
            hintText:
                'Ask your market consensus question (e.g. NIFTY expiry bias?)...',
            size: UiSize.sm,
          ),
          SizedBox(height: gapXs),

          // Options List
          for (int i = 0; i < _pollOptionControllers.length; i++) ...[
            Row(
              children: [
                Expanded(
                  child: UiInput(
                    controller: _pollOptionControllers[i],
                    hintText:
                        'Choice ${i + 1} (e.g. ${i == 0
                            ? "Bullish Breakout"
                            : i == 1
                            ? "Bear Trap"
                            : "Consolidation"})',
                    size: UiSize.sm,
                  ),
                ),
                if (_pollOptionControllers.length > 2) ...[
                  SizedBox(width: gapXs),
                  UiIconButton(
                    icon: Icons.remove_circle_outline,
                    size: UiSize.xs,
                    variant: UiVariant.ghost,
                    intent: UiIntent.danger,
                    onPressed: () {
                      setState(() {
                        _pollOptionControllers.removeAt(i).dispose();
                      });
                    },
                  ),
                ],
              ],
            ),
            SizedBox(height: gapXs),
          ],

          // Add Option button (up to 5 options)
          if (_pollOptionControllers.length < 5) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: UiButton(
                label: '+ Add Choice',
                size: UiSize.xs,
                variant: UiVariant.ghost,
                onPressed: () {
                  setState(() {
                    _pollOptionControllers.add(TextEditingController());
                  });
                },
              ),
            ),
            SizedBox(height: gapXs),
          ],

          UiDivider(spacing: gapXs),

          // Settings: Duration & Multiple Choice
          Wrap(
            spacing: gap,
            runSpacing: gapXs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Duration: ', style: context.uiText.caption),
                  UiToggleGroup<int>(
                    size: UiSize.xs,
                    value: _pollDuration.inHours,
                    onChanged: (hours) =>
                        setState(() => _pollDuration = Duration(hours: hours)),
                    options: const [
                      UiToggleOption(value: 6, label: '6h'),
                      UiToggleOption(value: 24, label: '24h'),
                      UiToggleOption(value: 72, label: '3d'),
                      UiToggleOption(value: 168, label: '7d'),
                    ],
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  UiToggle(
                    value: _pollAllowMultiple,
                    onChanged: (v) => setState(() => _pollAllowMultiple = v),
                  ),
                  SizedBox(width: gapXs),
                  Text('Multiple answers', style: context.uiText.caption),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Mode: Attachment Card (Note, Journal, Strategy)
  // ---------------------------------------------------------------------------

  Widget _buildAttachmentCard(UiTheme theme, bool isMobile) {
    final double gap = context.sp(theme.spacing.sm);
    final double gapXs = context.sp(theme.spacing.xs);

    if (_attachment != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CommunityAttachmentTile(
            attachment: _attachment!,
            onRemove: () => setState(() => _attachment = null),
          ),
        ],
      );
    }

    return UiCard(
      variant: UiCardVariant.surface,
      padding: EdgeInsets.all(gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.library_books_rounded,
                    size: context.sz(16),
                    color: theme.colors.primary,
                  ),
                  SizedBox(width: gapXs),
                  Text(
                    'Attach or Create Workspace Record',
                    style: context.uiText.label.copyWith(
                      fontWeight: FontWeight.w700,
                      color: theme.colors.foreground,
                    ),
                  ),
                ],
              ),
              UiIconButton(
                icon: Icons.close,
                size: UiSize.xs,
                variant: UiVariant.ghost,
                onPressed: () =>
                    setState(() => _activeMode = ComposerMode.post),
              ),
            ],
          ),
          SizedBox(height: gapXs),
          Text(
            'Attach a research Note, an executed Journal Trade, or an algorithmic Strategy directly to this post:',
            style: context.uiText.caption.copyWith(
              color: theme.colors.foregroundMuted,
            ),
          ),
          SizedBox(height: gap),

          // Shortcut buttons
          Wrap(
            spacing: gapXs,
            runSpacing: gapXs,
            children: [
              UiButton(
                label: 'Browse Workspace Records',
                leadingIcon: Icons.folder_open_rounded,
                size: UiSize.sm,
                variant: UiVariant.outline,
                onPressed: _handlePickAttachment,
              ),
              UiButton(
                label: '+ New Note',
                leadingIcon: Icons.note_add_outlined,
                size: UiSize.sm,
                variant: UiVariant.ghost,
                onPressed: () => _quickCreateInline(theme, 'Note'),
              ),
              UiButton(
                label: '+ New Trade',
                leadingIcon: Icons.show_chart_rounded,
                size: UiSize.sm,
                variant: UiVariant.ghost,
                onPressed: () => _quickCreateInline(theme, 'Trade'),
              ),
              UiButton(
                label: '+ New Strategy',
                leadingIcon: Icons.psychology_outlined,
                size: UiSize.sm,
                variant: UiVariant.ghost,
                onPressed: () => _quickCreateInline(theme, 'Strategy'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _quickCreateInline(UiTheme theme, String type) async {
    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return UiDialog(
          title: 'Create & Attach $type',
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              UiInput(
                controller: titleCtrl,
                hintText: '$type Title or Symbol...',
                autofocus: true,
              ),
              SizedBox(height: context.sp(theme.spacing.sm)),
              UiInput(
                controller: descCtrl,
                hintText: 'Key summary or rationale...',
              ),
            ],
          ),
          actions: [
            UiButton(
              label: 'Cancel',
              variant: UiVariant.ghost,
              onPressed: () => Navigator.of(ctx).pop(false),
            ),
            UiButton(
              label: 'Create & Attach',
              onPressed: () => Navigator.of(ctx).pop(true),
            ),
          ],
        );
      },
    );

    final String titleText = titleCtrl.text.trim();
    final String descText = descCtrl.text.trim();
    titleCtrl.dispose();
    descCtrl.dispose();

    if (confirmed == true && titleText.isNotEmpty) {
      final id =
          '${type.toLowerCase()}_${DateTime.now().millisecondsSinceEpoch}';
      final title = titleText;
      final desc = descText.isEmpty ? 'Created via Community' : descText;

      final AppLinkKind kind;
      if (type.toLowerCase() == 'trade') {
        kind = AppLinkKind.journal;
      } else if (type.toLowerCase() == 'strategy') {
        kind = AppLinkKind.strategy;
      } else {
        kind = AppLinkKind.note;
      }

      final record = AppWritingPostAttachment.manual(
        source: AppLinkRef(kind: kind, id: id, title: title),
        excerpt: desc,
        updatedAt: DateTime.now(),
      );

      widget.repository.addAttachableRecord(record);
      setState(() {
        _attachment = record;
        _activeMode = ComposerMode.attachment;
      });

      if (mounted) {
        UiToast.show(
          context,
          title: '$type Created',
          message: 'Attached to your post.',
          intent: UiIntent.success,
        );
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Action Row
  // ---------------------------------------------------------------------------

  Widget _buildActionRow(UiTheme theme, bool isMobile, bool isDesktop) {
    final int charCount = _body.characters.length;
    final bool hasBody = _body.trim().isNotEmpty;
    final double charRatio = (charCount / 500).clamp(0.0, 1.0);
    final double gapXs = context.sp(theme.spacing.xs);
    final double gapSm = context.sp(theme.spacing.sm);

    final Color biasAccent = _sentiment == CommunitySentiment.bullish
        ? theme.colors.success
        : (_sentiment == CommunitySentiment.bearish
              ? theme.colors.destructive
              : (_sentiment == CommunitySentiment.neutral
                    ? theme.colors.info
                    : theme.colors.foregroundMuted));

    final bool hasTimeframe = _timeframe != null;
    final bool hasConviction = _conviction != null;
    final bool isHighConviction = _conviction?.contains('🔥') ?? false;
    final bool isDirty =
        hasBody ||
        _tickers.isNotEmpty ||
        _tags.isNotEmpty ||
        _imageUrls.isNotEmpty ||
        _attachment != null ||
        _linkedQuotedPost != null ||
        _videoUrl != null ||
        _audioAttachment != null ||
        _selectedTopic != null ||
        _sentiment != null ||
        _timeframe != null ||
        _conviction != null ||
        _scheduledFor != null;

    final Widget leftMetaControls = Wrap(
      spacing: gapXs,
      runSpacing: gapXs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        // 1. Market Bias (Bullish, Bearish, Neutral) Selector
        UiDropdownMenu(
          items: <UiMenuItem>[
            UiMenuItem(
              label: 'Bullish Bias',
              icon: Icons.trending_up_rounded,
              intent: UiIntent.success,
              selected: _sentiment == CommunitySentiment.bullish,
              onTap: () =>
                  setState(() => _sentiment = CommunitySentiment.bullish),
            ),
            UiMenuItem(
              label: 'Bearish Bias',
              icon: Icons.trending_down_rounded,
              intent: UiIntent.danger,
              selected: _sentiment == CommunitySentiment.bearish,
              onTap: () =>
                  setState(() => _sentiment = CommunitySentiment.bearish),
            ),
            UiMenuItem(
              label: 'Neutral / Rangebound',
              icon: Icons.trending_flat_rounded,
              intent: UiIntent.info,
              selected: _sentiment == CommunitySentiment.neutral,
              onTap: () =>
                  setState(() => _sentiment = CommunitySentiment.neutral),
            ),
            if (_sentiment != null)
              UiMenuItem(
                label: 'Clear Bias',
                icon: Icons.close_rounded,
                destructive: true,
                onTap: () => setState(() => _sentiment = null),
              ),
          ],
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: gapXs + 2,
              vertical: 5,
            ),
            decoration: BoxDecoration(
              color: _sentiment != null
                  ? biasAccent.withValues(alpha: 0.12)
                  : theme.colors.surfaceMuted,
              borderRadius: context.radius(theme.radii.pill),
              border: Border.all(
                color: _sentiment != null
                    ? biasAccent.withValues(alpha: 0.35)
                    : theme.colors.border,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  _sentiment?.icon ?? Icons.trending_up_rounded,
                  size: context.sz(13),
                  color: biasAccent,
                ),
                if (!isMobile) ...<Widget>[
                  const SizedBox(width: 4),
                  Text(
                    _sentiment != null ? _sentiment!.label : 'Bias',
                    style: context.uiText.caption.copyWith(
                      fontSize: context.fs(11),
                      fontWeight: FontWeight.w600,
                      color: _sentiment != null
                          ? biasAccent
                          : theme.colors.foreground,
                    ),
                  ),
                  Icon(
                    Icons.arrow_drop_down_rounded,
                    size: context.sz(14),
                    color: theme.colors.foregroundMuted,
                  ),
                ],
              ],
            ),
          ),
        ),

        // 2. Timeframe Horizon Selector
        UiDropdownMenu(
          items: <UiMenuItem>[
            for (final tf in _timeframeToTag.keys)
              UiMenuItem(
                label: tf,
                icon: Icons.schedule_outlined,
                selected: _timeframe == tf,
                onTap: () => setState(() => _timeframe = tf),
              ),
            if (hasTimeframe)
              UiMenuItem(
                label: 'Clear Timeframe',
                icon: Icons.close_rounded,
                destructive: true,
                onTap: () => setState(() => _timeframe = null),
              ),
          ],
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: gapXs + 2,
              vertical: 5,
            ),
            decoration: BoxDecoration(
              color: hasTimeframe
                  ? theme.colors.primary.withValues(alpha: 0.12)
                  : theme.colors.surfaceMuted,
              borderRadius: context.radius(theme.radii.pill),
              border: Border.all(
                color: hasTimeframe
                    ? theme.colors.primary.withValues(alpha: 0.35)
                    : theme.colors.border,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.schedule_outlined,
                  size: context.sz(13),
                  color: hasTimeframe
                      ? theme.colors.primary
                      : theme.colors.foregroundMuted,
                ),
                if (!isMobile) ...<Widget>[
                  const SizedBox(width: 4),
                  Text(
                    _timeframe ?? 'Timeframe',
                    style: context.uiText.caption.copyWith(
                      fontSize: context.fs(11),
                      fontWeight: FontWeight.w600,
                      color: hasTimeframe
                          ? theme.colors.primary
                          : theme.colors.foreground,
                    ),
                  ),
                  Icon(
                    Icons.arrow_drop_down_rounded,
                    size: context.sz(14),
                    color: theme.colors.foregroundMuted,
                  ),
                ],
              ],
            ),
          ),
        ),

        // 3. Conviction Level Selector
        UiDropdownMenu(
          items: <UiMenuItem>[
            UiMenuItem(
              label: '1★ Speculative',
              selected: _conviction == 'Speculative',
              onTap: () => setState(() => _conviction = 'Speculative'),
            ),
            UiMenuItem(
              label: '2★ Standard Setup',
              selected: _conviction == 'Standard',
              onTap: () => setState(() => _conviction = 'Standard'),
            ),
            UiMenuItem(
              label: '3★ High Conviction 🔥',
              selected: _conviction == 'High Conviction 🔥',
              onTap: () => setState(() => _conviction = 'High Conviction 🔥'),
            ),
            if (hasConviction)
              UiMenuItem(
                label: 'Clear Conviction',
                icon: Icons.close_rounded,
                destructive: true,
                onTap: () => setState(() => _conviction = null),
              ),
          ],
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: gapXs + 2,
              vertical: 5,
            ),
            decoration: BoxDecoration(
              color: isHighConviction
                  ? theme.colors.warning.withValues(alpha: 0.12)
                  : (hasConviction
                        ? theme.colors.primary.withValues(alpha: 0.12)
                        : theme.colors.surfaceMuted),
              borderRadius: context.radius(theme.radii.pill),
              border: Border.all(
                color: isHighConviction
                    ? theme.colors.warning.withValues(alpha: 0.35)
                    : (hasConviction
                          ? theme.colors.primary.withValues(alpha: 0.35)
                          : theme.colors.border),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.local_fire_department_rounded,
                  size: context.sz(13),
                  color: isHighConviction
                      ? theme.colors.warning
                      : (hasConviction
                            ? theme.colors.primary
                            : theme.colors.foregroundMuted),
                ),
                if (!isMobile) ...<Widget>[
                  const SizedBox(width: 4),
                  Text(
                    _conviction ?? 'Conviction',
                    style: context.uiText.caption.copyWith(
                      fontSize: context.fs(11),
                      fontWeight: FontWeight.w600,
                      color: isHighConviction
                          ? theme.colors.warning
                          : (hasConviction
                                ? theme.colors.primary
                                : theme.colors.foreground),
                    ),
                  ),
                  Icon(
                    Icons.arrow_drop_down_rounded,
                    size: context.sz(14),
                    color: theme.colors.foregroundMuted,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );

    final Widget rightUtilityControls = Wrap(
      spacing: gapXs,
      runSpacing: gapXs,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.end,
      children: <Widget>[
        // 4. Schedule Post Shortcut
        UiIconButton(
          icon: Icons.event_available_outlined,
          tooltip: _scheduledFor != null
              ? 'Scheduled: ${_scheduledFor!.hour.toString().padLeft(2, '0')}:${_scheduledFor!.minute.toString().padLeft(2, '0')}'
              : 'Schedule Post',
          size: UiSize.sm,
          variant: _scheduledFor != null ? UiVariant.soft : UiVariant.ghost,
          intent: _scheduledFor != null ? UiIntent.primary : null,
          onPressed: () async {
            final dt = await CommunityScheduleDialog.show(context);
            if (dt != null) {
              setState(() => _scheduledFor = dt);
            }
          },
        ),

        // 5. Tag someone (@mention) in this post
        UiIconButton(
          icon: Icons.alternate_email_rounded,
          tooltip: 'Tag someone',
          size: UiSize.sm,
          variant: UiVariant.ghost,
          onPressed: _submitting ? null : _showTagTraderPicker,
        ),

        // 6. Link / Embed another Community Post inside this post
        UiIconButton(
          icon: Icons.format_quote_rounded,
          tooltip: _effectiveQuotedPost != null
              ? 'Change linked post'
              : 'Link a post',
          size: UiSize.sm,
          variant: _effectiveQuotedPost != null
              ? UiVariant.soft
              : UiVariant.ghost,
          intent: _effectiveQuotedPost != null ? UiIntent.primary : null,
          onPressed: _submitting ? null : _showLinkPostPicker,
        ),

        // 7. Attach Audio (MP3, M4A, WAV, AAC, OGG, WebM)
        UiIconButton(
          key: const ValueKey<String>('composer-attach-audio-btn'),
          icon: Icons.graphic_eq_rounded,
          tooltip: _audioAttachment != null ? 'Edit audio' : 'Attach audio',
          size: UiSize.sm,
          variant: _audioAttachment != null ? UiVariant.soft : UiVariant.ghost,
          intent: _audioAttachment != null ? UiIntent.primary : null,
          onPressed: _submitting ? null : _openAudioPicker,
        ),

        // 8. Attach Video (YouTube, Vimeo, Dailymotion, Twitch, MP4/WebM)
        UiIconButton(
          icon: Icons.smart_display_outlined,
          tooltip: _videoUrl != null ? 'Change video' : 'Attach video',
          size: UiSize.sm,
          variant: _videoUrl != null ? UiVariant.soft : UiVariant.ghost,
          intent: _videoUrl != null ? UiIntent.primary : null,
          onPressed: _submitting
              ? null
              : () async {
                  final String? url = await showCommunityVideoAttachDialog(
                    context,
                    initialUrl: _videoUrl,
                  );
                  if (url != null && mounted) {
                    setState(() => _videoUrl = url.isEmpty ? null : url);
                  }
                },
        ),

        // Circular Character Meter
        if (hasBody)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              UiProgressCircle(
                size: 18,
                thickness: 2.2,
                value: charRatio,
                showLabel: false,
                intent: charCount > 500
                    ? UiIntent.danger
                    : (charCount > 400 ? UiIntent.warning : UiIntent.primary),
              ),
              SizedBox(width: context.sp(theme.spacing.xxs)),
              Text(
                '$charCount/500',
                style: context.uiText.caption.copyWith(
                  fontSize: context.fs(11),
                  color: charCount > 500
                      ? theme.colors.destructive
                      : theme.colors.foregroundMuted,
                ),
              ),
            ],
          ),

        // Clear Draft Button if dirty
        if (isDirty)
          UiIconButton(
            icon: Icons.delete_outline_rounded,
            tooltip: 'Clear Draft',
            size: UiSize.sm,
            variant: UiVariant.ghost,
            intent: UiIntent.danger,
            onPressed: _submitting || _isUploadingChart
                ? null
                : () {
                    unawaited(
                      widget.repository.discardUnusedAttachments(
                        _uploadedImages.values.toList(),
                      ),
                    );
                    setState(() {
                      _bodyCtrl.clear();
                      _body = '';
                      _tickers.clear();
                      _tags.clear();
                      _imageUrls.clear();
                      _chartSuggestions.clear();
                      _chartDetectionError = null;
                      _candlesFromImage = false;
                      _setupTickerCtrl.clear();
                      _setupEntryCtrl.clear();
                      _setupExitCtrl.clear();
                      _setupSlCtrl.clear();
                      _setupTargetCtrl.clear();
                      _setupCandlesCtrl.clear();
                      _setupCatalystCtrl.clear();
                      _preparedImages.clear();
                      _uploadedImages.clear();
                      _uploadBatchId = const Uuid().v4();
                      _attachmentError = null;
                      _attachment = null;
                      _linkedQuotedPost = null;
                      _videoUrl = null;
                      _audioAttachment = null;
                      _pendingAudioBytes = null;
                      _pendingAudioFilename = null;
                      _uploadedAudioUrl = null;
                      _pendingAudioCoverBytes = null;
                      _pendingAudioCoverFilename = null;
                      _uploadedAudioCoverUrl = null;
                      _selectedTopic = null;
                      _sentiment = null;
                      _timeframe = null;
                      _conviction = null;
                      _scheduledFor = null;
                    });
                  },
          ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (isMobile)
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: gapXs,
            runSpacing: gapXs,
            children: <Widget>[leftMetaControls, rightUtilityControls],
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(child: leftMetaControls),
              SizedBox(width: gapSm),
              rightUtilityControls,
            ],
          ),
        SizedBox(height: gapSm),
        // Full-width centered Post / Publish Button
        UiButton(
          label: widget.postToEdit != null
              ? 'Save Changes'
              : (_scheduledFor != null
                    ? 'Schedule'
                    : (_activeMode == ComposerMode.tradeSetup
                          ? 'Publish Setup'
                          : 'Post Thesis')),
          leadingIcon: widget.postToEdit != null
              ? Icons.check_circle_outline_rounded
              : (_scheduledFor != null
                    ? Icons.schedule_send_rounded
                    : Icons.send_rounded),
          size: UiSize.md,
          loading: _submitting,
          expand: true,
          onPressed:
              _isUploadingChart ||
                  (_body.trim().isEmpty &&
                      _attachment == null &&
                      _imageUrls.isEmpty &&
                      _effectiveQuotedPost == null &&
                      _videoUrl == null &&
                      _audioAttachment == null &&
                      _activeMode != ComposerMode.poll &&
                      _activeMode != ComposerMode.tradeSetup)
              ? null
              : _submit,
        ),
      ],
    );
  }

  Future<void> _openAudioPicker() async {
    final result = await showCommunityAudioAttachDialog(
      context,
      initialAudio: _audioAttachment,
      initialBytes: _pendingAudioBytes,
      initialFilename: _pendingAudioFilename,
      initialCoverBytes: _pendingAudioCoverBytes,
      initialCoverFilename: _pendingAudioCoverFilename,
      defaultArtist: widget.author.displayName,
    );
    if (result == null || !mounted) return;
    setState(() {
      _audioAttachment = result.attachment;
      _pendingAudioBytes = result.bytes;
      _pendingAudioFilename = result.filename;
      _pendingAudioCoverBytes = result.coverBytes;
      _pendingAudioCoverFilename = result.coverFilename;
      if (result.bytes != null) {
        _uploadedAudioUrl = null;
      }
      if (result.coverBytes != null) {
        _uploadedAudioCoverUrl = null;
      }
    });
  }

  void _removeAudioAttachment() {
    if (_submitting) return;
    final toDiscard = <String>[
      if (_uploadedAudioUrl != null && _uploadedAudioUrl!.isNotEmpty)
        _uploadedAudioUrl!,
      if (_uploadedAudioCoverUrl != null && _uploadedAudioCoverUrl!.isNotEmpty)
        _uploadedAudioCoverUrl!,
    ];
    if (toDiscard.isNotEmpty) {
      unawaited(widget.repository.discardUnusedAttachments(toDiscard));
    }
    setState(() {
      _audioAttachment = null;
      _pendingAudioBytes = null;
      _pendingAudioFilename = null;
      _uploadedAudioUrl = null;
      _pendingAudioCoverBytes = null;
      _pendingAudioCoverFilename = null;
      _uploadedAudioCoverUrl = null;
    });
  }

  Future<void> _showTopicPickerDialog() async {
    final searchCtrl = TextEditingController();
    final List<CommunityTopic> allTopics = widget.repository.topics;

    final String? picked = await UiDialog.show<String>(
      context,
      maxWidth: 520,
      child: StatefulBuilder(
        builder: (BuildContext ctx, StateSetter setDialogState) {
          final UiTheme theme = ctx.ui;
          final colors = theme.colors;
          final String q = searchCtrl.text.trim();
          final String qLower = q.toLowerCase();
          final List<CommunityTopic> filtered = qLower.isEmpty
              ? allTopics
              : allTopics.where((t) {
                  return t.name.toLowerCase().contains(qLower) ||
                      t.slug.contains(qLower) ||
                      t.description.toLowerCase().contains(qLower);
                }).toList();
          final bool exactMatch = filtered.any(
            (t) =>
                t.name.toLowerCase() == qLower ||
                t.slug == CommunityTopic.normalizeSlug(q),
          );

          return UiDialog(
            title: 'Choose community or topic',
            description:
                'Tag your thread with a trading topic so interested traders can discover and join it.',
            content: SizedBox(
              width: double.maxFinite,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  UiInput(
                    controller: searchCtrl,
                    autofocus: true,
                    leadingIcon: Icons.search_rounded,
                    hintText: 'Search topics or type a new topic…',
                    onChanged: (_) => setDialogState(() {}),
                  ),
                  SizedBox(height: ctx.sp(theme.spacing.sm)),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 320),
                    child: ListView(
                      shrinkWrap: true,
                      children: <Widget>[
                        if (q.isNotEmpty && !exactMatch) ...<Widget>[
                          InkWell(
                            borderRadius: ctx.radius(theme.radii.md),
                            onTap: () => Navigator.of(ctx).pop(q),
                            child: Container(
                              padding: EdgeInsets.all(ctx.sp(theme.spacing.sm)),
                              decoration: BoxDecoration(
                                color: colors.primary.withValues(alpha: 0.1),
                                borderRadius: ctx.radius(theme.radii.md),
                                border: Border.all(
                                  color: colors.primary.withValues(alpha: 0.35),
                                ),
                              ),
                              child: Row(
                                children: <Widget>[
                                  Icon(
                                    Icons.add_circle_outline_rounded,
                                    size: 18,
                                    color: colors.primary,
                                  ),
                                  SizedBox(width: ctx.sp(theme.spacing.xs)),
                                  Expanded(
                                    child: Text(
                                      'Create topic "$q"',
                                      style: ctx.uiText.bodyStrong.copyWith(
                                        color: colors.primary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          SizedBox(height: ctx.sp(theme.spacing.xs)),
                        ],
                        for (final topic in filtered) ...<Widget>[
                          Builder(
                            builder: (_) {
                              final isSelected =
                                  _selectedTopic != null &&
                                  CommunityTopic.normalizeSlug(
                                        _selectedTopic!,
                                      ) ==
                                      topic.slug;
                              return InkWell(
                                borderRadius: ctx.radius(theme.radii.md),
                                onTap: () => Navigator.of(ctx).pop(topic.name),
                                child: Container(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: ctx.sp(theme.spacing.sm),
                                    vertical: ctx.sp(theme.spacing.xs) + 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? colors.primary.withValues(alpha: 0.1)
                                        : Colors.transparent,
                                    borderRadius: ctx.radius(theme.radii.md),
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      Container(
                                        width: 34,
                                        height: 34,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: colors.surfaceMuted,
                                          borderRadius:
                                              ctx.radius(theme.radii.md),
                                        ),
                                        child: Text(
                                          topic.emoji,
                                          style: const TextStyle(fontSize: 16),
                                        ),
                                      ),
                                      SizedBox(width: ctx.sp(theme.spacing.sm)),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: <Widget>[
                                            Text(
                                              topic.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: ctx.uiText.bodyStrong
                                                  .copyWith(
                                                    color: colors.foreground,
                                                  ),
                                            ),
                                            if (topic.description
                                                .trim()
                                                .isNotEmpty)
                                              Text(
                                                topic.description,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: ctx.uiText.caption
                                                    .copyWith(
                                                      color: colors
                                                          .foregroundMuted,
                                                    ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      if (topic.membersCount > 0) ...<Widget>[
                                        SizedBox(
                                          width: ctx.sp(theme.spacing.xs),
                                        ),
                                        Text(
                                          '${uiCompactNumber(topic.membersCount)} members',
                                          style: ctx.uiText.caption.copyWith(
                                            color: colors.foregroundSubtle,
                                            fontSize: ctx.fs(11),
                                          ),
                                        ),
                                      ],
                                      if (isSelected) ...<Widget>[
                                        SizedBox(
                                          width: ctx.sp(theme.spacing.xs),
                                        ),
                                        Icon(
                                          Icons.check_circle_rounded,
                                          size: 18,
                                          color: colors.primary,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: <Widget>[
              if (_selectedTopic != null)
                UiButton(
                  label: 'Remove Topic',
                  variant: UiVariant.ghost,
                  intent: UiIntent.danger,
                  onPressed: () {
                    setState(() => _selectedTopic = null);
                    Navigator.of(ctx).pop();
                  },
                ),
              UiButton(
                label: 'Cancel',
                variant: UiVariant.outline,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ],
          );
        },
      ),
    );
    searchCtrl.dispose();
    if (picked != null && picked.trim().isNotEmpty && mounted) {
      setState(() => _selectedTopic = picked.trim());
    }
  }

  Future<void> _showTagTraderPicker() async {
    final CommunityAuthor? trader = await showCommunityTraderTagPicker(
      context,
      repository: widget.repository,
    );
    if (trader == null || !mounted) return;
    final String mention = '${trader.displayHandle} ';
    final TextSelection sel = _bodyCtrl.selection;
    final int start = sel.isValid ? sel.start : _bodyCtrl.text.length;
    final int end = sel.isValid ? sel.end : start;
    final String prefix =
        start > 0 && !_bodyCtrl.text.substring(0, start).endsWith(' ')
        ? ' '
        : '';
    final String insert = '$prefix$mention';
    _bodyCtrl.value = TextEditingValue(
      text: _bodyCtrl.text.replaceRange(start, end, insert),
      selection: TextSelection.collapsed(offset: start + insert.length),
    );
  }

  Future<void> _showLinkPostPicker() async {
    final Map<String, CommunityPost> unique = <String, CommunityPost>{};
    for (final p in <CommunityPost>[
      ...widget.repository.forYouPosts,
      ...widget.repository.followingPosts,
      ...widget.repository.signalPosts,
      ...widget.repository.bookmarkedPosts,
    ]) {
      if (p.isPublic && p.id != widget.postToEdit?.id) {
        unique.putIfAbsent(p.id, () => p);
      }
    }
    final List<CommunityPost> candidates = unique.values.toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    final TextEditingController searchCtrl = TextEditingController();
    final CommunityPost? picked = await UiDialog.show<CommunityPost>(
      context,
      maxWidth: 560,
      child: StatefulBuilder(
        builder: (BuildContext ctx, StateSetter setDialogState) {
          final UiTheme theme = ctx.ui;
          final String q = searchCtrl.text.trim().toLowerCase();
          final List<CommunityPost> filtered = q.isEmpty
              ? candidates
              : candidates.where((p) {
                  return p.body.toLowerCase().contains(q) ||
                      p.author.displayName.toLowerCase().contains(q) ||
                      p.author.handle.toLowerCase().contains(q) ||
                      p.tickers.any((t) => t.toLowerCase().contains(q)) ||
                      p.tags.any((t) => t.toLowerCase().contains(q));
                }).toList();

          return UiDialog(
            title: 'Link a Community Post',
            description:
                'Embed a public post inside your post as a live quote card.',
            content: SizedBox(
              width: double.maxFinite,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  TextField(
                    controller: searchCtrl,
                    autofocus: true,
                    onChanged: (_) => setDialogState(() {}),
                    style: ctx.uiText.body,
                    decoration: InputDecoration(
                      hintText: 'Search by author, @handle, ticker, or text…',
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: theme.colors.foregroundMuted,
                      ),
                      isDense: true,
                      filled: true,
                      fillColor: theme.colors.surfaceMuted.withValues(alpha: 0.45),
                      border: OutlineInputBorder(
                        borderRadius: ctx.radius(theme.radii.md),
                        borderSide: BorderSide(color: theme.colors.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: ctx.radius(theme.radii.md),
                        borderSide: BorderSide(color: theme.colors.border),
                      ),
                    ),
                  ),
                  SizedBox(height: ctx.sp(theme.spacing.sm)),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 360),
                    child: filtered.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 28),
                            child: Text(
                              candidates.isEmpty
                                  ? 'No public community posts loaded yet.'
                                  : 'No matching posts found.',
                              textAlign: TextAlign.center,
                              style: ctx.uiText.caption.copyWith(
                                color: theme.colors.foregroundMuted,
                              ),
                            ),
                          )
                        : ListView.separated(
                            shrinkWrap: true,
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) =>
                                SizedBox(height: ctx.sp(theme.spacing.xs)),
                            itemBuilder: (_, int i) {
                              final CommunityPost post = filtered[i];
                              final bool isSelected =
                                  _effectiveQuotedPost?.id == post.id;
                              return InkWell(
                                borderRadius: ctx.radius(theme.radii.md),
                                onTap: () => Navigator.of(ctx).pop(post),
                                child: Container(
                                  padding: EdgeInsets.all(
                                    ctx.sp(theme.spacing.sm),
                                  ),
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? theme.colors.primary.withValues(
                                            alpha: 0.1,
                                          )
                                        : theme.colors.surfaceMuted.withValues(
                                            alpha: 0.35,
                                          ),
                                    borderRadius: ctx.radius(theme.radii.md),
                                    border: Border.all(
                                      color: isSelected
                                          ? theme.colors.primary.withValues(
                                              alpha: 0.55,
                                            )
                                          : theme.colors.border,
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Row(
                                        children: <Widget>[
                                          UiAvatar(
                                            name: post.author.displayName,
                                            imageUrl: post.author.avatarUrl,
                                            size: UiSize.xs,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              '${post.author.displayName} · ${post.author.displayHandle}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: ctx.uiText.caption.copyWith(
                                                fontWeight: FontWeight.w600,
                                                color: theme.colors.foreground,
                                              ),
                                            ),
                                          ),
                                          if (isSelected)
                                            Icon(
                                              Icons.check_circle_rounded,
                                              size: 16,
                                              color: theme.colors.primary,
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        post.body,
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                        style: ctx.uiText.caption.copyWith(
                                          color: theme.colors.foregroundMuted,
                                          height: 1.35,
                                        ),
                                      ),
                                      if (post.tickers.isNotEmpty) ...<Widget>[
                                        const SizedBox(height: 6),
                                        Wrap(
                                          spacing: 4,
                                          runSpacing: 4,
                                          children: <Widget>[
                                            for (final t in post.tickers.take(4))
                                              UiBadge(
                                                label: '\$$t',
                                                size: UiSize.xs,
                                                variant: UiBadgeVariant.soft,
                                              ),
                                          ],
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: <Widget>[
              if (_linkedQuotedPost != null)
                UiButton(
                  label: 'Unlink Post',
                  variant: UiVariant.ghost,
                  intent: UiIntent.danger,
                  onPressed: () {
                    setState(() => _linkedQuotedPost = null);
                    Navigator.of(ctx).pop();
                  },
                ),
              UiButton(
                label: 'Cancel',
                variant: UiVariant.outline,
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ],
          );
        },
      ),
    );
    searchCtrl.dispose();
    if (picked != null && mounted) {
      setState(() => _linkedQuotedPost = picked);
    }
  }
}

// ---------------------------------------------------------------------------
// Mode Pill Header
// ---------------------------------------------------------------------------

class _ModePill extends StatelessWidget {
  const _ModePill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.accentColor,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    return UiButton(
      label: label,
      leadingIcon: icon,
      size: UiSize.sm,
      variant: selected ? UiVariant.soft : UiVariant.ghost,
      onPressed: onTap,
    );
  }
}

// ---------------------------------------------------------------------------
// _SideToggle
// ---------------------------------------------------------------------------

class _SideToggle extends StatelessWidget {
  const _SideToggle({required this.side, required this.onChanged});

  final String side;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return UiToggleGroup<String>(
      size: UiSize.sm,
      variant: UiToggleGroupVariant.segmented,
      value: side,
      onChanged: onChanged,
      options: const <UiToggleOption<String>>[
        UiToggleOption<String>(
          value: 'LONG',
          label: 'Long',
          intent: UiIntent.bullish,
        ),
        UiToggleOption<String>(
          value: 'SHORT',
          label: 'Short',
          intent: UiIntent.bearish,
        ),
      ],
    );
  }
}
