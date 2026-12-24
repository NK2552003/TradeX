import 'package:flutter/material.dart';
import 'package:alphajournal/core/app-ui/app_ui.dart';
// ignore: unnecessary_import
import 'package:alphajournal/core/flutter-ui/flutter_ui.dart';
import 'package:alphajournal/features/auth/models/auth_user_role.dart';
import 'package:alphajournal/features/community/data/community_discussions_repository.dart';
import 'package:alphajournal/features/community/data/community_repository.dart';
import 'package:alphajournal/features/community/models/community_models.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_attachment_picker.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_attachment_tile.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_create_topic_dialog.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_highlighted_text.dart';
import 'package:alphajournal/features/community/presentation/widgets/community_mention_autocomplete.dart';

/// Modal composer for starting or editing a structured AlphaJournal Topic
/// Discussion with trader templates, Markdown helpers, Trade Setup levels
/// (with live R:R), Writing Desk record attachment, chart image URLs, and
/// embedded live Polls.
class CommunityDiscussionComposer extends StatefulWidget {
  const CommunityDiscussionComposer({
    super.key,
    required this.discussionsRepo,
    required this.communityRepo,
    required this.author,
    this.existingDiscussion,
    this.initialTopicSlug,
    this.initialCategory = CommunityDiscussionCategory.qa,
    this.initialTitle,
    this.initialBody,
  });

  final CommunityDiscussionsRepository discussionsRepo;
  final CommunityRepository communityRepo;
  final CommunityAuthor author;
  final CommunityDiscussion? existingDiscussion;
  final String? initialTopicSlug;
  final CommunityDiscussionCategory initialCategory;
  final String? initialTitle;
  final String? initialBody;

  static Future<CommunityDiscussion?> show(
    BuildContext context, {
    required CommunityDiscussionsRepository discussionsRepo,
    required CommunityRepository communityRepo,
    required CommunityAuthor author,
    CommunityDiscussion? existingDiscussion,
    String? initialTopicSlug,
    CommunityDiscussionCategory initialCategory = CommunityDiscussionCategory.qa,
    String? initialTitle,
    String? initialBody,
  }) {
    return UiDialog.show<CommunityDiscussion>(
      context,
      maxWidth: 680,
      child: CommunityDiscussionComposer(
        discussionsRepo: discussionsRepo,
        communityRepo: communityRepo,
        author: author,
        existingDiscussion: existingDiscussion,
        initialTopicSlug: initialTopicSlug,
        initialCategory: initialCategory,
        initialTitle: initialTitle,
        initialBody: initialBody,
      ),
    );
  }

  @override
  State<CommunityDiscussionComposer> createState() =>
      _CommunityDiscussionComposerState();
}

class _CommunityDiscussionComposerState
    extends State<CommunityDiscussionComposer> {
  static const List<String> _timeframes = <String>[
    '5m',
    '15m',
    '1H',
    '4H',
    'Daily',
    'Weekly',
  ];

  late final TextEditingController _titleCtrl;
  late final TextEditingController _bodyCtrl;
  final TextEditingController _setupTickerCtrl = TextEditingController();
  final TextEditingController _setupEntryCtrl = TextEditingController();
  final TextEditingController _setupSlCtrl = TextEditingController();
  final TextEditingController _setupTargetCtrl = TextEditingController();
  final TextEditingController _imageUrlCtrl = TextEditingController();
  final TextEditingController _pollQuestionCtrl = TextEditingController();
  final List<TextEditingController> _pollOptionCtrls = <TextEditingController>[
    TextEditingController(),
    TextEditingController(),
  ];

  late CommunityDiscussionCategory _category;
  late String _topicSlug;
  late CommunityDiscussionStatus _editStatus;
  String _setupSide = 'LONG';
  String _setupTimeframe = 'Daily';
  String _pollDurationDays = '3';
  bool _showSetupFields = false;
  bool _showPollFields = false;
  bool _showImageFields = false;
  bool _previewMode = false;
  bool _submitting = false;
  String? _error;
  String? _autocompleteQuery;
  AppWritingPostAttachment? _attachment;
  final List<String> _imageUrls = <String>[];

  bool get _isEditing => widget.existingDiscussion != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingDiscussion;
    _titleCtrl = TextEditingController(
      text: existing?.title ?? widget.initialTitle ?? '',
    );
    _bodyCtrl = TextEditingController(
      text: existing?.body ?? widget.initialBody ?? '',
    )..addListener(_onBodyChanged);
    _category = existing?.category ?? widget.initialCategory;
    _editStatus = existing?.status ?? CommunityDiscussionStatus.open;
    final topics = widget.communityRepo.topics;
    if (existing != null) {
      _topicSlug = existing.topicSlug;
      _attachment = existing.attachment;
      _imageUrls.addAll(existing.imageUrls);
      _showImageFields = _imageUrls.isNotEmpty;
      if (existing.tradeSetup != null) {
        final s = existing.tradeSetup!;
        _showSetupFields = true;
        _setupTickerCtrl.text = s.ticker;
        _setupSide = s.side;
        _setupEntryCtrl.text = s.entry;
        _setupSlCtrl.text = s.stopLoss ?? '';
        _setupTargetCtrl.text = s.target ?? '';
        if (s.timeframe != null && _timeframes.contains(s.timeframe)) {
          _setupTimeframe = s.timeframe!;
        }
      }
    } else if (widget.initialTopicSlug != null &&
        widget.initialTopicSlug!.trim().isNotEmpty) {
      _topicSlug = widget.initialTopicSlug!.trim();
    } else if (topics.isNotEmpty) {
      _topicSlug = topics.first.slug;
    } else {
      _topicSlug = 'price-action';
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _bodyCtrl
      ..removeListener(_onBodyChanged)
      ..dispose();
    _setupTickerCtrl.dispose();
    _setupEntryCtrl.dispose();
    _setupSlCtrl.dispose();
    _setupTargetCtrl.dispose();
    _imageUrlCtrl.dispose();
    _pollQuestionCtrl.dispose();
    for (final c in _pollOptionCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  void _onBodyChanged() {
    final text = _bodyCtrl.text;
    final sel = _bodyCtrl.selection;
    final offset = sel.isValid && sel.baseOffset <= text.length
        ? sel.baseOffset
        : text.length;
    final before = text.substring(0, offset);
    final match = RegExp(
      r'(?:^|\s)([@#$][A-Za-z0-9_.\-&]{1,32})$',
    ).firstMatch(before);
    final next = match?.group(1);
    if (next != _autocompleteQuery) {
      setState(() => _autocompleteQuery = next);
    }
  }

  void _insertToken(String token) {
    final text = _bodyCtrl.text;
    final sel = _bodyCtrl.selection;
    final offset = sel.isValid && sel.baseOffset <= text.length
        ? sel.baseOffset
        : text.length;
    final before = text.substring(0, offset);
    final after = text.substring(offset);
    final updatedBefore = before.replaceFirst(
      RegExp(r'[@#$][A-Za-z0-9_.\-&]{0,32}$'),
      '$token ',
    );
    _bodyCtrl.value = TextEditingValue(
      text: '$updatedBefore$after',
      selection: TextSelection.collapsed(offset: updatedBefore.length),
    );
    setState(() => _autocompleteQuery = null);
  }

  void _wrapMarkdown(String prefix, [String suffix = '']) {
    final text = _bodyCtrl.text;
    final sel = _bodyCtrl.selection;
    if (!sel.isValid) {
      final next = '$text$prefix$suffix';
      _bodyCtrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length - suffix.length),
      );
      return;
    }
    final start = sel.start.clamp(0, text.length);
    final end = sel.end.clamp(0, text.length);
    final selected = text.substring(start, end);
    final replaced = '$prefix${selected.isEmpty ? 'text' : selected}$suffix';
    final next = text.replaceRange(start, end, replaced);
    _bodyCtrl.value = TextEditingValue(
      text: next,
      selection: TextSelection(
        baseOffset: start + prefix.length,
        extentOffset: start + replaced.length - suffix.length,
      ),
    );
  }

  void _applyCategoryTemplate() {
    final template = _category.templateBody;
    if (_bodyCtrl.text.trim().isEmpty) {
      _bodyCtrl.text = template;
    } else {
      _bodyCtrl.text = '${_bodyCtrl.text.trimRight()}\n\n$template';
    }
    setState(() => _previewMode = false);
  }

  Future<void> _pickWorkspaceAttachment() async {
    final picked = await CommunityAttachmentPicker.show(
      context,
      repository: widget.communityRepo,
    );
    if (picked != null && mounted) {
      setState(() => _attachment = picked);
    }
  }

  Future<void> _openCreateStrategyTopic() async {
    final created = await CommunityCreateTopicDialog.show(
      context,
      communityRepo: widget.communityRepo,
    );
    if (created == null || !mounted) return;
    setState(() {
      _topicSlug = created.topic.slug;
      if (created.strategy != null) {
        _category = CommunityDiscussionCategory.strategyReview;
        final strat = created.strategy!;
        _attachment ??= AppWritingPostAttachment(
          source: AppLinkRef(
            kind: AppLinkKind.strategy,
            id: strat.id,
            title: strat.name,
            subtitle: strat.category,
            isPublicContext: true,
          ),
          excerpt: (strat.summary ?? '').trim().isNotEmpty
              ? strat.summary!.trim()
              : '${strat.trades} trades · ${strat.winRate.toStringAsFixed(1)}% win rate',
          tags: strat.tags,
        );
      }
      _error = null;
    });
    UiToast.show(
      context,
      title: 'Topic "${created.topic.name}" ready',
      message: created.strategy != null
          ? 'Strategy linked and selected for this discussion.'
          : 'Topic selected for this discussion.',
      intent: UiIntent.success,
    );
  }

  void _addImageUrl() {
    final raw = _imageUrlCtrl.text.trim();
    if (!raw.startsWith('https://')) {
      setState(() => _error = 'Chart image URL must start with https://');
      return;
    }
    if (_imageUrls.length >= 4) {
      setState(() => _error = 'Up to 4 chart images can be attached.');
      return;
    }
    setState(() {
      _error = null;
      if (!_imageUrls.contains(raw)) _imageUrls.add(raw);
      _imageUrlCtrl.clear();
    });
  }

  CommunityTopic _resolveSelectedTopic() {
    final topics = widget.communityRepo.topics;
    for (final t in topics) {
      if (t.slug.toLowerCase() == _topicSlug.toLowerCase() ||
          t.name.toLowerCase() == _topicSlug.toLowerCase()) {
        return t;
      }
    }
    return widget.communityRepo.resolveTopic(_topicSlug);
  }

  List<String> _extractTickers(String text) {
    final matches = RegExp(
      r'(?:^|[^A-Za-z0-9_])\$([A-Z][A-Z0-9._&-]{0,14})(?![A-Za-z0-9_])',
    ).allMatches(text);
    return matches.map((m) => m.group(1)!.toUpperCase()).toSet().take(8).toList();
  }

  List<String> _extractTags(String text) {
    final matches = RegExp(
      r'(?:^|[^A-Za-z0-9_])#([A-Za-z][A-Za-z0-9_-]{1,39})(?![A-Za-z0-9_-])',
    ).allMatches(text);
    return matches
        .map((m) => CommunityTag.normalizeSlug(m.group(1)!))
        .where((s) => s.length >= 2)
        .toSet()
        .take(10)
        .toList();
  }

  double? _computePreviewRr() {
    final entry = double.tryParse(_setupEntryCtrl.text.trim());
    final sl = double.tryParse(_setupSlCtrl.text.trim());
    final tgt = double.tryParse(_setupTargetCtrl.text.trim());
    if (entry == null || sl == null || tgt == null) return null;
    final risk = (entry - sl).abs();
    if (risk <= 0) return null;
    return (tgt - entry).abs() / risk;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final title = _titleCtrl.text.trim();
    final body = _bodyCtrl.text.trim();
    if (title.length < 6) {
      setState(() => _error = 'Add a clear title (at least 6 characters).');
      return;
    }
    if (body.length < 10) {
      setState(
        () => _error = 'Add enough context for traders (at least 10 characters).',
      );
      return;
    }

    CommunityDiscussionPoll? poll;
    if (!_isEditing && _showPollFields) {
      final q = _pollQuestionCtrl.text.trim();
      final opts = _pollOptionCtrls
          .map((c) => c.text.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      if (q.length < 4 || opts.length < 2) {
        setState(
          () => _error =
              'Poll requires a question (4+ chars) and at least 2 options.',
        );
        return;
      }
      final days = int.tryParse(_pollDurationDays);
      poll = CommunityDiscussionPoll(
        question: q,
        closesAt: days == null ? null : DateTime.now().add(Duration(days: days)),
        options: <CommunityDiscussionPollOption>[
          for (int i = 0; i < opts.length; i++)
            CommunityDiscussionPollOption(id: 'opt_${i + 1}', label: opts[i]),
        ],
      );
    }

    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final topic = _resolveSelectedTopic();
      final combined = '$title $body';
      final tickers = _extractTickers(combined);
      final tags = _extractTags(combined);
      CommunityTradeSetup? setup;
      if (_showSetupFields &&
          _setupTickerCtrl.text.trim().isNotEmpty &&
          _setupEntryCtrl.text.trim().isNotEmpty) {
        final sym = _setupTickerCtrl.text
            .trim()
            .replaceFirst(RegExp(r'^\$+'), '')
            .toUpperCase();
        setup = CommunityTradeSetup(
          ticker: sym,
          side: _setupSide,
          entry: _setupEntryCtrl.text.trim(),
          stopLoss: _setupSlCtrl.text.trim().isEmpty
              ? null
              : _setupSlCtrl.text.trim(),
          target: _setupTargetCtrl.text.trim().isEmpty
              ? null
              : _setupTargetCtrl.text.trim(),
          timeframe: _setupTimeframe,
        );
        if (!tickers.contains(sym)) tickers.insert(0, sym);
      }

      if (_isEditing) {
        final existing = widget.existingDiscussion!;
        await widget.discussionsRepo.editDiscussion(
          discussionId: existing.id,
          title: title,
          body: body,
          actorUserId: widget.author.id,
          isAdmin: widget.author.userRole == UserRole.userAdmin,
          topicSlug: topic.slug,
          topicName: topic.name,
          topicEmoji: topic.emoji,
          category: _category,
          status: existing.isLocked ? null : _editStatus,
          tickers: tickers,
          tags: tags,
          tradeSetup: setup,
          clearTradeSetup: !_showSetupFields,
          attachment: _attachment,
          clearAttachment: _attachment == null && existing.attachment != null,
          imageUrls: List<String>.of(_imageUrls),
        );
        if (!mounted) return;
        Navigator.of(context).pop(widget.discussionsRepo.findById(existing.id));
        return;
      }

      final created = await widget.discussionsRepo.createDiscussion(
        topicSlug: topic.slug,
        topicName: topic.name,
        topicEmoji: topic.emoji,
        category: _category,
        title: title,
        body: body,
        author: widget.author,
        tickers: tickers,
        tags: tags,
        tradeSetup: setup,
        attachment: _attachment,
        imageUrls: List<String>.of(_imageUrls),
        poll: poll,
      );
      if (!mounted) return;
      Navigator.of(context).pop(created);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e
            .toString()
            .replaceFirst('Bad state: ', '')
            .replaceFirst('Invalid argument(s): ', '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.ui;
    final colors = theme.colors;
    final topics = widget.communityRepo.topics;
    final selectedTopic = _resolveSelectedTopic();
    final previewRr = _computePreviewRr();

    return UiDialog(
      title: _isEditing ? 'Edit Topic Discussion' : 'Start a Topic Discussion',
      description: _isEditing
          ? 'Update your discussion details, levels, or chart references.'
          : 'Launch a structured Q&A, trade thesis, strategy peer review, poll, or macro debate.',
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (_error != null) ...<Widget>[
              UiCallout(
                title: 'Check discussion details',
                message: _error!,
                intent: UiIntent.danger,
              ),
              UiGap.v(theme.spacing.sm),
            ],
            // Topic selector + quick "+ Strategy Topic" creator
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Expanded(
                  child: UiSelect<String>(
                    label: 'Topic',
                    value: selectedTopic.slug,
                    expand: true,
                    searchable: true,
                    options: <UiOption<String>>[
                      for (final t in topics)
                        UiOption<String>(
                          value: t.slug,
                          label: '${t.emoji} ${t.name}',
                        ),
                    ],
                    onChanged: (slug) => setState(() => _topicSlug = slug),
                  ),
                ),
                UiGap.h(theme.spacing.xs),
                UiButton(
                  key: const ValueKey<String>('discussion-create-topic-btn'),
                  label: 'New Topic',
                  leadingIcon: Icons.add_rounded,
                  tooltip: 'Create a topic for your strategy or custom theme',
                  size: UiSize.sm,
                  variant: UiVariant.soft,
                  intent: UiIntent.primary,
                  rounded: true,
                  onPressed: _openCreateStrategyTopic,
                ),
              ],
            ),
            UiGap.v(theme.spacing.sm),
            // Category pills inside standard UiField
            UiField(
              label: 'Category',
              helper: _category.description,
              child: Wrap(
                spacing: context.sp(theme.spacing.xs),
                runSpacing: context.sp(theme.spacing.xs),
                children: <Widget>[
                  for (final cat in CommunityDiscussionCategory.values)
                    UiBadge(
                      key: ValueKey<String>('discussion-cat-${cat.slug}'),
                      label: '${cat.emoji} ${cat.shortLabel}',
                      size: UiSize.sm,
                      intent: _category == cat
                          ? UiIntent.primary
                          : UiIntent.neutral,
                      variant: _category == cat
                          ? UiBadgeVariant.solid
                          : UiBadgeVariant.soft,
                      onTap: () => setState(() => _category = cat),
                    ),
                ],
              ),
            ),
            if (_isEditing && !widget.existingDiscussion!.isLocked) ...<Widget>[
              UiGap.v(theme.spacing.sm),
              UiField(
                label: 'Discussion Status',
                helper: _editStatus == CommunityDiscussionStatus.closed
                    ? 'Closed discussions remain readable but stop accepting new replies.'
                    : 'Open discussions allow traders to post replies and votes.',
                child: UiToggleGroup<CommunityDiscussionStatus>(
                  value: _editStatus == CommunityDiscussionStatus.closed
                      ? CommunityDiscussionStatus.closed
                      : CommunityDiscussionStatus.open,
                  variant: UiToggleGroupVariant.segmented,
                  size: UiSize.sm,
                  options: const <UiToggleOption<CommunityDiscussionStatus>>[
                    UiToggleOption<CommunityDiscussionStatus>(
                      value: CommunityDiscussionStatus.open,
                      label: 'Open',
                    ),
                    UiToggleOption<CommunityDiscussionStatus>(
                      value: CommunityDiscussionStatus.closed,
                      label: 'Closed',
                    ),
                  ],
                  onChanged: (next) => setState(() => _editStatus = next),
                ),
              ),
            ],
            UiGap.v(theme.spacing.md),
            UiInput(
              key: const ValueKey<String>('discussion-title-input'),
              controller: _titleCtrl,
              label: 'Title',
              hintText: _category == CommunityDiscussionCategory.qa
                  ? 'e.g., How do you hedge gamma on weekly \$NIFTY strangles?'
                  : 'e.g., \$NVDA base breakout — accumulation or bull trap?',
              maxLength: 180,
            ),
            UiGap.v(theme.spacing.sm),
            Wrap(
              spacing: context.sp(theme.spacing.xs),
              runSpacing: context.sp(theme.spacing.xxs),
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text(
                  'Body (Markdown, @mentions, #tags, \$TICKERS)',
                  style: context.uiText.caption.copyWith(
                    color: colors.foregroundMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Wrap(
                  spacing: context.sp(theme.spacing.xxs),
                  children: <Widget>[
                    UiButton(
                      key: const ValueKey<String>('discussion-apply-template-btn'),
                      label: 'Template',
                      size: UiSize.xs,
                      variant: UiVariant.soft,
                      rounded: true,
                      leadingIcon: Icons.auto_awesome_outlined,
                      onPressed: _applyCategoryTemplate,
                    ),
                    UiButton(
                      label: _previewMode ? 'Edit' : 'Preview',
                      size: UiSize.xs,
                      variant: UiVariant.ghost,
                      rounded: true,
                      leadingIcon: _previewMode
                          ? Icons.edit_outlined
                          : Icons.visibility_outlined,
                      onPressed: () =>
                          setState(() => _previewMode = !_previewMode),
                    ),
                  ],
                ),
              ],
            ),
            UiGap.v(theme.spacing.xxs),
            if (!_previewMode) ...<Widget>[
              // Quick Markdown formatting toolbar
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    UiIconButton(
                      icon: Icons.format_bold_rounded,
                      tooltip: 'Bold',
                      size: UiSize.xs,
                      variant: UiVariant.ghost,
                      onPressed: () => _wrapMarkdown('**', '**'),
                    ),
                    UiIconButton(
                      icon: Icons.format_italic_rounded,
                      tooltip: 'Italic',
                      size: UiSize.xs,
                      variant: UiVariant.ghost,
                      onPressed: () => _wrapMarkdown('*', '*'),
                    ),
                    UiIconButton(
                      icon: Icons.code_rounded,
                      tooltip: 'Inline code',
                      size: UiSize.xs,
                      variant: UiVariant.ghost,
                      onPressed: () => _wrapMarkdown('`', '`'),
                    ),
                    UiIconButton(
                      icon: Icons.format_quote_rounded,
                      tooltip: 'Blockquote',
                      size: UiSize.xs,
                      variant: UiVariant.ghost,
                      onPressed: () => _wrapMarkdown('\n> ', ''),
                    ),
                    UiIconButton(
                      icon: Icons.format_list_bulleted_rounded,
                      tooltip: 'Bullet list',
                      size: UiSize.xs,
                      variant: UiVariant.ghost,
                      onPressed: () => _wrapMarkdown('\n- ', ''),
                    ),
                  ],
                ),
              ),
              UiGap.v(theme.spacing.xxs),
            ],
            if (_previewMode)
              UiCard(
                variant: UiCardVariant.outlined,
                padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
                child: _bodyCtrl.text.trim().isEmpty
                    ? Text(
                        'Nothing to preview yet.',
                        style: context.uiText.caption.copyWith(
                          color: colors.foregroundSubtle,
                        ),
                      )
                    : CommunityHighlightedText(
                        text: _bodyCtrl.text,
                        style: context.uiText.body,
                      ),
              )
            else ...<Widget>[
              UiTextarea(
                key: const ValueKey<String>('discussion-body-input'),
                controller: _bodyCtrl,
                rows: 5,
                maxRows: 10,
                hintText:
                    'Share your question, levels, risk rules, or thesis in Markdown…',
                showCounter: false,
              ),
              if (_autocompleteQuery != null) ...<Widget>[
                UiGap.v(theme.spacing.xs),
                CommunityMentionAutocomplete(
                  query: _autocompleteQuery!,
                  repository: widget.communityRepo,
                  traders: widget.communityRepo.suggestedTraders,
                  onSelectTrader: (trader) => _insertToken(trader.displayHandle),
                  onSelectTicker: (sym) => _insertToken('\$$sym'),
                  onSelectTag: (tag) =>
                      _insertToken(tag.startsWith('#') ? tag : '#$tag'),
                  onCreateTag: (name) => _insertToken('#$name'),
                ),
              ],
            ],
            UiGap.v(theme.spacing.sm),
            // Trader Power Tools Bar: Trade Setup, Poll, Writing Desk Record, Charts
            Wrap(
              spacing: context.sp(theme.spacing.xs),
              runSpacing: context.sp(theme.spacing.xs),
              children: <Widget>[
                UiButton(
                  key: const ValueKey<String>('discussion-toggle-setup-btn'),
                  label: _showSetupFields ? 'Hide Setup' : 'Trade Setup',
                  size: UiSize.sm,
                  variant: _showSetupFields ? UiVariant.soft : UiVariant.outline,
                  rounded: true,
                  leadingIcon: Icons.candlestick_chart_outlined,
                  onPressed: () =>
                      setState(() => _showSetupFields = !_showSetupFields),
                ),
                if (!_isEditing)
                  UiButton(
                    key: const ValueKey<String>('discussion-toggle-poll-btn'),
                    label: _showPollFields ? 'Remove Poll' : 'Add Poll',
                    size: UiSize.sm,
                    variant:
                        _showPollFields ? UiVariant.soft : UiVariant.outline,
                    rounded: true,
                    leadingIcon: Icons.poll_outlined,
                    onPressed: () =>
                        setState(() => _showPollFields = !_showPollFields),
                  ),
                UiButton(
                  key: const ValueKey<String>('discussion-attach-record-btn'),
                  label: _attachment != null
                      ? 'Change Strategy / Record'
                      : 'Link Strategy / Record',
                  size: UiSize.sm,
                  variant:
                      _attachment != null ? UiVariant.soft : UiVariant.outline,
                  rounded: true,
                  leadingIcon: Icons.attach_file_rounded,
                  onPressed: _pickWorkspaceAttachment,
                ),
                UiButton(
                  key: const ValueKey<String>('discussion-toggle-chart-btn'),
                  label: _imageUrls.isNotEmpty
                      ? 'Charts (${_imageUrls.length})'
                      : 'Chart Image',
                  size: UiSize.sm,
                  variant:
                      _showImageFields ? UiVariant.soft : UiVariant.outline,
                  rounded: true,
                  leadingIcon: Icons.add_photo_alternate_outlined,
                  onPressed: () =>
                      setState(() => _showImageFields = !_showImageFields),
                ),
              ],
            ),
            if (_attachment != null) ...<Widget>[
              UiGap.v(theme.spacing.xs),
              CommunityAttachmentTile(
                attachment: _attachment!,
                dense: true,
                onRemove: () => setState(() => _attachment = null),
              ),
            ],
            if (_showSetupFields) ...<Widget>[
              UiGap.v(theme.spacing.xs),
              UiCard(
                variant: UiCardVariant.outlined,
                padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Text(
                          'Structured Trade Setup',
                          style: context.uiText.caption.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colors.foregroundMuted,
                          ),
                        ),
                        const Spacer(),
                        if (previewRr != null)
                          UiBadge(
                            label: 'R:R 1 : ${previewRr.toStringAsFixed(2)}',
                            intent: previewRr >= 2.0
                                ? UiIntent.bullish
                                : UiIntent.info,
                            variant: UiBadgeVariant.soft,
                            size: UiSize.xs,
                          ),
                      ],
                    ),
                    UiGap.v(theme.spacing.xs),
                    LayoutBuilder(
                      builder: (ctx, box) {
                        final stacked = box.maxWidth < 400;
                        final tickerInput = UiInput(
                          controller: _setupTickerCtrl,
                          label: 'Ticker',
                          hintText: 'NIFTY / NVDA',
                        );
                        final sideToggle = UiField(
                          label: 'Side',
                          child: UiToggleGroup<String>(
                            value: _setupSide,
                            size: UiSize.md,
                            expand: true,
                            allowEmpty: false,
                            options: const <UiToggleOption<String>>[
                              UiToggleOption<String>(
                                value: 'LONG',
                                label: 'LONG',
                                intent: UiIntent.bullish,
                              ),
                              UiToggleOption<String>(
                                value: 'SHORT',
                                label: 'SHORT',
                                intent: UiIntent.bearish,
                              ),
                            ],
                            onChanged: (v) => setState(() => _setupSide = v),
                          ),
                        );
                        if (stacked) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              tickerInput,
                              UiGap.v(theme.spacing.sm),
                              sideToggle,
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: <Widget>[
                            Expanded(flex: 3, child: tickerInput),
                            UiGap.h(theme.spacing.sm),
                            Expanded(flex: 2, child: sideToggle),
                          ],
                        );
                      },
                    ),
                    UiGap.v(theme.spacing.sm),
                    UiSelect<String>(
                      label: 'Timeframe',
                      value: _setupTimeframe,
                      expand: true,
                      options: <UiOption<String>>[
                        for (final tf in _timeframes)
                          UiOption<String>(value: tf, label: tf),
                      ],
                      onChanged: (v) => setState(() => _setupTimeframe = v),
                    ),
                    UiGap.v(theme.spacing.sm),
                    LayoutBuilder(
                      builder: (ctx, box) {
                        final entryField = UiInput(
                          controller: _setupEntryCtrl,
                          label: 'Entry',
                          hintText: '138.50',
                          onChanged: (_) => setState(() {}),
                        );
                        final slField = UiInput(
                          controller: _setupSlCtrl,
                          label: 'Stop Loss',
                          hintText: '131.20',
                          onChanged: (_) => setState(() {}),
                        );
                        final targetField = UiInput(
                          controller: _setupTargetCtrl,
                          label: 'Target',
                          hintText: '156.00',
                          onChanged: (_) => setState(() {}),
                        );
                        if (box.maxWidth < 400) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              entryField,
                              UiGap.v(theme.spacing.sm),
                              Row(
                                children: <Widget>[
                                  Expanded(child: slField),
                                  UiGap.h(theme.spacing.xs),
                                  Expanded(child: targetField),
                                ],
                              ),
                            ],
                          );
                        }
                        return Row(
                          children: <Widget>[
                            Expanded(child: entryField),
                            UiGap.h(theme.spacing.xs),
                            Expanded(child: slField),
                            UiGap.h(theme.spacing.xs),
                            Expanded(child: targetField),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
            if (!_isEditing && _showPollFields) ...<Widget>[
              UiGap.v(theme.spacing.xs),
              UiCard(
                variant: UiCardVariant.outlined,
                padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    UiInput(
                      key: const ValueKey<String>('discussion-poll-question'),
                      controller: _pollQuestionCtrl,
                      label: 'Poll Question',
                      hintText: 'e.g., Where does \$NIFTY settle this expiry?',
                      maxLength: 200,
                    ),
                    UiGap.v(theme.spacing.sm),
                    for (int i = 0; i < _pollOptionCtrls.length; i++) ...<Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: UiInput(
                              key: ValueKey<String>('discussion-poll-opt-$i'),
                              controller: _pollOptionCtrls[i],
                              hintText: 'Option ${i + 1}',
                              maxLength: 90,
                            ),
                          ),
                          if (_pollOptionCtrls.length > 2) ...<Widget>[
                            UiGap.h(theme.spacing.xs),
                            UiIconButton(
                              icon: Icons.close_rounded,
                              tooltip: 'Remove option',
                              size: UiSize.sm,
                              variant: UiVariant.ghost,
                              onPressed: () => setState(() {
                                _pollOptionCtrls.removeAt(i).dispose();
                              }),
                            ),
                          ],
                        ],
                      ),
                      UiGap.v(theme.spacing.xs),
                    ],
                    Wrap(
                      spacing: context.sp(theme.spacing.xs),
                      runSpacing: context.sp(theme.spacing.xs),
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        if (_pollOptionCtrls.length < 6)
                          UiButton(
                            label: 'Add Option',
                            leadingIcon: Icons.add_rounded,
                            size: UiSize.sm,
                            variant: UiVariant.ghost,
                            rounded: true,
                            onPressed: () => setState(
                              () => _pollOptionCtrls.add(TextEditingController()),
                            ),
                          ),
                        UiSelect<String>(
                          value: _pollDurationDays,
                          size: UiSize.sm,
                          minWidth: 132,
                          options: const <UiOption<String>>[
                            UiOption<String>(value: '1', label: 'Closes in 24h'),
                            UiOption<String>(value: '3', label: 'Closes in 3d'),
                            UiOption<String>(value: '7', label: 'Closes in 7d'),
                            UiOption<String>(value: 'none', label: 'No expiry'),
                          ],
                          onChanged: (v) =>
                              setState(() => _pollDurationDays = v),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            if (_showImageFields) ...<Widget>[
              UiGap.v(theme.spacing.xs),
              UiCard(
                variant: UiCardVariant.outlined,
                padding: EdgeInsets.all(context.sp(theme.spacing.sm)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        Expanded(
                          child: UiInput(
                            controller: _imageUrlCtrl,
                            label: 'Chart / Screenshot HTTPS URL',
                            hintText: 'https://...',
                            onSubmitted: (_) => _addImageUrl(),
                          ),
                        ),
                        UiGap.h(theme.spacing.xs),
                        UiButton(
                          label: 'Add',
                          size: UiSize.sm,
                          variant: UiVariant.outline,
                          rounded: true,
                          onPressed: _addImageUrl,
                        ),
                      ],
                    ),
                    if (_imageUrls.isNotEmpty) ...<Widget>[
                      UiGap.v(theme.spacing.xs),
                      Wrap(
                        spacing: context.sp(theme.spacing.xs),
                        runSpacing: context.sp(theme.spacing.xs),
                        children: <Widget>[
                          for (final url in _imageUrls)
                            UiBadge(
                              label: Uri.tryParse(url)?.host ?? 'Chart image',
                              icon: Icons.image_outlined,
                              size: UiSize.sm,
                              variant: UiBadgeVariant.soft,
                              onRemove: () =>
                                  setState(() => _imageUrls.remove(url)),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        UiButton(
          label: 'Cancel',
          variant: UiVariant.ghost,
          size: context.uiRes.isMobile ? UiSize.md : UiSize.sm,
          rounded: true,
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
        ),
        UiButton(
          key: const ValueKey<String>('discussion-submit-button'),
          label: _submitting
              ? (_isEditing ? 'Saving…' : 'Publishing…')
              : (_isEditing ? 'Save Changes' : 'Start Discussion'),
          variant: UiVariant.primary,
          size: context.uiRes.isMobile ? UiSize.md : UiSize.sm,
          rounded: true,
          loading: _submitting,
          onPressed: _submitting ? null : _submit,
        ),
      ],
    );
  }
}
